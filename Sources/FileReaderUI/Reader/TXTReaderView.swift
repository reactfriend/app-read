#if !os(macOS)
import SwiftUI
import SwiftData
import UIKit
import FileReaderCore

/// 长按选中结果（U2）：范围用于画线 / 搜索，原文用于弹层说明与复制。
struct SelectedSentence: Equatable {
    let range: NSRange
    let text: String
}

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

    /// 首次分页前待恢复的字符偏移（T1）：续读、改字号都靠它回到同一句话
    @State private var pendingOffset: Int?

    @State private var showToolbar = true
    @State private var showSettings = false
    @State private var showFind = false
    @State private var findSeed = ""
    @State private var showBookmarks = false
    @State private var showOutline = false
    @State private var showJumpPrompt = false
    @State private var jumpDraft = ""
    @State private var notice: String?
    @State private var brightness = BrightnessController()
    @State private var bookmarks = BookmarkStore(indexURL: BookmarkStore.defaultIndexURL())
    @State private var highlights = HighlightStore(indexURL: HighlightStore.defaultIndexURL())

    /// 朗读（T8）：控制器在 Core 层，这里只管「按哪句高亮、读完翻页」。
    /// 用 `@StateObject` 而不是 `@State`：`@Published` 的变化要靠 `objectWillChange` 推给视图，
    /// `@State` 只持有对象、不订阅——实测后果是点了朗读按钮，工具条那格一直停在「朗读本页」。
    @StateObject private var speech = SpeechController()
    /// 正在读的那一句在本页的矩形（整句跨行 = 行并集）
    @State private var speechBox: CGRect?
    /// 读完这一页自动翻页接着读（用户手动点「朗读本页」时打开，停止后不再翻）
    @State private var autoContinueSpeech = false

    /// 整篇的段落范围：画线按段落点，序号用段落序号
    @State private var paragraphs: [NSRange] = []
    /// 本页每段的热区（UIKit 坐标，与正文绘制同一套测量）
    @State private var paragraphBoxes: [ParagraphBox] = []
    /// 画线模式：开着时正文上叠透明按钮，点哪段画哪段
    @State private var highlightMode = false

    /// 长按选中的那一句（U2）。有值时弹动作面板，取消后清空。
    @State private var selection: SelectedSentence?
    @State private var showSelectionActions = false
    /// T7：选中的那句 + 面板开关。面板整页打开，关掉即清空选中
    @State private var aiSelection: SelectedSentence?
    @State private var showAIAsk = false
    /// 长按松手的那一下常被系统再当成一次点按（翻页 / 收工具条）：
    /// 用一个时间戳在 0.6s 内吞掉紧随其后的 tap，避免「刚选中就翻页」。
    @State private var selectionGuard = Date.distantPast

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
        // U2：先选内容 → 再选动作。这句原文放在弹层说明里，用户一眼能确认选中的是不是想要的。
        .confirmationDialog(
            "已选中一句",
            isPresented: $showSelectionActions,
            titleVisibility: .visible,
            presenting: selection
        ) { item in
            Button("画线这一段") { highlightSelection(item) }
            Button("复制") {
                UIPasteboard.general.string = item.text
                notice = "已复制这一句"
                selection = nil
            }
            Button("在书内搜索") {
                findSeed = item.text
                showFind = true
                selection = nil
            }
            // T7：默认关（`isReady` 为假）时这一项根本不存在——关闭状态下没有任何出网入口
            if settingsStore.aiConfig.isReady {
                Button("问 AI") {
                    aiSelection = item
                    showAIAsk = true
                    selection = nil
                }
            }
            Button("取消", role: .cancel) { selection = nil }
        } message: { item in
            Text(item.text)
        }
        .fullScreenCover(isPresented: $showAIAsk, onDismiss: { aiSelection = nil }) {
            if let aiSelection {
                AIAskView(
                    fileName: fileURL.lastPathComponent,
                    selection: aiSelection.text,
                    config: settingsStore.aiConfig
                )
            }
        }
        .task { load() }
        .onDisappear {
            // 离开阅读页就停：后台还在念同一本书是「听书」才会有的预期，这里不装
            speech.stop()
            brightness.restore()
        }
        .onChange(of: speech.currentChunkRange) { _, _ in refreshSpeechBox() }
        .onChange(of: currentPage) { _, _ in refreshSpeechBox() }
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
                        // 长按取句（U2）：微信读书 / Kindle 都是「先选内容 → 浮层选动作」。
                        // 先长按 0.45s，再等一个零距离拖动拿坐标——SwiftUI 的
                        // `LongPressGesture` 自己不带位置，sequenced 之后的位置才可读。
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.45)
                                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                                .onEnded { value in
                                    guard case .second(true, let drag?) = value else { return }
                                    selectSentence(at: drag.location, pageSize: pageSize)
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

                // 朗读高亮（T8）：只标「正在读的这句」，不盖住正文。
                // 放在热区覆盖层下面一层，画线模式开着时仍以画线热区为准。
                if attributed != nil, let speechBox {
                    speechHighlight(speechBox)
                        .padding(.horizontal, (settings?.margin.horizontalInset).map { CGFloat($0) } ?? 20)
                        .padding(.top, Tokens.Spacing.xl + TXTTextStyle.topChromeInset)
                        .padding(.bottom, Tokens.Spacing.xl + TXTTextStyle.bottomChromeInset)
                        .allowsHitTesting(false)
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
            // 版式预设（U3）会连带改行距 / 段距，不重排的话页码与缓存都对不上
            .onChange(of: settings?.lineHeight) { _, _ in repaginateNow() }
            .onChange(of: settings?.paragraphSpacing) { _, _ in repaginateNow() }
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
                    ReaderSettingsPanel(
                        settings: settingsBinding,
                        showsFontFamily: true,
                        formatNote: "字号 / 字体 / 页边距只影响当前这份文件，其余跟随全局默认。",
                        sampleText: sampleParagraph
                    )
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
            TXTFindPanel(text: text ?? "", pageRanges: pageRanges, seed: findSeed) { page in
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

    /// 底部工具条（T5）：项由能力表生成，这里只声明「TXT 支持哪些能力」并接收点击。
    private var toolbar: some View {
        let marked = bookmarks.isBookmarked(page: currentPage, for: bookmarkKey)
        let items = ReaderToolbar.items(
            .text,
            engine: .text,
            state: ReaderToolbarState(
                isBookmarked: marked,
                isHighlightActive: highlightMode,
                isSpeaking: speech.isSpeaking
            )
        )
        return FRReaderToolbar(
            items: items,
            labelColor: palette.label,
            surfaceColor: palette.surface
        ) { kind in
            switch kind {
            case .textSettings: showSettings = true
            case .outline: showOutline = true
            case .search:
                // 从工具条进来是空搜索；从长按选句进来走弹层里的那个按钮，自带关键词
                findSeed = ""
                showFind = true
            case .highlight: toggleHighlightMode()
            case .listen:
                // 朗读与画线互斥：画线模式开着时正文上是热区，朗读高亮会被遮住
                if speech.isSpeaking {
                    stopSpeech()
                    notice = "已停止朗读"
                } else {
                    if highlightMode { toggleHighlightMode() }
                    startSpeech()
                }
            case .bookmarks: showBookmarks = true
            case .annotations, .bookmarkToggle: break
            }
        } trailing: {
            pageIndicator
        }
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
    ///
    /// U4：这一格显示什么由 `settings.topProgress` 决定——页码 / 剩余百分比 / 隐藏。
    /// 位置不动（拇指区比顶部中间好够），只换文案或整块收起来。
    @ViewBuilder
    private var pageIndicator: some View {
        let style = settings?.topProgress ?? .page
        let label = ReaderProgressLabel.text(
            style: style,
            pageIndex: currentPage,
            pageCount: pageRanges.count
        )
        if let label, !label.isEmpty {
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

    // MARK: - 交互

    private func handleTap(x: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        // 长按松手后的那一下不算点按（否则刚选中就翻页 / 收工具条）
        guard Date().timeIntervalSince(selectionGuard) > 0.6 else { return }
        if x < width / 3 {
            turnPage(by: -1)
        } else if x > width * 2 / 3 {
            turnPage(by: 1)
        } else {
            withAnimation(.easeInOut(duration: 0.18)) { showToolbar.toggle() }
        }
    }

    /// 长按取句：坐标 → 字符位置 → 句子范围。位置换算交给 `TextHitTester`（与绘制同一套 frame），
    /// 句子边界交给 `SentenceRange`（纯逻辑，能单测）。
    private func selectSentence(at point: CGPoint, pageSize: CGSize) {
        guard let text, let attributed else { return }
        guard pageSize.width > 1, pageSize.height > 1 else { return }
        guard pageRanges.indices.contains(currentPage) else { return }

        let pageStart = pageRanges[currentPage].location
        guard let index = TextHitTester.charIndex(
            at: point,
            in: attributed,
            pageStart: pageStart,
            pageSize: pageSize
        ) else {
            notice = "这里没有可选的正文"
            return
        }

        let range = SentenceRange.expand(in: text, around: index)
        let source = text as NSString
        guard range.length > 0, range.location + range.length <= source.length else {
            notice = "这里没有可选的正文"
            return
        }

        // 长按松手常被系统再算一次点按：记时间戳，紧随其后的 tap 直接吞掉
        selectionGuard = Date()
        selection = SelectedSentence(range: range, text: source.substring(with: range))
        showSelectionActions = true
    }

    /// 选句后画线：仍按「段」写（与既有画线粒度、书签键一致），不是按句子碎片。
    private func highlightSelection(_ item: SelectedSentence) {
        guard let text else { return }
        let paragraph = ParagraphRange.expand(in: text, around: item.range.location)
        let target = paragraph.length > 0 ? paragraph : item.range
        let active = highlights.toggle(target, for: bookmarkKey)
        notice = active ? "已画线：这一句所在的段落" : "已取消这一段画线"
        selection = nil
        repaginate(pageSize: lastPageSize)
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

    /// 朗读高亮：淡黄底 + 细描边，透明到不压住字。
    private func speechHighlight(_ rect: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(Self.highlightColor).opacity(0.55))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1)
                )
                .frame(width: max(rect.width, 1), height: max(rect.height, 1))
                .offset(x: rect.minX, y: rect.minY)
        }
        .accessibilityHidden(true)
    }

    /// 算出「正在读的这句」在当前页的矩形；这句不在当前页（跨页 / 已翻页）就把框清掉。
    private func refreshSpeechBox() {
        guard let attributed, let chunkRange = speech.currentChunkRange,
              currentRange.length > 0, NSIntersectionRange(chunkRange, currentRange).length > 0,
              lastPageSize.width > 1, lastPageSize.height > 1 else {
            speechBox = nil
            return
        }
        speechBox = TextPaginator.boxes(
            for: [chunkRange],
            attributed: attributed,
            pageRange: currentRange,
            pageSize: lastPageSize
        ).first?.rect
    }

    /// 开始朗读（T8 / U6）：从当前页第一个字起读，读完这本的这一页自动翻页接着读。
    /// `location` 显式传入是为了「翻页后立刻接着读」——那一刻 `currentRange` 还是旧页的。
    private func startSpeech(from location: Int? = nil) {
        guard let text else {
            notice = "这一页没有可朗读的正文"
            return
        }
        let start = location ?? currentRange.location
        guard currentRange.length > 0 else {
            notice = "这一页没有可朗读的正文"
            return
        }
        showToolbar = true
        autoContinueSpeech = true
        speech.onFinishAll = { continueSpeechAfterPage() }
        speech.start(text: text, from: start)
        speech.updateNowPlaying(
            title: fileURL.lastPathComponent,
            detail: ReaderProgressLabel.pageLabel(pageIndex: currentPage, pageCount: pageRanges.count)
        )
    }

    private func stopSpeech() {
        autoContinueSpeech = false
        speech.onFinishAll = nil
        speech.stop()
        speechBox = nil
    }

    /// 读完一页：还有下一页就翻过去接着读，最后一页停下并说明。
    private func continueSpeechAfterPage() {
        guard autoContinueSpeech else { return }
        guard currentPage + 1 < pageRanges.count else {
            autoContinueSpeech = false
            notice = "已读到最后一页"
            return
        }
        let next = currentPage + 1
        goTo(page: next)
        startSpeech(from: pageRanges[next].location)
    }

    /// 书签键：库内相对路径，改名/移动后仍能对上（`BookmarkStore` 自己搬键）
    private var bookmarkKey: String {
        let relative = settingsStore.relativePath(of: fileURL)
        return relative.isEmpty ? fileURL.lastPathComponent : relative
    }

    /// 设置面板顶部的样张：取当前书的第一段，改字号 / 字体 / 页边距时它立刻重排（U5）。
    private var sampleParagraph: String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let firstLine = trimmed
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .first
            .map(String.init) ?? trimmed
        return String(firstLine.prefix(140))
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
        // 续读：先按字符偏移恢复（改过字号也能回到同一句话），没有锚点再退回页码
        pendingOffset = store.anchor(for: fileURL, engine: .text)?.charOffset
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

        // 重排前先记住「当前页首字符」：改字号后页码会变，字符位置不变
        let carriedOffset = pendingOffset
            ?? (pageRanges.indices.contains(currentPage) ? pageRanges[currentPage].location : nil)

        // 每次重排都重新造富文本：字号/字体/主题都可能变，画线底色也在这里带上
        let attributed = TXTTextStyle.attributed(
            text: text,
            settings: settings,
            color: UIColor(palette.ink),
            highlights: highlights.ranges(for: bookmarkKey),
            highlightColor: Self.highlightColor
        )

        // T3：同内容 + 同参数的分页结果直接读缓存，省掉整篇 CoreText 量页
        let cacheKey = layoutKey(settings: settings, pageSize: pageSize)
        let ranges: [NSRange]
        if let cacheKey, let cached = layoutCache.pageLengths(for: cacheKey),
           cached.reduce(0, +) == text.utf16.count {
            ranges = TXTPageMath.ranges(pageLengths: cached)
        } else {
            ranges = TextPaginator.pageRanges(attributed: attributed, pageSize: pageSize)
            if let cacheKey {
                layoutCache.store(pageLengths: ranges.map(\.length), for: cacheKey)
            }
        }

        let paragraphRanges = TextParagraphs.ranges(in: text)
        let clamped: Int
        if let carriedOffset {
            clamped = TXTPageMath.pageIndex(forLocation: carriedOffset, in: ranges)
        } else {
            clamped = PageNavigator.clamp(currentPage, pageCount: ranges.count)
        }
        let visiblePage = ranges.indices.contains(clamped) ? ranges[clamped] : NSRange(location: 0, length: 0)

        self.attributed = attributed
        self.pageRanges = ranges
        self.currentPage = clamped
        self.pendingOffset = nil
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

        // 锚点先写：改字号 / 换设备后都能回到这一句（T1）
        let progression: Double? = ranges.count > 0
            ? Double(clamped + 1) / Double(ranges.count)
            : nil
        if let anchor = ReadingAnchor.text(charOffset: visiblePage.location, progression: progression) {
            session?.setAnchor(anchor, for: fileURL)
        }
        // 真正渲染成功才记「最近阅读」（用户的要求：没渲染出来就不记）
        session?.markOpened(fileURL: fileURL, pageIndex: clamped, pageCount: ranges.count)
    }

    /// 分页缓存的 key：只有真能影响断行的输入才进 key，改主题不该让缓存失效。
    private func layoutKey(settings: ReaderSettings, pageSize: CGSize) -> LayoutKey? {
        guard let contentID = session?.bookID(for: fileURL) else { return nil }
        return LayoutKey(
            contentID: contentID,
            fontSize: Double(settings.fontSize),
            lineSpacing: settings.lineHeight,
            paragraphSpacing: settings.paragraphSpacing,
            fontFamily: settings.fontFamily.rawValue,
            width: Double(pageSize.width),
            height: Double(pageSize.height)
        )
    }

    /// 分页缓存目录：`Documents/.reader/layout`，可丢的派生物，不进备份也不进回收站。
    private var layoutCache: LayoutCache {
        LayoutCache(directory: LayoutCache.defaultDirectory())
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
            pageCount: pageRanges.count,
            charOffset: pageRanges.indices.contains(currentPage) ? pageRanges[currentPage].location : nil
        )
    }
}
#endif
