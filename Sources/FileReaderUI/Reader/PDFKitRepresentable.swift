#if !os(macOS)
import SwiftUI
import PDFKit
import UIKit
import FileReaderCore

/// 批注列表的跳转请求：页码 + 目标矩形（`PDFPage` 不能直接做 Equatable，改用页码）。
struct PDFJump: Equatable {
    let pageIndex: Int
    let bounds: CGRect
}

/// `PDFView` 的 SwiftUI 包装。
///
/// 职责：渲染文档、按翻页档位设 `PDFDisplayMode`、把点击 / 选区 / 清选区 / 跳转这些
/// 只能发生在 UIKit 侧的动作通过闭包和 token 回给 SwiftUI。
struct PDFKitRepresentable: UIViewRepresentable {

    let document: PDFDocument
    let mode: PageTurnMode
    let background: UIColor
    let clearSelectionToken: Int
    let jump: PDFJump?
    /// 首次渲染就定位到这一页（文档 §5 续读）；0 表示首页。
    let initialPageIndex: Int
    /// 手绘模式：为 true 时页面上盖一层透明捕获层，滚动与划选都被它接管（文档 §6.2）。
    let isInking: Bool
    let onTap: () -> Void
    let onSelectionChanged: (PDFSelection?, CGRect) -> Void
    /// 页码变化：最近阅读的进度靠它记录（文档 §5）。
    let onPageChanged: (Int, Int) -> Void
    /// 手绘结束：一笔（可能含多点）与落笔页页码，由上层转成 `PDFAnnotation`。
    let onInkFinished: ([InkStroke], Int) -> Void

