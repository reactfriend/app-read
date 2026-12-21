#if os(iOS)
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
    let onTap: () -> Void
    let onSelectionChanged: (PDFSelection?, CGRect) -> Void
    /// 页码变化：最近阅读的进度靠它记录（文档 §5）。
    let onPageChanged: (Int, Int) -> Void

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.displayDirection = .vertical
        view.backgroundColor = background
        mode.apply(to: view)

        // 续读：文档刚装上时 PDFView 的布局还没跑，先布局再跳页，否则 go(to:) 会被首次布局覆盖回第 1 页
        context.coordinator.applyInitialPage(initialPageIndex, in: view)

        let tap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap)
        )
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)

        context.coordinator.bind(view: view)
        context.coordinator.onPageChanged = onPageChanged
        // 首次布局会自己发一次 PDFViewPageChanged，当成「用户翻页」会把上次进度冲成第 1 页；
        // 页数由 `PDFReaderView.load` 从 PDFDocument 直接取，这里不主动上报。
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.onSelectionChanged = onSelectionChanged
        context.coordinator.onPageChanged = onPageChanged

        if view.document !== document { view.document = document }
        if view.backgroundColor != background { view.backgroundColor = background }
        if view.displayMode != mode.pdfDisplayMode { mode.apply(to: view) }

        context.coordinator.applyClearSelectionIfNeeded(token: clearSelectionToken, in: view)
        context.coordinator.applyInitialPage(initialPageIndex, in: view)
        context.coordinator.applyJumpIfNeeded(jump, in: view)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            initialPageIndex: initialPageIndex,
            onTap: onTap,
            onSelectionChanged: onSelectionChanged,
            onPageChanged: onPageChanged
        )
    }

    final class Coordinator: NSObject {

        var onTap: () -> Void
        var onSelectionChanged: (PDFSelection?, CGRect) -> Void
        var onPageChanged: (Int, Int) -> Void

        private weak var pdfView: PDFView?
        private var observer: NSObjectProtocol?
        private var pageObserver: NSObjectProtocol?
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
            onPageChanged: @escaping (Int, Int) -> Void
        ) {
            self.lastPageIndex = initialPageIndex
            self.onTap = onTap
            self.onSelectionChanged = onSelectionChanged
            self.onPageChanged = onPageChanged
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            if let pageObserver {
                NotificationCenter.default.removeObserver(pageObserver)
            }
        }

        /// PDFView 没有 selection delegate，只能听 `PDFViewSelectionChanged`。
        func bind(view: PDFView) {
            pdfView = view
            observer = NotificationCenter.default.addObserver(
                forName: .PDFViewSelectionChanged,
                object: view,
                queue: .main
            ) { [weak self] _ in
                self?.selectionChanged()
            }
            pageObserver = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: view,
                queue: .main
            ) { [weak self, weak view] _ in
                guard let self, let view else { return }
                self.reportCurrentPage(in: view)
            }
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
            // 有选区时不触发工具条开关，避免和划选抢手势
            guard pdfView?.currentSelection == nil else { return }
            onTap()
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
    }
}

#endif