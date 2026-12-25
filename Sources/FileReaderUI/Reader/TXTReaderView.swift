#if !os(macOS)
import SwiftUI
import SwiftData
import UIKit
import FileReaderCore

/// 纯文本阅读器（文档 §9、§10）：原生分页 + 字号/字体/主题/页边距/亮度 + 续读 + 搜索 + 书签。
///
/// 与 PDF 阅读器共用同一套口径：
/// - 工具条整条按需插入，不做「常驻 + 改透明度」；
/// - 页码胶囊在底部工具条右端（拇指区），点一下跳页；
/// - 二级面板一律整页打开，不从底部升卡片；
/// - 只有真的渲染出正文才记「最近阅读」。
public struct TXTReaderView: View {

    public let fileURL: URL

    /// 超过这个字符量就不一次性分页，给明确提示而不是转圈到天荒地老。
    /// 20 万汉字 ≈ 一本 300 页的书，正文阅读够用；再大更适合导入后搜索/摘录。
    private static let maxCharacters = 200_000

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(SettingsStore.self) private var settingsStore

    @State private var session: ReaderSessionStore?
    @State private var settings: ReaderSettings?
    @State private var text: String?
    @State private var loadError: String?
    @State private var isTooLarge = false

    /// 整篇富文本：分页与绘制共用这一份，断行才不会两边不一致
    @State private var attributed: NSAttributedString?
    @State private var pageRanges: [NSRange] = []
    @State private var currentPage = 0

    /// 最近一次量到的可用页面积：改字号/字体/页边距时按它重排，不必再读 GeometryReader
    @State private var lastPageSize: CGSize = .zero

    @State private var showToolbar = true
    @State private var showSettings = false
    @State private var showFind = false
    @State private var showBookmarks = false
    @State private var showOutline = false
    @State private var showJumpPrompt = false
    @State private var jumpDraft = ""
    @State private var notice: String?
    @State private var brightness = BrightnessController()
    @State private var bookmarks = BookmarkStore(indexURL: BookmarkStore.defaultIndexURL())
    @State private var highlights = HighlightStore(indexURL: HighlightStore.defaultIndexURL())

    /// 整篇的段落范围：画线按段落点，序号用段落序号
    @State private var paragraphs: [NSRange] = []
    /// 本页每段的热区（UIKit 坐标，与正文绘制同一套测量）
    @State private var paragraphBoxes: [ParagraphBox] = []
    /// 画线模式：开着时正文上叠透明按钮，点哪段画哪段
    @State private var highlightMode = false

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var body: some View {
        Group {
            if let loadError {
                FREmptyState(
                    title: "无法打开",
                    systemImage: "doc.questionmark",
                    message: loadError
                )
            } else if isTooLarge {
                FREmptyState(
                    title: "文件太大",
                    systemImage: "doc.text.magnifyingglass",
                    message: "这份文本超过 \(Self.maxCharacters / 10_000) 万字，分页阅读会很慢。可以先用搜索定位，或用系统的快速预览打开。"
                )
            } else if text == nil {
                // 解析中：只放进度，不把 loading 当错误态
                FRLoadingView(title: "正在打开…")
            } else {
                reader
            }
        }
        .background(palette.surface.ignoresSafeArea())
        .statusBarHidden(true)
        .task { load() }
        .onDisappear { brightness.restore() }
        .onChange(of: settings?.brightness) { _, value in
            if let value { brightness.apply(value) }
        }
        .onAppear {
            if let value = settings?.brightness { brightness.apply(value) }
        }
    }

    private var palette: Tokens.Palette {
        Tokens.palette(for: settings?.theme ?? .light)
    }

    // MARK: - 主体

