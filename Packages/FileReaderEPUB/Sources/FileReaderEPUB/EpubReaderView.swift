import SwiftUI
import ReadiumShared
import ReadiumNavigator
import FileReaderCore
import FileReaderPure
import FileReaderUI

/// EPUB 阅读页（文档 §9 + 需求：与 PDF 一致的沉浸阅读）。
///
/// Readium 正文 + **底部**工具条（返回 / 字号 / 目录）+ 顶部进度条。
/// 工具条默认展开，点正文收起、再点展开；收起时连状态栏一起收，正文铺满整屏。
///
/// 为什么点击区放在中间一条竖带：Readium 的翻页点击在左右两侧，覆盖全屏会抢掉翻页；
/// 中间这条既能让「点页面」有反应，又不影响两侧翻页。
public struct EpubReaderView: View {

    public let fileURL: URL

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @StateObject private var model = EpubReaderModel()
    @State private var settingsStore = SettingsStore()
    @State private var session: ReaderSessionStore?
    @State private var settings: ReaderSettings?
    @State private var brightness = BrightnessController()

    @State private var showSettings = false
    @State private var showTOC = false
    @State private var showSearch = false
    @State private var showBookmarks = false
    /// 工具条默认展开：一进来就有「返回」，避免点不中页面时被困在阅读器里
    @State private var showToolbar = true
    @State private var notice: String?
    /// 搜索面板的结果与错误（面板自己持有查询词，模型只负责取结果）
    @State private var searchHits: [EpubReaderModel.SearchHit] = []
    @State private var searchFailure: String?
    @State private var isSearching = false
    @State private var searchQuery = ""
    @State private var searchTask: Task<Void, Never>?
    /// T6：目录先出时用户点下的那一章，正文就绪前在这里挂着提示
    @State private var pendingChapterTitle: String?

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()

