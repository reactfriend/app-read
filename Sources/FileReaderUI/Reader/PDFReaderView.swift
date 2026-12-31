#if !os(macOS)
import SwiftUI
import PDFKit
import UIKit
import SwiftData
import FileReaderCore

/// PDF 阅读器（文档 §6）：PDFKit 正文 + 划选批注工具条 + 批注列表 + 显隐开关 + 写回保存。
///
/// 工具栏进阅读器就展开，点页面切换显隐；批注相关全部走 `PDFAnnotationController`，视图不直接改 `PDFAnnotation`。
/// 旁挂记录（最近阅读、待同步标记）统一走 `ReaderSessionStore`。
public struct PDFReaderView: View {

    public let fileURL: URL

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    /// 文件级设置的唯一实例由 `RootTabView` 经 environment 下发（BUG 清单 B28）
    @Environment(SettingsStore.self) private var settingsStore
    @State private var session: ReaderSessionStore?
    @State private var document: PDFDocument?
    @State private var controller: PDFAnnotationController?
    @State private var settings: ReaderSettings?
    @State private var brightness = BrightnessController()

    /// 工具条初始可见：一进来就有「返回」，避免点页面唤不出工具条时用户被困在阅读器里。
    /// 想沉浸阅读点一下正文就收起，再点一下展开。（`-frShowChrome` 因此变成冗余开关，保留不影响行为。）
    @State private var showToolbar = true
    @State private var showPanel = false
    @State private var showExitChoice = false
    @State private var showAnnotationList = false
    @State private var saveError: String?
    /// 非阻塞提示：上次未保存的批注、保存成功都走这里，不弹窗打断阅读
    @State private var notice: String?

    /// 本轮改动计数：弹窗里的 N 与明细。落库的记录只是崩溃兜底，界面以这里为准。
    @State private var tally = EditTally()
    /// `PDFAnnotationController` 不是可观察对象：批注显隐变化后靠这个令牌让工具条重算标题
    @State private var chromeRevision = 0
    @State private var pageCount = 0
    /// 续读起点：打开时从旁挂记录取，夹在有效页范围内，交给 `PDFKitRepresentable` 首帧定位
    @State private var initialPageIndex = 0
    /// 当前页：签名落在这一页；翻页时由 `onPageChanged` 同步
    @State private var currentPageIndex = 0
    /// B20：点页码胶囊后弹一个系统输入框跳页（居中、键盘自动弹出，比底部卡片更好按）
    @State private var showJumpPrompt = false
    @State private var jumpDraft = ""

    /// 手绘模式（文档 §6.2）：开启后页面上的拖拽变成笔迹，不再滚动
    @State private var isInking = false
    @State private var showSignaturePad = false

    /// 加密 PDF（文档 §13.3 验证边界）：先解锁再渲染，密码错留在面板内重试
    @State private var lockedDocument: PDFDocument?
    @State private var showPasswordPrompt = false
    /// 真的打不开（`PDFDocument(url:)` 返回 nil）才置 true。
    /// 之前只判断 `document == nil`，而 `document` 要等 `.task` 里同步解析完才有值，
    /// 于是任何一次正常打开都会先闪一帧「无法打开 / 这个 PDF 可能已损坏」（录屏 03:57 实测）。
    @State private var didFailToLoad = false

    // 工具条三件套（需求：目录 / 搜索 / 书签）
    @State private var showOutline = false
    @State private var showSearch = false
    @State private var showBookmarks = false
    /// 书签按「库内相对路径」存，改名/移动后仍在（`BookmarkStore` 自己处理搬键）
    @State private var bookmarks = BookmarkStore(indexURL: BookmarkStore.defaultIndexURL())

    // 划选态：选区 + 选区在 PDFView 视图坐标里的矩形（用来定位浮动工具条）
    @State private var selection: PDFSelection?
    @State private var selectionRect: CGRect = .zero
    @State private var clearSelectionToken = 0