    private var reader: some View {
        GeometryReader { proxy in
            let pageSize = TXTTextStyle.pageSize(
                canvas: proxy.size,
                settings: settings ?? ReaderSettings()
            )
            ZStack(alignment: .bottom) {
                if let attributed {
                    TXTPageView(attributed: attributed, pageRange: currentRange)
                        .padding(.horizontal, (settings?.margin.horizontalInset).map { CGFloat($0) } ?? 20)
                        // 上边距要和 pageSize 扣掉的量一致：多留一条浮层的高度，
                        // 正文从返回按钮下面开始，首行不会被文件名压住
                        .padding(.top, Tokens.Spacing.xl + TXTTextStyle.topChromeInset)
                        .padding(.bottom, Tokens.Spacing.xl + TXTTextStyle.bottomChromeInset)
                        .background(palette.surface)
                        .contentShape(Rectangle())
                        // 点按分三块：左侧上一页、右侧下一页、中间唤/收工具条。
                        // 翻页放在两侧拇指最容易到的位置，中间留给「藏起工具条」这种低频动作。
                        .gesture(
                            SpatialTapGesture()
                                .onEnded { value in handleTap(x: value.location.x, width: proxy.size.width) }
                        )
                        // 横向滑动翻页：比点两侧更顺手，也不和点按冲突（有最小距离）
                        .gesture(
                            DragGesture(minimumDistance: 40)
                                .onEnded { value in
                                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                                    if value.translation.width < 0 { turnPage(by: 1) } else { turnPage(by: -1) }
                                }
                        )
                }

                if attributed != nil, highlightMode, paragraphBoxes.isEmpty == false {
                    highlightOverlay(pageSize: pageSize)
                        .padding(.horizontal, (settings?.margin.horizontalInset).map { CGFloat($0) } ?? 20)
                        .padding(.top, Tokens.Spacing.xl + TXTTextStyle.topChromeInset)
                        .padding(.bottom, Tokens.Spacing.xl + TXTTextStyle.bottomChromeInset)
                        .transition(.opacity)
                }

                if showToolbar {
                    toolbar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // 量画布这件事必须挂在不依赖正文的容器上：若挂在 TXTPageView 上，
            // 它要先有 attributed 才出现，而 attributed 又要先知道画布尺寸——
            // 两边互等，首屏永远分不出页（真机上就是「白页 + 工具条」）。
            .onAppear { canvasDidResize(pageSize) }
            .onChange(of: pageSize) { _, newValue in canvasDidResize(newValue) }
            .onChange(of: settings?.fontSize) { _, _ in repaginateNow() }
            .onChange(of: settings?.fontFamily) { _, _ in repaginateNow() }
            .onChange(of: settings?.margin) { _, _ in repaginateNow() }
            .overlay(alignment: .top) {
                if showToolbar {
                    topChrome
                        .transition(.opacity)
                }
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .fullScreenCover(isPresented: $showSettings) {
            NavigationStack {
                ScrollView {
                    ReaderSettingsPanel(settings: settingsBinding)
                        .padding(Tokens.Spacing.l)
                }
                .navigationTitle("字号与版式")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showSettings = false }
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showFind) {
            TXTFindPanel(text: text ?? "", pageRanges: pageRanges) { page in
                goTo(page: page)
            }
        }
        .fullScreenCover(isPresented: $showBookmarks) {
            BookmarkPanel(
                pages: bookmarks.pages(for: bookmarkKey),
                currentPage: currentPage,
                onJump: { page in goTo(page: page) },
                onRemove: { page in bookmarks.remove(page: page, for: bookmarkKey) },
                onToggleCurrent: {
                    toggleBookmarkCurrentPage()
                    return bookmarks.pages(for: bookmarkKey)
                }
            )
        }
        .fullScreenCover(isPresented: $showOutline) {
            TXTOutlinePanel(
                text: text ?? "",
                pageRanges: pageRanges,
                currentPage: currentPage
            ) { page in
                goTo(page: page, announce: true)
            }
        }
        .alert("跳转页码", isPresented: $showJumpPrompt) {
            TextField("页码", text: $jumpDraft)
                .keyboardType(.numberPad)
            Button("取消", role: .cancel) { jumpDraft = "" }
            Button("跳转") { commitJump() }
        } message: {
            Text("当前第 \(currentPage + 1) 页，共 \(pageRanges.count) 页。输入 1 到 \(pageRanges.count) 之间的页码。")
        }
        .notice($notice)
    }

    private var currentRange: NSRange {
        guard pageRanges.indices.contains(currentPage) else {
            return NSRange(location: 0, length: 0)
        }
        return pageRanges[currentPage]
    }

    // MARK: - 顶部 / 底部

    private var topChrome: some View {
        HStack(spacing: Tokens.Spacing.s) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(Tokens.textStyle(.body, weight: .semibold))
                    .foregroundStyle(palette.label)
                    .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                    .background(.regularMaterial, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("返回")

            Spacer(minLength: 0)

            Text(fileURL.lastPathComponent)
                .font(Tokens.textStyle(.footnote))
                .foregroundStyle(palette.secondaryLabel)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, Tokens.Spacing.s)
                .frame(maxWidth: 200)
        }
        .padding(.horizontal, Tokens.Spacing.m)
        .padding(.top, Tokens.Spacing.xs)
    }

    private var toolbar: some View {
        HStack(spacing: Tokens.Spacing.xxs) {
            toolbarButton("字号大小", systemImage: "textformat.size") { showSettings = true }
            toolbarButton("目录", systemImage: "list.bullet") { showOutline = true }
            toolbarButton("搜索", systemImage: "magnifyingglass") { showFind = true }
            highlightButton

            let marked = bookmarks.isBookmarked(page: currentPage, for: bookmarkKey)
            toolbarButton(
                marked ? "书签（当前页已加）" : "书签",
                systemImage: marked ? "bookmark.fill" : "bookmark"
            ) {
                showBookmarks = true
            }

            Spacer(minLength: 0)

            pageIndicator
        }
        .padding(.horizontal, Tokens.Spacing.s)
        .frame(height: Tokens.toolbarHeight)
        .frame(maxWidth: .infinity)
        .foregroundStyle(palette.label)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// 「画线」：开着时正文上叠一层段落热区，点哪段画哪段（再点取消）。
    ///
    /// 不做「长按选中文字再拖」那套：TXT 是自绘正文，没有文本选择，
    /// 按段落点是单手能完成的最小动作，也正好对上「一眼一段」的阅读习惯。
    private var highlightButton: some View {
        Button {
            toggleHighlightMode()
        } label: {
            Image(systemName: "highlighter")
                .font(Tokens.textStyle(.body))
                .foregroundStyle(highlightMode ? palette.surface : palette.label)
                .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                .background {
                    if highlightMode {
                        Capsule().fill(palette.label)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(highlightMode ? "画线（已开启，点段落画线）" : "画线")
    }

    /// 段落热区覆盖层：位置来自 `TextPaginator.paragraphBoxes`，与绘制同一套测量。
    ///
    /// 命中高度不足一段时补到 44pt（人体工学下限），上下居中——补出来的部分
    /// 可能压到相邻段的边，所以按段落顺序叠，后画的在上，点到的仍是最近的那段。
    private func highlightOverlay(pageSize: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            // 兜底层：一是吃掉落在段间空隙上的点按（画线模式下误触不该翻页），
            // 二是万一某个热区的填充没吃到点击（Color.clear / 纯描边都只有边线可点），
            // 这里按几何位置自己找一次段落——两条路都通向同一次 toggleHighlight。
            Color.white.opacity(0.001)
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture(coordinateSpace: .local)
                        .onEnded { value in
                            if let box = paragraphBox(at: value.location) {
                                toggleHighlight(box)
                            } else {
                                notice = "轻点某一段即可画线"
                            }
                        }
                )

            ForEach(paragraphBoxes, id: \.index) { box in
                let height = max(box.rect.height, Tokens.minHitTarget)
                Button {
                    toggleHighlight(box)
                } label: {
                    // 只描虚线、不填可见底色：填淡色会让「还没画线的段落」看起来像已经画过了。
                    // 底下仍要一层真的画出来的实色（alpha 0.02 → 5/255，肉眼看不出），
                    // 否则整块矩形不吃点击，只有那 1pt 边线能点中。
                    ZStack {
                        Color.accentColor.opacity(0.02)
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(
                                Color.accentColor.opacity(0.35),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                            )
                    }
                }
                .buttonStyle(.plain)
                .frame(width: max(box.rect.width, 1), height: height)
                .contentShape(Rectangle())
                .offset(x: box.rect.minX, y: box.rect.midY - height / 2)
                .accessibilityLabel("第 \(box.index + 1) 段")
                .accessibilityHint("轻点画线，已画线时轻点取消")
            }
        }
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
    }

    /// 页码胶囊放在工具条右端：翻页是阅读里最高频的动作，得留在拇指区。
    @ViewBuilder
    private var pageIndicator: some View {
        let label = PageNavigator.label(currentIndex: currentPage, pageCount: pageRanges.count)
        if !label.isEmpty {
            Button {
                jumpDraft = ""
                showJumpPrompt = true
            } label: {
                Text(label)
                    .font(Tokens.textStyle(.caption, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.label)
                    .padding(.horizontal, Tokens.Spacing.s)
                    .frame(height: 28)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(palette.separator.opacity(0.7), lineWidth: 0.5))
                    .frame(minWidth: Tokens.minHitTarget, minHeight: Tokens.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("第 \(currentPage + 1) 页，共 \(pageRanges.count) 页")
            .accessibilityHint("轻点输入页码跳转")
        }
    }

    private func toolbarButton(
        _ label: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(Tokens.textStyle(.body))
                .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - 交互

    private func handleTap(x: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        if x < width / 3 {
            turnPage(by: -1)
        } else if x > width * 2 / 3 {
            turnPage(by: 1)
        } else {
            withAnimation(.easeInOut(duration: 0.18)) { showToolbar.toggle() }
        }
    }

    private func turnPage(by delta: Int) {
        let target = currentPage + delta
        guard pageRanges.indices.contains(target) else {
            notice = delta > 0 ? "已经是最后一页" : "已经是第一页"
            return
        }
        goTo(page: target)
    }

    private func goTo(page: Int, announce: Bool = false) {
        guard pageRanges.indices.contains(page) else { return }
        currentPage = page
        recordProgress()
        // 画线模式下换页：热区必须跟着换，否则点到的还是上一页的段落
        if highlightMode { refreshParagraphBoxes() }
        // 真的翻过去了才把工具条露出来：用户刚手动跳页，需要看到页码与书签状态
        if announce { showToolbar = true }
    }

    private func commitJump() {
        let raw = jumpDraft
        jumpDraft = ""
        guard let index = PageNavigator.index(fromUserInput: raw, pageCount: pageRanges.count) else {
            notice = "请输入 1 到 \(max(pageRanges.count, 1)) 之间的页码"
            return
        }
        goTo(page: index, announce: true)
    }

    private func toggleBookmarkCurrentPage() {
        let now = bookmarks.toggle(page: currentPage, for: bookmarkKey)
        showToolbar = true
        notice = now ? "已加书签：第 \(currentPage + 1) 页" : "已移除书签：第 \(currentPage + 1) 页"
    }

    /// 进 / 出画线模式。进入时现算一遍热区：续读进来的页面此前没算过。
    private func toggleHighlightMode() {
        highlightMode.toggle()
        showToolbar = true
        if highlightMode {
            refreshParagraphBoxes()
            notice = paragraphBoxes.isEmpty ? "这一页还没有可画线的正文" : "轻点某一段即可画线，已画过的段落再点取消"
        }
    }

    private func toggleHighlight(_ box: ParagraphBox) {
        let active = highlights.toggle(box.range, for: bookmarkKey)
        notice = active ? "已画线：第 \(box.index + 1) 段" : "已取消画线：第 \(box.index + 1) 段"
        // 底色是富文本属性：改了就要重新造富文本并重画（页尺寸不变，页码不动）
        repaginate(pageSize: lastPageSize)
    }

    /// 按点位置找热区：按 44pt 补高、上下居中，与绘制完全同一套矩形；
    /// 补高后会互相压边，所以倒序取（后画的在上，点到的算后画那段）。
    private func paragraphBox(at point: CGPoint) -> ParagraphBox? {
        for box in paragraphBoxes.reversed() {
            let height = max(box.rect.height, Tokens.minHitTarget)
            let rect = CGRect(
                x: box.rect.minX,
                y: box.rect.midY - height / 2,
                width: max(box.rect.width, 1),
                height: height
            )
            if rect.contains(point) { return box }
        }
        return nil
    }

    /// 重算本页段落热区。画线模式下翻页也要跟着来一次，否则热区还停在上页。
    private func refreshParagraphBoxes() {
        guard let attributed, paragraphs.isEmpty == false,
              lastPageSize.width > 1, lastPageSize.height > 1,
              currentRange.length > 0 else {
            paragraphBoxes = []
            return
        }
        paragraphBoxes = TextPaginator.paragraphBoxes(
            attributed: attributed,
            paragraphs: paragraphs,
            pageRange: currentRange,
            pageSize: lastPageSize
        )
    }

    /// 书签键：库内相对路径，改名/移动后仍能对上（`BookmarkStore` 自己搬键）
    private var bookmarkKey: String {
        let relative = settingsStore.relativePath(of: fileURL)
        return relative.isEmpty ? fileURL.lastPathComponent : relative
    }

    private var settingsBinding: Binding<ReaderSettings> {
        Binding(
            get: { settings ?? ReaderSettings() },
            set: { newValue in
                settings = newValue
                settingsStore.setOverride(for: fileURL, settings: newValue)
            }
        )
    }

    // MARK: - 载入 / 分页 / 进度

    private func load() {
        let store = ReaderSessionStore(context: modelContext)
        session = store

        let loaded = settingsStore.settings(for: fileURL)
        settings = loaded

        guard let raw = TextFileDecoder.text(at: fileURL) else {
            loadError = "这份文件读不出来，可能编码不支持或内容已损坏"
            return
        }
        guard raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            loadError = "这是一份空文件"
            return
        }
        guard raw.count <= Self.maxCharacters else {
            isTooLarge = true
            return
        }

        text = raw
        // 续读：先把页码夹到合法范围，等分页出来再落到 `currentPage`
        currentPage = max(store.progress(for: fileURL)?.pageIndex ?? 0, 0)
        repaginateNow()
    }

    /// 用当前设置与画布尺寸重排；尺寸还没量出来就等 `onChange`。
    private func repaginateNow() {
        guard lastPageSize.width > 1, lastPageSize.height > 1 else { return }
        repaginate(pageSize: lastPageSize)
    }

    /// 画布尺寸变化（首帧 / 旋转 / 分屏）：记下可用页面积，再按新尺寸重排。
    private func canvasDidResize(_ size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        guard size != lastPageSize else { return }
        lastPageSize = size
        repaginate(pageSize: size)
    }

    private func repaginate(pageSize: CGSize) {
        guard let text, let settings else { return }
        guard pageSize.width > 1, pageSize.height > 1 else { return }

        // 每次重排都重新造富文本：字号/字体/主题都可能变，画线底色也在这里带上
        let attributed = TXTTextStyle.attributed(
            text: text,
            settings: settings,
            color: UIColor(palette.ink),
            highlights: highlights.ranges(for: bookmarkKey),
            highlightColor: Self.highlightColor
        )
        let ranges = TextPaginator.pageRanges(attributed: attributed, pageSize: pageSize)
        let paragraphRanges = TextParagraphs.ranges(in: text)
        let clamped = PageNavigator.clamp(currentPage, pageCount: ranges.count)
        let visiblePage = ranges.indices.contains(clamped) ? ranges[clamped] : NSRange(location: 0, length: 0)

        self.attributed = attributed
        self.pageRanges = ranges
        self.currentPage = clamped
        self.paragraphs = paragraphRanges
        // 分页变了，段落热区也必须重算：页边界一动，上一页的矩形就对不上了。
        // 这里直接用本次算出来的局部值，不回头读 @State（同一次调用里刚赋值就再读，
        // 拿到的是哪一版取决于 SwiftUI 的更新时点，没必要赌）。
        self.paragraphBoxes = highlightMode
            ? TextPaginator.paragraphBoxes(
                attributed: attributed,
                paragraphs: paragraphRanges,
                pageRange: visiblePage,
                pageSize: pageSize
            )
            : []

        // 真正渲染成功才记「最近阅读」（用户的要求：没渲染出来就不记）
        session?.markOpened(fileURL: fileURL, pageIndex: currentPage, pageCount: ranges.count)
    }

    /// 画线底色：系统黄压到 38%。深浅两套主题共用——底色太深会盖住正文，
    /// 而用户画线是为了「回看时一眼找到」，不是为了盖掉字。
    /// 写成计算属性：`static let` 持有非 Sendable 的 `UIColor`，在严格并发下会被判不安全。
    private static var highlightColor: UIColor {
        UIColor.systemYellow.withAlphaComponent(0.38)
    }

    private func recordProgress() {
        session?.updateProgress(
            fileURL: fileURL,
            pageIndex: currentPage,
            pageCount: pageRanges.count
        )
    }
}
#endif