    func makeUIView(context: Context) -> PDFView {
        let view = InkHostingPDFView()
        view.document = document
        view.autoScales = true
        view.displayDirection = .vertical
        view.backgroundColor = background
        // 阅读器本身已经全屏，PDFView 不必再按安全区留白（否则正文上方会出现一条灰带）
        view.insetsLayoutMarginsFromSafeArea = false
        // 整屏阅读：连续滚动模式下页面之间默认留一圈 pageBreakMargins，
        // 12pt 的缝叠在 390pt 宽的屏上会显得「一页一张纸、上下都是灰」，
        // 去掉缝隙并关掉分页阴影，正文才真正铺满。
        view.pageBreakMargins = .zero
        view.displaysPageBreaks = false
        mode.apply(to: view)

        // 续读：文档刚装上时 PDFView 的布局还没跑，先布局再跳页，否则 go(to:) 会被首次布局覆盖回第 1 页
        context.coordinator.applyInitialPage(initialPageIndex, in: view)

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap)
        )
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        // PDFKit 自己在页面视图上装了单击识别器（点链接、起选区）。
        // 不声明「可同时识别」时，子视图那个先赢，我们这个永远等不到 touchesEnded，
        // 表现就是：点正文工具条不出来、用户进阅读器后没法退出（UI 测试实测到的问题）。
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)

        context.coordinator.bind(view: view)

        // 手绘捕获层：平时不接触摸（滚动、划选照旧），进手绘模式才接管。
        let ink = InkCaptureView(frame: view.bounds)
        ink.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        ink.isUserInteractionEnabled = false
        ink.onPan = { [weak coordinator = context.coordinator] gesture in
            coordinator?.handleInkPan(gesture)
        }
        view.addSubview(ink)
        // PDFView 会在后续布局里插自己的滚动视图，靠 layoutSubviews 把捕获层顶到最上面
        view.inkLayerView = ink
        context.coordinator.inkView = ink

        context.coordinator.onPageChanged = onPageChanged
        context.coordinator.onInkFinished = onInkFinished
        context.coordinator.setInking(isInking)
        #if DEBUG
        TapTrace.log("makeUIView tapCount=\(view.gestureRecognizers?.count ?? 0)")
        #endif
        // 首次布局会自己发一次 PDFViewPageChanged，当成「用户翻页」会把上次进度冲成第 1 页；
        // 页数由 `PDFReaderView.load` 从 PDFDocument 直接取，这里不主动上报。
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.onSelectionChanged = onSelectionChanged
        context.coordinator.onPageChanged = onPageChanged
        context.coordinator.onInkFinished = onInkFinished
        context.coordinator.setInking(isInking)

        if view.document !== document { view.document = document }
        if view.backgroundColor != background { view.backgroundColor = background }
        if view.displayMode != mode.pdfDisplayMode { mode.apply(to: view) }

        context.coordinator.applyClearSelectionIfNeeded(token: clearSelectionToken, in: view)
        context.coordinator.applyInitialPage(initialPageIndex, in: view)
        context.coordinator.applyJumpIfNeeded(jump, in: view)
        #if DEBUG
        TapTrace.log("updateUIView inking=\(isInking) clearToken=\(clearSelectionToken) recognizers=\(view.gestureRecognizers?.count ?? 0)")
        #endif
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            initialPageIndex: initialPageIndex,
            onTap: onTap,
            onSelectionChanged: onSelectionChanged,
            onPageChanged: onPageChanged,
            onInkFinished: onInkFinished
        )
    }

    /// 视图被回收时注销通知观察者（主线程上下文，可以安全碰 Coordinator）。
    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        #if DEBUG
        TapTrace.log("dismantleUIView")
        #endif
        coordinator.unbind()
    }

    /// PDFKit / UIKit 在 iOS 26 SDK 里都是 main-actor 隔离的，Coordinator 必须一起进主线程：
    /// 否则 Swift 6 严格并发下，`PDFView.document`、`currentPage`、`convert(_:from:)` 这些
    /// 调用全被判成跨隔离域访问。它是 UIKit 侧对象，本来也只会被主线程碰到。
    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {

        var onTap: () -> Void
        var onSelectionChanged: (PDFSelection?, CGRect) -> Void
        var onPageChanged: (Int, Int) -> Void
        var onInkFinished: ([InkStroke], Int) -> Void

        /// 手绘捕获层由 `makeUIView` 装上，只弱引用，避免和 PDFView 之间形成环
        weak var inkView: InkCaptureView?
        private var inkPage: PDFPage?
        private var inkPointsInPage: [CGPoint] = []

        private weak var pdfView: PDFView?
        private var lastClearToken = 0
        private var lastJump: PDFJump?
        private var lastPageIndex: Int
        /// 首次 `PDFViewPageChanged` 由布局触发，不算用户翻页
        private var hasReceivedPageEvent = false
        /// 续读只跳一次；`makeUIView` 与 `updateUIView` 谁先拿到可用文档都能补上
        private var hasAppliedInitialPage = false

        init(
            initialPageIndex: Int,
            onTap: @escaping () -> Void,
            onSelectionChanged: @escaping (PDFSelection?, CGRect) -> Void,
            onPageChanged: @escaping (Int, Int) -> Void,
            onInkFinished: @escaping ([InkStroke], Int) -> Void
        ) {
            self.lastPageIndex = initialPageIndex
            self.onTap = onTap
            self.onSelectionChanged = onSelectionChanged
            self.onPageChanged = onPageChanged
            self.onInkFinished = onInkFinished
        }

        /// PDFView 没有 selection delegate，只能听 `PDFViewSelectionChanged`。
        /// 用 selector 而不是闭包观察者：闭包版在 Swift 6 下是 `@Sendable`，捕获本类会触发 Sendable 检查。
        func bind(view: PDFView) {
            pdfView = view
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleSelectionChanged),
                name: .PDFViewSelectionChanged,
                object: view
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handlePageChanged),
                name: .PDFViewPageChanged,
                object: view
            )
        }

        func unbind() {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func handleSelectionChanged() {
            selectionChanged()
        }

        @objc private func handlePageChanged() {
            guard let view = pdfView else { return }
            reportCurrentPage(in: view)
        }

        /// 只在页码真的变了时才回调，避免滚动时反复写库。
        /// 首次回调来自布局本身，跳过——否则一打开就把「读到第 37 页」改写成第 1 页。
        func reportCurrentPage(in view: PDFView) {
            if !hasReceivedPageEvent {
                hasReceivedPageEvent = true
                return
            }
            markPage(in: view)
        }

        private func markPage(in view: PDFView) {
            guard let document = view.document else { return }
            let total = document.pageCount
            guard total > 0 else { return }
            let index: Int
            if let page = view.currentPage {
                let found = document.index(for: page)
                index = found == NSNotFound ? 0 : found
            } else {
                index = 0
            }
            guard index != lastPageIndex else { return }
            lastPageIndex = index
            onPageChanged(index, total)
        }

        @objc func handleTap() {
            #if DEBUG
            let selected = pdfView?.currentSelection?.string
            TapTrace.log("handleTap selectedLen=\(selected == nil ? -1 : selected!.count)")
            #endif
            // 有「真选区」时不触发工具条开关，避免和划选抢手势。
            // 不能只判 `currentSelection == nil`：单击后 PDFKit 往往留下一个零长度选区，
            // 那样第二下点正文就永远被挡回去（UI 走查实测：收起成功、展不开）。
            if let text = pdfView?.currentSelection?.string, !text.isEmpty { return }
            onTap()
        }

        // MARK: - 手势共存

        /// PDFKit 内部的单击/选择识别器和我们这个唤出工具条的单击必须能同时识别。
        /// 返回 false（默认）时，子视图上的识别器先成功，这一次点击就被它吞掉，
        /// 工具条永远出不来——UI 测试里「点正文后返回按钮不可点」就是这个原因。
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        /// 只为取证：这一次点击有没有被系统当成手势的开始。返回 true 不改变行为。
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            #if DEBUG
            TapTrace.log("shouldBegin other=\(gestureRecognizer.view.map { String(describing: type(of: $0)) } ?? "nil")")
            #endif
            return true
        }

        private func selectionChanged() {
            guard let view = pdfView else { return }
            guard let selection = view.currentSelection,
                  let page = selection.pages.first else {
                onSelectionChanged(nil, .zero)
                return
            }
            // convert 得到的是含滚动偏移的视图坐标，正好用来定位 SwiftUI 浮层
            let rect = view.convert(selection.bounds(for: page), from: page)
            onSelectionChanged(selection, rect)
        }

        /// 续读定位：只做一次。页码为 0 或文档/目标页还没就绪时留到下一次 `updateUIView`，
        /// 避免 SwiftUI 先渲染、`initialPageIndex` 后到位时永远停在首页。
        func applyInitialPage(_ index: Int, in view: PDFView) {
            guard !hasAppliedInitialPage, index > 0 else { return }
            guard let document = view.document, let page = document.page(at: index) else { return }
            hasAppliedInitialPage = true
            view.layoutDocumentView()
            view.go(to: page)
        }

        func applyClearSelectionIfNeeded(token: Int, in view: PDFView) {
            guard token != lastClearToken else { return }
            lastClearToken = token
            view.clearSelection()
        }

        func applyJumpIfNeeded(_ jump: PDFJump?, in view: PDFView) {
            guard let jump, jump != lastJump else { return }
            lastJump = jump
            guard let page = view.document?.page(at: jump.pageIndex) else { return }
            view.go(to: jump.bounds, on: page)
        }

        // MARK: - 手绘（文档 §6.2）

        /// 开关捕获层：关掉时顺手清掉未完成的一笔，避免预览线残留在页面上。
        func setInking(_ on: Bool) {
            guard let inkView else { return }
            inkView.isUserInteractionEnabled = on
            if on {
                inkView.superview?.bringSubviewToFront(inkView)
                return
            }
            inkPage = nil
            inkPointsInPage.removeAll()
            inkView.previewPoints = []
        }

        /// 拖拽一笔：点位在捕获层里画预览，同时换算成页坐标交给上层建注解。
        /// 只在单页内成笔；跨页拖拽按落笔页截断，避免注解 bounds 跨页失真。
        func handleInkPan(_ gesture: UIPanGestureRecognizer) {
            guard let view = pdfView, let inkView else { return }
            let locationInView = gesture.location(in: view)

            switch gesture.state {
            case .began:
                inkPage = view.page(for: locationInView, nearest: true)
                inkPointsInPage.removeAll()
                inkView.previewPoints = []
            case .changed:
                guard let page = inkPage else { return }
                inkPointsInPage.append(view.convert(locationInView, to: page))
                inkView.previewPoints.append(inkView.convert(locationInView, from: view))
            case .ended, .cancelled, .failed:
                let points = inkPointsInPage
                let page = inkPage
                inkPage = nil
                inkPointsInPage.removeAll()
                inkView.previewPoints = []
                guard gesture.state == .ended, points.count > 1,
                      let page, let document = view.document else { return }
                let index = document.index(for: page)
                guard index != NSNotFound else { return }
                onInkFinished([InkStroke(points: points)], index)
            default:
                break
            }
        }
    }
}