    /// 朗读（T8）：PDF 是固定版式，按页取字读，不做逐句高亮（无行级坐标映射）。
    /// `@StateObject`：`@Published` 要靠 `objectWillChange` 才能把「正在播」推到工具条。
    @StateObject private var speech = SpeechController()

    // 批注列表跳转、评论输入
    @State private var jump: PDFJump?
    @State private var commentTarget: PDFSelection?
    @State private var commentDraft = ""

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var body: some View {
        Group {
            if let document, let controller, let settings {
                content(document: document, controller: controller, settings: settings)
            } else if lockedDocument != nil || didFailToLoad {
                FREmptyState(
                    title: lockedDocument == nil ? "无法打开" : "需要密码",
                    systemImage: lockedDocument == nil ? "doc.questionmark" : "lock.doc",
                    message: lockedDocument == nil
                        ? "这个 PDF 可能已损坏"
                        : "这个 PDF 受密码保护，输入密码后可继续阅读"
                )
            } else {
                // 首帧/解析中：只放进度，绝不再把「无法打开」当loading态用
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // 画布底色跟阅读主题走（主题内部本身带深浅两套分量），不再写死黑
        .background(Tokens.palette(for: settings?.theme ?? .light).surface.ignoresSafeArea())
        .task { prepare() }
        .onDisappear {
            stopSpeech()
            brightness.restore()
        }
        .sheet(isPresented: $showPasswordPrompt) {
            PasswordPromptView(
                fileName: fileURL.lastPathComponent,
                onUnlock: { unlock($0) },
                onCancel: {
                    showPasswordPrompt = false
                    dismiss()
                }
            )
            .presentationDetents([.height(280)])
        }
    }

    // MARK: - 主体

    @ViewBuilder
    private func content(
        document: PDFDocument,
        controller: PDFAnnotationController,
        settings: ReaderSettings
    ) -> some View {
        let palette = Tokens.palette(for: settings.theme)

        ZStack(alignment: .bottom) {
            PDFKitRepresentable(
                document: document,
                mode: settings.pageTurnMode,
                // 画布用「纸张色」而不是更暗的底色：单页 PDF 比屏幕短，底部必然留白，
                // 底色和纸一样时那片白就是页面本身的延续，不再是一条灰带（录屏 03:59 实测观感问题）。
                background: UIColor(palette.surface),
                clearSelectionToken: clearSelectionToken,
                jump: jump,
                initialPageIndex: initialPageIndex,
                isInking: isInking,
                onTap: {
                    #if DEBUG
                    TapTrace.log("view.onTap inking=\(isInking) showToolbar=\(showToolbar) selLen=\(selection?.string?.count ?? -1)")
                    #endif
                    // 手绘模式下不弹工具条：这一下点在捕获层上本来也到不了这里，兜底防误开
                    guard !isInking else { return }
                    // 有「真选区」时不切换工具条：这一次点击属于文本选择，不是唤出工具栏。
                    // 只判 nil 会踩坑：单击后 PDFKit 常留下一个零长度选区，那样第二次点正文就再也打不开工具条
                    // （UI 走查实测：第一下收起成功、第二下展不开）。
                    if let text = selection?.string, !text.isEmpty { return }
                    withAnimation(.easeInOut(duration: 0.18)) { showToolbar.toggle() }
                    #if DEBUG
                    TapTrace.log("view.onTap -> showToolbar=\(showToolbar)")
                    #endif
                },
                onSelectionChanged: { newSelection, rect in
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selection = newSelection
                        selectionRect = newSelection == nil ? .zero : rect
                    }
                },
                onPageChanged: { index, total in
                    currentPageIndex = index
                    recordProgress(pageIndex: index, pageCount: total)
                },
                onInkFinished: { strokes, index in
                    addInk(strokes, pageIndex: index, controller: controller)
                }
            )
            .ignoresSafeArea()

            // 划选浮动工具条：按 PDFView 视图坐标定位，因此同样忽略安全区，坐标系才对得上
            if let selection, selectionRect != .zero {
                GeometryReader { proxy in
                    AnnotationToolbar(
                        onHighlight: { color in
                            addMarkup(selection, type: .highlight, color: color, controller: controller)
                        },
                        onUnderline: {
                            addMarkup(selection, type: .underline, color: .systemBlue, controller: controller)
                        },
                        onStrikeOut: {
                            addMarkup(selection, type: .strikeOut, color: .systemRed, controller: controller)
                        },
                        onComment: {
                            commentDraft = ""
                            commentTarget = selection
                        },
                        onDismiss: { clearSelection() }
                    )
                    .position(x: anchorX(width: proxy.size.width), y: anchorY(height: proxy.size.height))
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }

            // 工具条按需插入/移除，而不是「常驻 + 改透明度 + 关命中判定」。
            // 后者在模拟器实测里有坑：收起再展开时透明度回来了、命中判定没回来，
            // 界面看着有工具条、点上去没反应（AX 报 hit point {-1,-1}）。
            if showToolbar {
                toolbar(document: document, controller: controller, palette: palette)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // 顶部固定栏（2026-12-30 布局）：左「返回 + 目录」、中「文件名」、右「搜索 + 书签」。
        // 不再跟 `showToolbar` 收起：定位类动作要一直在；保存 / 批注列表 / 手写签名
        // 挪到底部「更多」菜单（用户给的顶部只有搜索与书签两格）。
        .overlay(alignment: .top) {
            topBar(controller: controller, palette: palette)
        }
        // 沉浸阅读：状态栏常收。工具条出现时若状态栏还在，PDF 第一行正文会被
        // 「11:12」那排图标压住（iOS 走查截图实测），所以这里固定隐藏，
        // 让顶部只由浮层里的返回/更多胶囊负责。
        .statusBarHidden(true)
        // 页面级面板一律整页打开（.fullScreenCover），不从底部升一张伸缩卡：
        // 单手拿着手机时，屏幕下半部分是拇指区，底部卡片顶部的手柄总要够一下，
        // 目录/搜索/书签/批注/签名/字号这些「会停留一会儿」的界面不适合待在那儿。
        .fullScreenCover(isPresented: $showPanel) {
            NavigationStack {
                ScrollView {
                    ReaderSettingsPanel(settings: binding(fallback: settings))
                        .padding(Tokens.Spacing.l)
                }
                .navigationTitle("字号与版式")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { showPanel = false }
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showAnnotationList) {
            AnnotationListPanel(
                document: document,
                controller: controller,
                onJump: { pageIndex, bounds in
                    jump = PDFJump(pageIndex: pageIndex, bounds: bounds)
                    showAnnotationList = false
                },
                onEdit: { deleted in
                    guard deleted > 0 else { return }
                    tally.deleted += deleted
                    session?.recordEdit(fileURL: fileURL, deleted: deleted)
                }
            )
        }
        .fullScreenCover(isPresented: $showSignaturePad) {
            SignaturePadView(
                onCancel: { showSignaturePad = false },
                onFinish: { image in
                    showSignaturePad = false
                    addSignature(image, controller: controller)
                }
            )
        }
        .fullScreenCover(isPresented: $showOutline) {
            PDFOutlinePanel(document: document) { index in
                jumpTo(page: index)
            }
        }
        .fullScreenCover(isPresented: $showSearch) {
            PDFSearchPanel(document: document) { selection in
                guard let page = selection.pages.first else { return }
                let pageIndex = document.index(for: page)
                jump = PDFJump(
                    pageIndex: pageIndex,
                    bounds: selection.bounds(for: page)
                )
            }
        }
        .fullScreenCover(isPresented: $showBookmarks) {
            BookmarkPanel(
                pages: bookmarks.pages(for: bookmarkKey),
                currentPage: currentPageIndex,
                onJump: { page in jumpTo(page: page) },
                onRemove: { page in bookmarks.remove(page: page, for: bookmarkKey) },
                onToggleCurrent: {
                    toggleBookmarkCurrentPage()
                    return bookmarks.pages(for: bookmarkKey)
                }
            )
        }
        .alert("添加评论", isPresented: Binding(
            get: { commentTarget != nil },
            set: { if !$0 { commentTarget = nil } }
        )) {
            TextField("评论内容", text: $commentDraft, axis: .vertical)
            Button("取消", role: .cancel) { commentTarget = nil }
            Button("添加") { commitComment(controller) }
        } message: {
            Text("评论挂在选区末尾，随批注一起写回文件")
        }
        .alert("跳转页码", isPresented: $showJumpPrompt) {
            TextField("页码", text: $jumpDraft)
                .keyboardType(.numberPad)
            Button("取消", role: .cancel) { jumpDraft = "" }
            Button("跳转") { commitJump() }
        } message: {
            Text("当前第 \(currentPageIndex + 1) 页，共 \(pageCount) 页。输入 1 到 \(pageCount) 之间的页码。")
        }
        .confirmationDialog(exitTitle, isPresented: $showExitChoice, titleVisibility: .visible) {
            Button("保存并退出") { saveThenExit(controller) }
            Button("放弃修改", role: .destructive) { discardAndExit() }
            Button("继续阅读", role: .cancel) {}
        } message: {
            Text(exitMessage)
        }
        .alert("保存失败", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("好", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
        .notice($notice)
        .onChange(of: settings.brightness) { _, newValue in
            brightness.apply(newValue)
        }
        // 批注列表里也能切换显隐，关掉面板时同步工具条标题
        .onChange(of: showAnnotationList) { _, shown in
            if !shown { chromeRevision += 1 }
        }
        .onAppear { brightness.apply(settings.brightness) }
    }

    // MARK: - 退出弹窗文案（文档 §6.3：标题带 N，正文带明细）

    private var exitTitle: String {
        if let summary = session?.pendingSummary(for: fileURL) { return summary.title }
        return "有 \(tally.total) 处批注修改尚未保存到文件"
    }

    private var exitMessage: String {
        let detail = session?.pendingSummary(for: fileURL)?.detail ?? tally.summary
        if detail == "无改动" { return "离开后未保存的批注修改不会保留" }
        return "\(detail)。离开后未保存的批注修改不会保留"
    }

    // MARK: - 底部工具条（需求第 5 条）
    //
    // 固定 6 项：字号大小 / 目录 / 搜索 / 画线 / 显示注释（仅 PDF）/ 书签。
    // 返回、保存、批注列表、手写签名挪到顶部——底部再来 4 个按钮就只剩 6 个能放下，
    // 而 44pt 是 HIG 的命中区下限，不能再压。
    @ViewBuilder
    private func toolbar(
        document: PDFDocument,
        controller: PDFAnnotationController,
        palette: Tokens.Palette
    ) -> some View {
        // 批注显隐由 UIKit 侧开关，SwiftUI 靠读一次 revision 重算图标
        let annotationsVisible = controller.isAnnotationDisplayEnabled
        let _ = chromeRevision
        // 2026-12-30：目录 / 搜索 / 书签移到顶部固定栏，底部只留「其他功能」
        let items = ReaderToolbar.bottomItems(
            .pdf,
            engine: .pdf,
            state: ReaderToolbarState(
                isBookmarked: currentBookmarked,
                isInking: isInking,
                annotationsVisible: annotationsVisible,
                isSpeaking: speech.isSpeaking
            )
        )

        FRReaderToolbar(
            items: items,
            labelColor: palette.label,
            surfaceColor: palette.surface
        ) { kind in
            switch kind {
            case .textSettings: showPanel = true
            case .highlight: toggleInking()
            case .listen:
                if speech.isSpeaking {
                    stopSpeech()
                    notice = "已停止朗读"
                } else if isInking {
                    // 手绘模式会截走点按，朗读高亮/翻页都不会有，先退出再说
                    notice = "先结束画线再朗读"
                } else {
                    startSpeech(document: document)
                }
            case .annotations:
                controller.setAnnotationsHidden(annotationsVisible)
                chromeRevision += 1
            // 目录 / 搜索 / 书签走顶部固定栏（`handleTopBarTap`）
            case .outline, .search, .bookmarks, .bookmarkToggle: break
            }
        } leading: {
            bottomLeading(controller: controller, palette: palette)
        } trailing: {
            pageIndicator(palette: palette)
        }
    }

    /// 底部左端：「更多」菜单（批注列表 / 手写签名 / 有未保存批注时多一项「保存批注」）。
    ///
    /// 这两格原来在顶部右侧（保存 + 更多）。按 2026-12-30 的分区，顶部只剩搜索与书签两格，
    /// 所以下到底部左端。**保存不做常驻按钮**：底栏 4 个能力项 + 页码已经占满 375pt 宽度，
    /// 再加一格就挤成 36pt；而且返回时本来就有「未保存」确认，保存不会丢。
    /// 为了让「有没保存的批注」这件事仍然一眼看见，未保存时图标换成实心 `ellipsis.circle.fill`。
    @ViewBuilder
    private func bottomLeading(
        controller: PDFAnnotationController,
        palette: Tokens.Palette
    ) -> some View {
        Menu {
            if controller.hasUnsavedChanges {
                Button {
                    save(controller)
                } label: {
                    Label("保存批注", systemImage: "square.and.arrow.down")
                }
            }
            Button {
                showAnnotationList = true
            } label: {
                Label("批注列表", systemImage: "list.bullet.rectangle")
            }
            Button {
                isInking = false
                clearSelection()
                showSignaturePad = true
            } label: {
                Label("手写签名", systemImage: "signature")
            }
        } label: {
            Image(systemName: controller.hasUnsavedChanges ? "ellipsis.circle.fill" : "ellipsis.circle")
                .font(Tokens.textStyle(.body, weight: .semibold))
                .foregroundStyle(palette.label)
                .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("更多")
    }

    private var currentBookmarked: Bool {
        bookmarks.isBookmarked(page: currentPageIndex, for: bookmarkKey)
    }

    /// 朗读（T8）：按当前页取字读。PDF 不做自动翻页——翻页要靠 PDFView 的跳页通道，
    /// 读一页就停，比读到一半突然跳页更可控。
    private func startSpeech(document: PDFDocument) {
        guard speech.isSpeaking == false else { return }
        guard let text = PDFTextExtractor.pageText(in: document, at: currentPageIndex),
              text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            notice = "这一页没有可朗读的文字（可能是扫描件）"
            return
        }
        showToolbar = true
        speech.start(text: text, from: 0)
        speech.updateNowPlaying(
            title: fileURL.lastPathComponent,
            detail: "第 \(currentPageIndex + 1) 页 / 共 \(pageCount) 页"
        )
        notice = "正在朗读第 \(currentPageIndex + 1) 页"
    }

    private func stopSpeech() {
        speech.onFinishAll = nil
        speech.stop()
    }

    /// 页码胶囊（B20）：`3 / 12`，点一下可以跳页。
    ///
    /// 位置放在底部工具条右端而不是顶部中间：翻页是阅读里最高频的动作，
    /// 顶部中间要抬手腕去够，工具条这一排本来就在拇指区。
    /// 页数还没出来（0 页）时不显示，避免闪一个「1 / 0」。
    @ViewBuilder
    private func pageIndicator(palette: Tokens.Palette) -> some View {
        // U4：页码 / 剩余百分比 / 隐藏，三格式同一套口径
        let text = ReaderProgressLabel.text(
            style: settings?.topProgress ?? .page,
            pageIndex: currentPageIndex,
            pageCount: pageCount
        )
        if let text, !text.isEmpty {
            Button {
                jumpDraft = ""
                showJumpPrompt = true
            } label: {
                Text(text)
                    .font(Tokens.textStyle(.caption, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.label)
                    .padding(.horizontal, Tokens.Spacing.s)
                    .frame(height: 28)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(palette.separator.opacity(0.7), lineWidth: 0.5)
                    )
                    // 视觉上是 28pt 小胶囊，可点区域仍给满 44pt
                    .frame(minWidth: Tokens.minHitTarget, minHeight: Tokens.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("第 \(currentPageIndex + 1) 页，共 \(pageCount) 页")
            .accessibilityHint("轻点输入页码跳转")
        }
    }

    /// 顶部固定栏：左「返回 + 目录」、中「文件名」、右「搜索 + 书签」。
    /// 返回必须在：fullScreenCover 里没有侧滑返回，别的入口都被藏起来时用户会被困住。
    private func topBar(
        controller: PDFAnnotationController,
        palette: Tokens.Palette
    ) -> some View {
        // 目录**永不置灰**：`PDFOutlinePanel` 在没有 `/Outlines` 时退化成页码列表
        //（「这份 PDF 没有目录，按页码跳转」），点了永远有东西看。
        // 2026-12-31 走查实测发现：按 `outlineRoot.numberOfChildren > 0` 置灰会把这份能力
        // 藏掉——示例 PDF 只有一页、没有大纲，界面上只剩一个点不动的灰图标。
        let items = ReaderToolbar.topItems(
            .pdf,
            engine: .pdf,
            state: ReaderToolbarState(isBookmarked: currentBookmarked)
        )
        return FRReaderTopBar(
            title: fileURL.lastPathComponent,
            items: items,
            labelColor: palette.label,
            surfaceColor: palette.surface,
            onBack: { requestExit(controller: controller) },
            onTap: handleTopBarTap
        )
    }

    private func handleTopBarTap(_ kind: ReaderToolbarItem.Kind) {
        switch kind {
        case .outline: showOutline = true
        case .search: showSearch = true
        case .bookmarks: showBookmarks = true
        case .textSettings, .highlight, .listen, .annotations, .bookmarkToggle: break
        }
    }

    // MARK: - 浮动工具条定位

    private func anchorX(width: CGFloat) -> CGFloat {
        let half = AnnotationToolbar.width / 2
        let minX = half + 8
        let maxX = max(minX, width - half - 8)
        return min(max(selectionRect.midX, minX), maxX)
    }

    private func anchorY(height: CGFloat) -> CGFloat {
        let half = AnnotationToolbar.height / 2
        let above = selectionRect.minY - half - 12
        if above > 8 { return above }
        return min(selectionRect.maxY + half + 12, height - half - 8)
    }

    // MARK: - 目录 / 搜索 / 书签

    /// 书签键：库内相对路径；万一算不出来（文件在库外）退回文件名，
    /// 至少同一份文件在同一台设备上还能命中。
    private var bookmarkKey: String {
        let relative = settingsStore.relativePath(of: fileURL)
        return relative.isEmpty ? fileURL.lastPathComponent : relative
    }

    private func toggleBookmarkCurrentPage() {
        let now = bookmarks.toggle(page: currentPageIndex, for: bookmarkKey)
        showToolbar = true
        notice = now
            ? "已加书签：第 \(currentPageIndex + 1) 页"
            : "已移除书签：第 \(currentPageIndex + 1) 页"
    }

    /// 跳页统一走 `PDFJump`：与批注列表跳同一个通道，避免两套「跳哪去了」的实现。
    private func jumpTo(page index: Int) {
        guard let document, let page = document.page(at: index) else { return }
        jump = PDFJump(pageIndex: index, bounds: page.bounds(for: .mediaBox))
    }

    /// 跳页输入落地：越界 / 非数字只提示，不夹取。
    /// 静默跳到最后一页会让人以为文件少了几页（`PageNavigator` 的约定）。
    private func commitJump() {
        let raw = jumpDraft
        jumpDraft = ""
        guard pageCount > 0,
              let index = PageNavigator.index(fromUserInput: raw, pageCount: pageCount)
        else {
            notice = "请输入 1 到 \(max(pageCount, 1)) 之间的页码"
            showToolbar = true
            return
        }
        jumpTo(page: index)
        showToolbar = true
    }

    /// 返回：有未保存批注才拦一下，否则直接退。
    private func requestExit(controller: PDFAnnotationController) {
        if controller.hasUnsavedChanges { showExitChoice = true } else { dismiss() }
    }

    // MARK: - 批注动作

    private func addMarkup(
        _ selection: PDFSelection,
        type: PDFAnnotationSubtype,
        color: UIColor,
        controller: PDFAnnotationController
    ) {
        let created = controller.addLineMarkup(selection: selection, type: type, color: color)
        if !created.isEmpty {
            tally.added += 1
            session?.recordEdit(fileURL: fileURL, added: 1)
        }
        clearSelection()
    }

    private func commitComment(_ controller: PDFAnnotationController) {
        guard let selection = commentTarget, let page = selection.pages.first else {
            commentTarget = nil
            return
        }
        let text = commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            let bounds = selection.bounds(for: page)
            _ = controller.addTextNote(
                at: CGPoint(x: max(bounds.maxX - 24, bounds.minX), y: bounds.maxY),
                on: page,
                text: text,
                color: .systemOrange
            )
            tally.added += 1
            session?.recordEdit(fileURL: fileURL, added: 1)
        }
        commentTarget = nil
        clearSelection()
    }

    /// 手绘开关：开启时收起选区、把工具条钉在屏幕上，否则用户没有出口能关掉它。
    private func toggleInking() {
        isInking.toggle()
        showToolbar = true
        if isInking {
            clearSelection()
            notice = "画线模式：直接在页面上书写，写完点工具条的「画线」结束"
        } else {
            notice = nil
        }
    }

    private func addInk(_ strokes: [InkStroke], pageIndex: Int, controller: PDFAnnotationController) {
        guard !strokes.isEmpty, let document, let page = document.page(at: pageIndex) else { return }
        guard controller.addInk(strokes: strokes, on: page, color: .systemRed) != nil else { return }
        tally.added += 1
        session?.recordEdit(fileURL: fileURL, added: 1)
    }

    /// 签名插在当前页右下角内侧：不提供拖拽摆放（V1 范围），位置固定但保证不压到页边。
    private func addSignature(_ image: UIImage, controller: PDFAnnotationController) {
        guard let document, let page = document.page(at: currentPageIndex) else { return }
        let pageBounds = page.bounds(for: .mediaBox)
        let width = min(180, pageBounds.width * 0.45)
        let ratio = image.size.width > 0 ? image.size.height / image.size.width : 0.35
        let height = min(max(width * ratio, 32), 96)
        let rect = CGRect(
            x: pageBounds.maxX - width - 24,
            y: pageBounds.minY + 24,
            width: width,
            height: height
        )
        controller.addSignature(image: image, at: rect, on: page)
        tally.added += 1
        session?.recordEdit(fileURL: fileURL, added: 1)
        showToolbar = true
        notice = "签名已插入第 \(currentPageIndex + 1) 页"
    }

    /// 清选区：递增 token 让 PDFView 执行 clearSelection()，同时收起浮动工具条。
    private func clearSelection() {
        clearSelectionToken += 1
        selection = nil
        selectionRect = .zero
    }

    // MARK: - 载入 / 保存 / 进度

    private func prepare() {
        let store = ReaderSessionStore(context: modelContext)
        session = store
        load(store)
    }

    private func load(_ store: ReaderSessionStore) {
        guard let document = PDFDocument(url: fileURL) else {
            // 只有解析真的失败才进入「无法打开」，正常文件不会经过这里
            didFailToLoad = true
            return
        }
        // 加密文档：PDFDocument 能建出来但内容是锁的，直接渲染是白页，先要密码
        if document.isLocked {
            lockedDocument = document
            showPasswordPrompt = true
            return
        }
        activate(document, store: store)
    }

    /// 解锁成功返回 true，面板据此收起；失败留在面板内提示，不丢用户已输入的密码。
    private func unlock(_ password: String) -> Bool {
        guard let locked = lockedDocument, let store = session else { return false }
        guard locked.unlock(withPassword: password) else { return false }
        lockedDocument = nil
        showPasswordPrompt = false
        activate(locked, store: store)
        return true
    }

    private func activate(_ document: PDFDocument, store: ReaderSessionStore) {
        self.document = document
        self.controller = PDFAnnotationController(document: document)
        let loaded = settingsStore.settings(for: fileURL)
        self.settings = loaded

        pageCount = document.pageCount
        // 续读（文档 §5）：先取上次页码并夹到有效范围，再交给首帧定位；
        // 没有记录时保持 0，等价于从头读。
        let saved = store.progress(for: fileURL)?.pageIndex ?? 0
        initialPageIndex = min(max(saved, 0), max(document.pageCount - 1, 0))
        currentPageIndex = initialPageIndex
        // 只刷新页数、不动页码：打开等于把上次进度清零会让「最近阅读」丢掉位置
        store.markOpened(fileURL: fileURL, pageCount: document.pageCount)
        // 打开时消费一次：上次崩溃留下的标记只提示、不提供恢复（文档 §6.3）
        let crashNotice = store.consumeCrashNotice(for: fileURL)
        // 加密文档写回会丢掉打开密码（B25），保存入口只能拒绝。开卷就说清楚，别让用户白画一通
        if document.isEncrypted {
            let encryptedNotice = "这份 PDF 有密码保护，批注可以看但不能写回文件"
            notice = crashNotice.map { "\($0) · \(encryptedNotice)" } ?? encryptedNotice
        } else {
            notice = crashNotice
        }
    }

    private func recordProgress(pageIndex: Int, pageCount total: Int) {
        pageCount = total
        currentPageIndex = pageIndex
        session?.updateProgress(fileURL: fileURL, pageIndex: pageIndex, pageCount: total)
    }

    private func binding(fallback: ReaderSettings) -> Binding<ReaderSettings> {
        Binding(
            get: { settings ?? fallback },
            set: { newValue in
                settings = newValue
                settingsStore.setOverride(for: fileURL, settings: newValue)
            }
        )
    }

    private func save(_ controller: PDFAnnotationController) {
        do {
            _ = try controller.save(to: fileURL)
            showExitChoice = false
            saveError = nil
            tally.reset()
            session?.markSaved(fileURL: fileURL)
            notice = "批注已保存"
        } catch let error as PDFAnnotationError {
            // 写回失败时 hasUnsavedChanges 仍为 true，用户可重试或放弃
            showExitChoice = false
            saveError = error.message
        } catch {
            showExitChoice = false
            saveError = error.localizedDescription
        }
    }

    private func saveThenExit(_ controller: PDFAnnotationController) {
        save(controller)
        if !controller.hasUnsavedChanges { dismiss() }
    }

    /// 放弃：清掉旁挂标记，视图销毁后 PDFDocument 也跟着释放，再打开就是磁盘上的原文件。
    private func discardAndExit() {
        tally.reset()
        session?.markDiscarded(fileURL: fileURL)
        dismiss()
    }
}

/// 本轮改动计数（新增 / 修改 / 删除）。
struct EditTally: Equatable {
    var added = 0
    var updated = 0
    var deleted = 0

    var total: Int { added + updated + deleted }

    var summary: String {
        var parts: [String] = []
        if added > 0 { parts.append("新增 \(added)") }
        if updated > 0 { parts.append("修改 \(updated)") }
        if deleted > 0 { parts.append("删除 \(deleted)") }
        return parts.isEmpty ? "无改动" : parts.joined(separator: " · ")
    }

    mutating func reset() {
        added = 0
        updated = 0
        deleted = 0
    }
}

#endif