            switch model.phase {
            case .loading:
                ProgressView("正在打开「\(fileURL.lastPathComponent)」…")
                    .font(.body)

            case let .failed(message):
                failed(message)

            case .outline:
                outlineScreen

            case .ready:
                if let navigator = model.navigator {
                    EpubNavigatorView(
                        navigator: navigator,
                        onLocationChange: { location, chapterTitle in
                            model.note(location: location, chapterTitle: chapterTitle)
                        },
                        onError: { message in
                            notice = message
                        }
                    )
                }
            }
        }
        .overlay { tapZone }
        // 2026-12-30 布局：顶部长期固定（返回 / 目录 · 文件名 · 搜索 / 书签），
        // 底部只放「其他功能」（字号、加书签）。这里不动 `.ignoresSafeArea()` 的来源：
        // 顶栏用 safeAreaInset 固定占高，正文自己贴合它的下沿；底栏仍是按需插入，
        // 两者互不影响——这样切换底栏时正文不会因为顶部再量一次而跳位。
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.phase == .ready {
                topBar
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.phase == .ready, showToolbar {
                bottomBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // 顶栏常驻后状态栏必须常收：留着状态栏，标题栏会在「有状态栏 / 无状态栏」两档安全区之间跳
        .statusBarHidden(true)
        .overlay(alignment: .bottom) {
            if let notice {
                Text(notice)
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 16)
                    .transition(.opacity)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(3))
                        self.notice = nil
                    }
            }
        }
        .task { await prepare() }
        .onChange(of: model.phase) { _, newValue in
            if newValue == .ready { pendingChapterTitle = nil }
        }
        .onDisappear {
            model.flush()
            brightness.restore()
        }
        // 与 PDF 阅读器一致：字号/目录这类会停留一会儿的面板整页打开，不从底部升伸缩卡
        .fullScreenCover(isPresented: $showSettings) {
            if let settings {
                NavigationStack {
                    ScrollView {
                        ReaderSettingsPanel(
                            settings: binding(fallback: settings),
                            showsFontFamily: true,
                            formatNote: "EPUB 为流式排版：字号、字体、页边距与主题都会即时重排。"
                        )
                        .padding(20)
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
        }
        .fullScreenCover(isPresented: $showTOC) {
            tocSheet
        }
        .fullScreenCover(isPresented: $showSearch) {
            searchSheet
        }
        .fullScreenCover(isPresented: $showBookmarks) {
            bookmarksSheet
        }
    }

    // MARK: - 点击切换工具条

    /// 中间 44% 宽的竖带：点一下切换工具条。两侧留给 Readium 翻页。
    @ViewBuilder
    private var tapZone: some View {
        if model.phase == .ready {
            GeometryReader { proxy in
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: proxy.size.width * 0.44)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showToolbar.toggle()
                        }
                    }
                    .accessibilityLabel("显示或隐藏工具条")
                    .accessibilityAddTraits(.isButton)
            }
        }
    }

    // MARK: - 顶部固定栏

    /// 左「返回 + 目录」、中「书名」、右「搜索 + 书签」——和 TXT / PDF 同一套组件。
    private var topBar: some View {
        let items = ReaderToolbar.topItems(
            .epub,
            engine: .epub,
            state: ReaderToolbarState(
                isBookmarked: model.isCurrentBookmarked,
                isOutlineEnabled: !model.toc.isEmpty,
                isBookmarksEnabled: !model.bookmarks.isEmpty
            )
        )
        return FRReaderTopBar(
            title: model.title.isEmpty ? fileURL.lastPathComponent : model.title,
            items: items,
            labelColor: Tokens.UI.label,
            surfaceColor: Tokens.UI.background,
            onBack: { dismiss() },
            onTap: handleTopBarTap
        )
    }

    private func handleTopBarTap(_ kind: ReaderToolbarItem.Kind) {
        switch kind {
        case .outline: showTOC = true
        case .search: showSearch = true
        case .bookmarks: showBookmarks = true
        case .textSettings, .highlight, .listen, .annotations, .bookmarkToggle: break
        }
    }

    // MARK: - 底部工具条

    // MARK: - 目录先出（T6）

    /// 正文还在初始化时的目录页：章节来自 OPF，不需要排版就能显示。
    /// 点一章先排队，正文就绪后补跳；不想等也可以直接返回。
    private var outlineScreen: some View {
        VStack(spacing: 0) {
            HStack(spacing: Tokens.Spacing.s) {
                ProgressView()
                    .controlSize(.small)
                Text("正文加载中，目录可以先看")
                    .font(Tokens.textStyle(.caption))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Tokens.Spacing.xl)
            .padding(.vertical, Tokens.Spacing.s)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("epub.outlineLoading")

            List(model.toc) { entry in
                Button {
                    model.go(to: entry)
                    pendingChapterTitle = entry.title
                } label: {
                    Text(entry.title)
                        .font(Tokens.textStyle(.body))
                        .foregroundStyle(Tokens.UI.label)
                        .padding(.leading, CGFloat(entry.depth) * Tokens.Spacing.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(minHeight: Tokens.minHitTarget)
                // 走查按「第 1 行」定位，不赌标题文案：目录读的是 EPUB 里的 nav 标题，
                // 各家出版社的写法（空格、全角、编号格式）都不一样。
                .accessibilityIdentifier("epub.outline.row")
            }
            .listStyle(.plain)

            if let pendingChapterTitle {
                Text("正文就绪后跳到「\(pendingChapterTitle)」")
                    .font(Tokens.textStyle(.caption))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
                    .padding(.horizontal, Tokens.Spacing.l)
                    .padding(.vertical, Tokens.Spacing.s)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial)
                    .overlay(alignment: .top) { Divider() }
                    .transition(.opacity)
            }
        }
        .background(Tokens.UI.background)
        .overlay(alignment: .topLeading) {
            chromeButton("返回", systemImage: "chevron.left") { dismiss() }
                .padding(Tokens.Spacing.s)
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            // 进度：流式排版的页码没有意义，用百分比 + 细进度条。
            // U4：显示方式跟文本类同一套设置（页码 / 剩余百分比 / 隐藏）。
            if let progressText = ReaderProgressLabel.text(
                style: settings?.topProgress ?? .page,
                progression: model.progression
            ) {
                VStack(spacing: Tokens.Spacing.xxs) {
                    ProgressView(value: min(max(model.progression, 0), 1))
                        .tint(Tokens.UI.tint)
                    Text(progressText)
                        .font(Tokens.textStyle(.caption2))
                        .foregroundStyle(Tokens.UI.secondaryLabel)
                        .monospacedDigit()
                }
                .padding(.horizontal, Tokens.Spacing.l)
                .padding(.top, Tokens.Spacing.s)
            }

            // 底部「其他功能」（2026-12-30）：字号、一按加书签。
            // 目录 / 搜索 / 书签列表已上移到顶部固定栏，这里不再重复。
            FRReaderToolbar(
                items: ReaderToolbar.bottomItems(
                    .epub,
                    engine: .epub,
                    state: ReaderToolbarState(
                        isBookmarked: model.isCurrentBookmarked,
                        isOutlineEnabled: !model.toc.isEmpty,
                        isBookmarksEnabled: !model.bookmarks.isEmpty
                    )
                ),
                labelColor: Tokens.UI.label,
                surfaceColor: Tokens.UI.background,
                drawsChrome: false
            ) { kind in
                switch kind {
                case .textSettings: showSettings = true
                case .bookmarkToggle:
                    let on = model.toggleBookmark()
                    flash(on ? "已加书签" : "已取消书签")
                // 目录 / 搜索 / 书签走顶部固定栏（`handleTopBarTap`）；
                // EPUB 暂不接朗读（正文要按 Locator 取），T6 一起做
                case .outline, .search, .bookmarks, .highlight, .annotations, .listen: break
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    private func chromeButton(
        _ label: String,
        systemImage: String,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(Tokens.textStyle(.body))
                .foregroundStyle(isEnabled ? Tokens.UI.label : Tokens.UI.secondaryLabel)
                .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }

    /// 一次性提示（3 秒自动消失），复用底部那条胶囊，不额外弹窗打断阅读。
    private func flash(_ message: String) {
        notice = message
    }

    private var tocSheet: some View {
        NavigationStack {
            Group {
                if model.toc.isEmpty {
                    ContentUnavailableView(
                        "没有目录",
                        systemImage: "list.bullet.rectangle",
                        description: Text("这本书没有提供可跳转的章节结构。")
                    )
                } else {
                    List(model.toc) { entry in
                        Button {
                            model.go(to: entry)
                            showTOC = false
                        } label: {
                            Text(entry.title)
                                .font(.body)
                                .padding(.leading, CGFloat(entry.depth) * 16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showTOC = false }
                }
            }
        }
    }

    /// 搜索面板：整页打开（不从底部升卡），命中一条就跳过去并关面板。
    /// 去抖 300ms：流式排版的搜索要过一遍资源，逐字触发会把引擎打满。
    private var searchSheet: some View {
        NavigationStack {
            Group {
                if isSearching {
                    ProgressView("正在搜索…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let searchFailure {
                    ContentUnavailableView(
                        "搜索没有结果",
                        systemImage: "magnifyingglass",
                        description: Text(searchFailure)
                    )
                } else if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ContentUnavailableView(
                        "在本书中搜索",
                        systemImage: "text.magnifyingglass",
                        description: Text("输入关键词，全书正文都会查一遍。")
                    )
                } else if searchHits.isEmpty {
                    ContentUnavailableView.search(text: searchQuery)
                } else {
                    List(searchHits) { hit in
                        Button {
                            model.go(to: hit)
                            showSearch = false
                        } label: {
                            VStack(alignment: .leading, spacing: Tokens.Spacing.xxs) {
                                Text(hit.title)
                                    .font(Tokens.textStyle(.caption))
                                    .foregroundStyle(Tokens.UI.secondaryLabel)
                                    .lineLimit(1)
                                Text(hit.snippet)
                                    .font(Tokens.textStyle(.body))
                                    .foregroundStyle(Tokens.UI.label)
                                    .lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .padding(.vertical, Tokens.Spacing.xs)
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: Tokens.minHitTarget)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchQuery, prompt: "搜索全书")
            .textInputAutocapitalization(.never)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        showSearch = false
                        searchTask?.cancel()
                    }
                }
            }
            .onChange(of: searchQuery) { _, _ in scheduleSearch() }
            .onAppear { scheduleSearch(immediate: true) }
        }
    }

    private var bookmarksSheet: some View {
        NavigationStack {
            Group {
                if model.bookmarks.isEmpty {
                    ContentUnavailableView(
                        "没有书签",
                        systemImage: "bookmark",
                        description: Text("在阅读时点书签图标，就会把当前位置记下来。")
                    )
                } else {
                    List {
                        ForEach(model.bookmarks) { bookmark in
                            Button {
                                model.go(to: bookmark)
                                showBookmarks = false
                            } label: {
                                HStack(spacing: Tokens.Spacing.s) {
                                    Image(systemName: "bookmark.fill")
                                        .foregroundStyle(Tokens.UI.tint)
                                    VStack(alignment: .leading, spacing: Tokens.Spacing.xxs) {
                                        Text(bookmark.displayTitle)
                                            .font(Tokens.textStyle(.body))
                                            .foregroundStyle(Tokens.UI.label)
                                            .lineLimit(1)
                                        Text(bookmark.percentText)
                                            .font(Tokens.textStyle(.caption))
                                            .foregroundStyle(Tokens.UI.secondaryLabel)
                                            .monospacedDigit()
                                    }
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .frame(minHeight: Tokens.minHitTarget)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    model.removeBookmark(bookmark)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showBookmarks = false }
                }
            }
        }
    }

    private func failed(_ message: String) -> some View {
        ContentUnavailableView {
            Label("打不开这本 EPUB", systemImage: "book.closed")
        } description: {
            Text(message)
        } actions: {
            Button("返回") { dismiss() }
        }
    }

    // MARK: - 装配

    private func prepare() async {
        let store = ReaderSessionStore(context: modelContext)
        session = store

        let loaded = settingsStore.settings(for: fileURL)
        settings = loaded
        brightness.apply(loaded.brightness)
        // 批注的「上次没保存」提示与 EPUB 无关，这里只取一次，避免残留
        notice = store.consumeCrashNotice(for: fileURL)

        await model.open(fileURL: fileURL, session: store, settings: loaded)
    }

    /// 设置改动：写文件级 override、立刻作用到屏幕亮度、并让引擎重排。
    private func binding(fallback: ReaderSettings) -> Binding<ReaderSettings> {
        Binding(
            get: { settings ?? fallback },
            set: { newValue in
                settings = newValue
                settingsStore.setOverride(for: fileURL, settings: newValue)
                brightness.apply(newValue.brightness)
                model.apply(settings: newValue)
            }
        )
    }

    // MARK: - 搜索去抖

    /// 300ms 去抖 + 可取消：连续输入只跑最后一次，关面板时取消在飞的那次。
    private func scheduleSearch(immediate: Bool = false) {
        searchTask?.cancel()
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            searchHits = []
            searchFailure = nil
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task { @MainActor in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            let result = await model.search(query)
            guard !Task.isCancelled else { return }
            searchHits = result.hits
            searchFailure = result.failure
            isSearching = false
        }
    }
}