/// `PDFView` 子类：PDFView 的文档视图是内部滚动视图，会在布局时插到自己子视图栈里，
/// 把我们的手绘捕获层压到下面。这里每次布局都把捕获层重新钉在最上层、并跟随 bounds。
final class InkHostingPDFView: PDFView {

    weak var inkLayerView: UIView?

    #if DEBUG
    /// 只在第一轮真实布局后打一次几何信息，避免刷屏（排查「页面不贴顶、看着变小」用）
    private var didLogGeometry = false
    #endif

    override func layoutSubviews() {
        super.layoutSubviews()
        // 整屏阅读：PDFView 内部那个 UIScrollView 默认按安全区做 contentInset，
        // 全屏阅读器里就会在正文上方留一条灰带，页面看着「缩小了一圈」。
        // 这里把安全区补偿清零；「整页装得下」时上下留等量灰边、页面居中（对齐 Books 的观感），
        // 用户手动放大后不加干预。
        var visibleScroll: UIScrollView?
        for case let scroll as UIScrollView in subviews {
            if scroll.contentInsetAdjustmentBehavior != .never {
                scroll.contentInsetAdjustmentBehavior = .never
            }
            visibleScroll = scroll
            break
        }
        if let scroll = visibleScroll, bounds.height > 0 {
            let viewportH = scroll.bounds.height
            let contentH = scroll.contentSize.height
            if contentH > 0, contentH < viewportH {
                // 上下各留 (视口 - 页高)/2：页面垂直居中，灰边均匀，工具条浮在灰边上而不是压住正文
                let pad = (viewportH - contentH) / 2
                if abs(scroll.contentInset.top - pad) > 0.5 {
                    scroll.contentInset = UIEdgeInsets(top: pad, left: 0, bottom: pad, right: 0)
                }
                let top = -scroll.contentInset.top
                if abs(scroll.contentOffset.y - top) > 0.5 {
                    scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top), animated: false)
                }
                // PDFKit 在内容比可视区短时会把文档视图整体居中，光改 offset 挪不动；
                // 这里把文档视图的 y 归零，让居中完全由上面那份对称 inset 决定。
                if let doc = documentView, doc.frame.minY > 0.5 {
                    var frame = doc.frame
                    frame.origin.y = 0
                    doc.frame = frame
                }
            } else if scroll.contentInset != .zero {
                scroll.contentInset = .zero
            }
        }
        #if DEBUG
        logGeometryIfNeeded(scroll: visibleScroll)
        #endif
        guard let inkLayerView, inkLayerView.superview === self else { return }
        if inkLayerView.frame != bounds { inkLayerView.frame = bounds }
        bringSubviewToFront(inkLayerView)
    }

    #if DEBUG
    private func logGeometryIfNeeded(scroll: UIScrollView?) {
        guard !didLogGeometry, bounds.height > 1, let scroll else { return }
        didLogGeometry = true
        let mode: String
        switch displayMode {
        case .singlePage: mode = "singlePage"
        case .singlePageContinuous: mode = "singlePageContinuous"
        case .twoUp: mode = "twoUp"
        case .twoUpContinuous: mode = "twoUpContinuous"
        @unknown default: mode = "unknown"
        }
        let docFrame = documentView.map { "\($0.frame)" } ?? "nil"
        TapTrace.log(
            "geometry mode=\(mode) page=\(currentPage.map { "\(document?.index(for: $0) ?? -1)" } ?? "nil") "
            + "viewBounds=\(bounds) "
            + "scrollBounds=\(scroll.bounds) contentSize=\(scroll.contentSize) "
            + "inset=\(scroll.contentInset) adjusted=\(scroll.adjustedContentInset) "
            + "offset=\(scroll.contentOffset) docFrame=\(docFrame) "
            + "scale=\(scaleFactor)"
        )
    }
    #endif
}

/// 手绘捕获层：盖在 `PDFView` 上的透明 UIView，只负责收拖拽与画未完成的一笔。
///
/// 单独成类而不是给 `PDFView` 加手势，是因为 PDFView 内部的滚动视图会把拖拽当成滚动，
/// 手势竞争赢不了；用一层透明视图接管最省事，也保证手绘模式下不会误滚动。
final class InkCaptureView: UIView {

    /// 回调固定发生在主线程：`UIView` 的手势识别本来就在主线程，标注隔离后调用方不必再包一层。
    var onPan: (@MainActor (UIPanGestureRecognizer) -> Void)?

    /// 正在画的一笔，坐标为本视图坐标；置空即清除预览。
    var previewPoints: [CGPoint] = [] {
        didSet { setNeedsDisplay() }
    }

    private let pan = UIPanGestureRecognizer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = false
        pan.maximumNumberOfTouches = 1
        pan.addTarget(self, action: #selector(handlePan))
        addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        onPan?(gesture)
    }

    override func draw(_ rect: CGRect) {
        guard previewPoints.count > 1 else { return }
        let path = UIBezierPath()
        path.move(to: previewPoints[0])
        for point in previewPoints.dropFirst() { path.addLine(to: point) }
        path.lineWidth = 2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        UIColor.systemRed.setStroke()
        path.stroke()
    }
}

#endif