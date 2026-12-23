#if !os(macOS)
import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import FileReaderCore

/// 文件库根页。真正的列表在 `DirectoryView`，子文件夹复用同一个视图逐级下钻。
public struct LibraryView: View {

    public init() {}

    public var body: some View {
        NavigationStack {
            DirectoryView(directoryURL: nil)
        }
    }
}

/// 单层目录：根目录与任意子文件夹共用（文档 §3 / §5）。
///
/// 版式：文件夹走 2 列网格（§5），文件仍为列表——
/// 文件夹要看「有哪些」，文件要看「名字 + 时间 + 大小」，两种信息密度不该用同一种排布。
struct DirectoryView: View {

    @Environment(\.modelContext) private var modelContext
    /// 收件箱（文档 §5）：其他 App 送来的文件由根页承接，这里只负责收到后刷新与提示
    @Environment(InboxStore.self) private var inbox: InboxStore?

    @State private var store: LibraryStore
    /// 文件级阅读设置：改名/移动后要跟着文件走（BUG 清单 B08）。
    /// 单一实例由 `RootTabView` 经 environment 下发，禁止在这儿自己 `SettingsStore()`（B28）
    @Environment(SettingsStore.self) private var settingsStore
    /// 撤销栈（文档 §4.2）：删除、移动、改名、新建文件夹各可撤 10 条。
    /// 单一实例由 `RootTabView` 下发，全库共用一个栈（B36）——否则切目录就找不到撤销
    @Environment(LibraryUndoStore.self) private var undo

    @State private var isImporting = false
    /// 居中「新增」弹窗（需求：新增文件夹 / 新增文件 / 导入三选一）
    @State private var showAddDialog = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var openFile: LibraryStore.Item?
    @State private var alertMessage: String?
    /// 非阻塞提示：删除、复制、改名这些「做完就算」的反馈不弹窗
    @State private var notice: String?

    /// 导入时遇到同名文件：先问「替换 / 保留两者」，再带着选择开始复制
    @State private var pendingImport: [URL] = []
    @State private var conflictNames: [String] = []
    @State private var showConflictChoice = false

    @State private var renameTarget: LibraryStore.Item?
    @State private var moveTarget: LibraryStore.Item?
    @State private var infoTarget: LibraryStore.Item?
    @State private var sharePayload: SharePayload?
    /// 文件夹网格点开哪一层：用值驱动跳转，网格里就不必塞 NavigationLink（List 会给它补箭头）
    @State private var folderToOpen: URL?

    /// 全局搜索（文档 §5）：查询串、结果、以及丢弃过期结果的令牌
    @State private var searchQuery = ""
    @State private var searchHits: [SearchHit] = []
    @State private var searchToken = 0

    /// 多选（文档 §5）：点选 + 滑过连续选择
    @State private var selection = LibrarySelection()
    @State private var isSelecting = false
    @State private var rowFrames: [Int: CGRect] = [:]
    @State private var dragAnchor: Int?
    @State private var dragSelects = true
    @State private var batchMoveURLs: [URL]?
    @State private var showBatchRename = false

    /// ZIP 解压（文档 §5）：进度盒存在即表示正在解压，取消按钮直接打它
    @State private var unzipProgress: ArchiveProgressBox?
    @State private var unzippingItem: LibraryStore.Item?

    static let selectionSpace = "library.selection"

    /// 当前在收件箱里浏览时，新收到的文件要立刻出现在列表上。
    private var isShowingInbox: Bool {
        !store.isRootDirectory && store.directoryURL.lastPathComponent == InboxIntake.inboxName
    }

    init(directoryURL: URL?) {
        _store = State(initialValue: LibraryStore(directoryURL: directoryURL))
    }

    var body: some View {
        librarySheets
            .safeAreaInset(edge: .bottom) {
                if isSelecting {
                    batchBar
                }
            }
            .navigationTitle(store.title)
            .navigationBarTitleDisplayMode(store.isRootDirectory ? .large : .inline)
            .searchable(
                text: $searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索文件名和内容"
            )
            .onChange(of: searchQuery) { _, query in
                runSearch(query)
            }
            .overlay { overlayContent }
            .toolbar { mainToolbar }
            .task { store.reload() }
            .navigationDestination(item: $folderToOpen) { url in
                DirectoryView(directoryURL: url)
            }
            .fullScreenCover(item: $openFile) { file in
                ReaderView(fileURL: file.url)
            }
            // 阅读器关掉后重读一次目录：批注保存会改文件的体积与修改时间，
            // 不刷新列表就还是旧数据，用户会以为没存上（B32）。口径同 RecentView。
            .onChange(of: openFile == nil) { _, isClosed in
                if isClosed { store.reload() }
            }
    }

    // MARK: - body 分层
    //
    // 这个 body 原来把搜索、导入、6 个 sheet、3 个 alert、工具栏分支全挂在同一条表达式上，
    // Xcode 直接报 "unable to type-check this expression in reasonable time"。
    // 拆成「内容 → 导入与弹窗 → 文件/批量 sheet → 外壳」四层，每层各自推断类型。

    /// 第一层：内容本身（加载 / 列表 / 多选 / 搜索结果）
    @ViewBuilder
    private var coreContent: some View {
        if store.hasLoadedOnce {
            if isSelecting {
                selectionList
            } else if isSearching {
                searchResults
            } else {
                content
            }
        } else {
            FRLoadingView()
        }
    }

    /// 导入与解压进度：页面中部那块遮罩
    @ViewBuilder
    private var overlayContent: some View {
        if showAddDialog {
            addDialog
                .transition(.opacity)
        } else if store.isImporting {
            ProgressView("正在导入…")
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(
                    .regularMaterial,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
        } else if let progress = unzipProgress {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("正在解压「\(unzippingItem?.name ?? "")」")
                    .font(Tokens.textStyle(.footnote))
                Button("取消", role: .cancel) { progress.cancel() }
                    .font(Tokens.textStyle(.footnote))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .background(
                .regularMaterial,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
    }

    // MARK: - 新建弹窗（居中的三选一）

    private var addDialog: some View {
        FRCenterDialog(title: "新增", onDismiss: { showAddDialog = false }) {
            FRCenterDialogRow(
                icon: "folder.badge.plus",
                title: "新增文件夹",
                subtitle: "建好后点文件夹进入，往里放文件"
            ) {
                showAddDialog = false
                newFolderName = ""
                showNewFolder = true
            }
            Divider().padding(.leading, Tokens.Spacing.l + Tokens.iconColumn + Tokens.Spacing.m)
            FRCenterDialogRow(
                icon: "doc.badge.plus",
                title: "新增文件",
                subtitle: "建一个空文本文件，建好可以改名、编辑内容"
            ) {
                showAddDialog = false
                newFileName = ""
                showNewFile = true
            }
            Divider().padding(.leading, Tokens.Spacing.l + Tokens.iconColumn + Tokens.Spacing.m)
            FRCenterDialogRow(
                icon: "square.and.arrow.down",
                title: "导入",
                subtitle: "从「文件」、iCloud 或其他 App 导入 PDF、Office、电子书"
            ) {
                showAddDialog = false
                isImporting = true
            }
        }
    }

    // MARK: - 工具栏

    /// 工具栏单独成 `ToolbarContent`：多选分支 + 撤销 + 选择 + 排序 + 加号，
    /// 混进 body 会一起拖慢类型推断。
    @ToolbarContentBuilder
    private var mainToolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") { endSelection() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(allSelected ? "取消全选" : "全选") { toggleSelectAll() }
            }
        } else {
            // 有可撤销操作时才出现：平时不占导航栏位置
            if let title = undo.nextTitle {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        performUndo()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(Tokens.textStyle(.body))
                            .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("撤销\(title)")
                }
            }
            if !store.items.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("选择") { beginSelection() }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                sortMenu
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showAddDialog = true
                } label: {
                    Image(systemName: "plus")
                        .font(Tokens.textStyle(.body, weight: .semibold))
                        .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("新增")
            }
        }
    }

    /// 排序：同一键再点一次翻转方向；选项写进 UserDefaults，下次打开沿用。
    private var sortMenu: some View {
        Menu {
            ForEach(LibrarySortKey.allCases, id: \.self) { key in
                Button {
                    store.setSort(store.sort.toggled(key))
                } label: {
                    if key == store.sort.key {
                        Label(
                            "\(key.title)（\(store.sort.ascending ? "升序" : "降序")）",
                            systemImage: store.sort.ascending ? "chevron.up" : "chevron.down"
                        )
                    } else {
                        Label(key.title, systemImage: "circle")
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(Tokens.textStyle(.body))
                .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("排序：\(store.sort.title)")
    }

    // MARK: - 导入与弹窗

    /// 导入白名单。Word 文档没有现成的 `UTType` 常量，按扩展名取；取不到就不放进白名单。
    /// 末尾的 `.item` 保留原行为，让系统仍可选出其它格式。
    private var importContentTypes: [UTType] {
        var types: [UTType] = [.pdf, .plainText, .zip, .spreadsheet]
        for ext in ["doc", "docx"] {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        types.append(.item)
        return types
    }

    /// 第二层：内容 + 导入 + 同名冲突 + 各类提示
    private var libraryAlerts: some View {
        coreContent
            .fileImporter(
                isPresented: $isImporting,
                allowedContentTypes: importContentTypes,
                allowsMultipleSelection: true
            ) { result in
                handleImport(result)
            }
            .confirmationDialog(
                "有 \(conflictNames.count) 个同名文件",
                isPresented: $showConflictChoice,
                titleVisibility: .visible
            ) {
                Button("替换现有文件", role: .destructive) { startImport(conflict: .replace) }
                Button("保留两者") { startImport(conflict: .keepBoth) }
                Button("取消", role: .cancel) { clearPendingImport() }
            } message: {
                Text(conflictMessage)
            }
            .onChange(of: store.errorMessage) { _, message in
                if let message { alertMessage = message }
            }
            // 收件箱收到新文件：当前页是根目录或收件箱本身时立刻反映出来，
            // 在别的文件夹里看列表就不必刷新（文件落在收件箱，跟这层无关）
            .onChange(of: inbox?.changeToken) { _, _ in
                guard let inbox else { return }
                if let message = inbox.notice {
                    notice = message
                    inbox.clearNotice()
                }
                if store.isRootDirectory || isShowingInbox {
                    store.reload()
                }
            }
            // 启动阶段准备收件箱失败、或接收被拒：这类是要处理的失败，用 alert
            .onChange(of: inbox?.errorMessage) { _, message in
                guard let message, let inbox else { return }
                alertMessage = message
                inbox.clearError()
            }
            .alert("新建文件夹", isPresented: $showNewFolder) {
                TextField("名称", text: $newFolderName)
                Button("取消", role: .cancel) { newFolderName = "" }
                Button("创建") { createFolder() }
            } message: {
                Text("同层不能重名，最多 80 个字符")
            }
            .alert("新建文件", isPresented: $showNewFile) {
                TextField("文件名，例如 读书笔记.txt", text: $newFileName)
                Button("取消", role: .cancel) { newFileName = "" }
                Button("创建") { createNewFile() }
            } message: {
                Text("不写扩展名时按 .txt 建；建好可以长按改名或用「编辑」写内容")
            }
            .alert("提示", isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("好", role: .cancel) { alertMessage = nil }
            } message: {
                Text(alertMessage ?? "")
            }
            .notice($notice)
    }

    /// 第三层：文件级 sheet 与批量操作 sheet
    private var librarySheets: some View {
        libraryAlerts
            .sheet(item: $renameTarget) { item in
                RenameSheet(originalName: item.name, isDirectory: item.isDirectory) { name in
                    performRename(item, to: name)
                }
            }
            .sheet(item: $moveTarget) { item in
                MoveTargetPicker(
                    libraryRoot: store.rootURL,
                    movingURL: item.url,
                    currentDirectory: store.directoryURL
                ) { destination in
                    performMove(item, into: destination)
                }
            }
            .sheet(item: $infoTarget) { item in
                ItemInfoSheet(url: item.url, libraryRoot: store.rootURL)
            }
            .sheet(item: $sharePayload) { payload in
                ShareSheet(urls: payload.urls)
            }
            .sheet(isPresented: Binding(
                get: { batchMoveURLs != nil },
                set: { if !$0 { batchMoveURLs = nil } }
            )) {
                MoveTargetPicker(
                    libraryRoot: store.rootURL,
                    movingURLs: batchMoveURLs ?? [],
                    currentDirectory: store.directoryURL
                ) { destination in
                    performBatchMove(into: destination)
                }
            }
            .sheet(isPresented: $showBatchRename) {
                BatchRenameSheet(
                    names: selectedItems.filter { !$0.isDirectory }.map(\.name),
                    existing: store.items.map(\.name)
                ) { prefix in
                    performBatchRename(prefix: prefix)
                }
            }
    }

    /// 导入结果处理：无同名直接复制，有同名交给确认弹窗。
    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            // 安全作用域访问由 LibraryStore 在后台复制期间整段持有；
            // 这里不能再自己 stop，否则复制还没结束权限就没了（BUG清单 B05）
            let conflicts = store.conflictingNames(for: urls)
            if conflicts.isEmpty {
                store.importFiles(from: urls)
            } else {
                pendingImport = urls
                conflictNames = conflicts
                showConflictChoice = true
            }
        case .failure(let error):
            alertMessage = "选择文件失败：\(error.localizedDescription)"
        }
    }

    /// 新建文件夹：名称非法（重名、超长）时把后端文案塞进提示弹窗。
    private func createFolder() {
        do {
            let created = try store.createFolder(named: newFolderName)
            recordCreateUndo(created)
        } catch let error as FileNamingError {
            alertMessage = error.message
        } catch {
            alertMessage = error.localizedDescription
        }
        newFolderName = ""
    }

    // MARK: - 新建文件

    /// 建空文件：名称非法（重名、超长、含 `/`）时同样走提示弹窗，不静默失败。
    private func createNewFile() {
        do {
            let created = try store.createFile(named: newFileName)
            recordCreateUndo(created)
        } catch let error as FileNamingError {
            alertMessage = error.message
        } catch {
            alertMessage = error.localizedDescription
        }
        newFileName = ""
    }

    // MARK: - 导入冲突

    private var conflictMessage: String {
        let preview = conflictNames.prefix(3).joined(separator: "、")
        let suffix = conflictNames.count > 3 ? " 等" : ""
        return "替换会覆盖库里的同名文件；保留两者会把新文件改名为「名称 1」这类不重名的形式。\n\(preview)\(suffix)"
    }

    private func startImport(conflict: LibraryStore.ImportConflict) {
        let urls = pendingImport
        clearPendingImport()
        guard !urls.isEmpty else { return }
        store.importFiles(from: urls, conflict: conflict)
    }

    private func clearPendingImport() {
        pendingImport = []
        conflictNames = []
    }

    // MARK: - 列表

    private var content: some View {
        List {
            if !store.folders.isEmpty {
                Section("文件夹") {
                    FolderGrid(
                        folders: store.folders,
                        menu: { AnyView(folderMenu($0)) },
                        onOpen: { folderToOpen = $0.url }
                    )
                    .padding(.vertical, 4)
                }
                // 网格要自己画卡片：List 行的白底会把两列糊成一整块，看着不像网格。
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: Tokens.pageInset, bottom: 0, trailing: Tokens.pageInset))
            }

            Section("文件") {
                if store.files.isEmpty {
                    if let message = store.errorMessage {
                        // 文件夹被外部删掉时，别用「还没有文件」假装是空目录
                        FREmptyState(
                            title: "无法读取",
                            systemImage: "exclamationmark.triangle",
                            message: message,
                            actionTitle: "重试",
                            action: { store.reload() }
                        )
                    } else {
                        FREmptyState(
                            title: "还没有文件",
                            systemImage: "doc",
                            message: "点右上角「＋」导入 PDF、Office 文档或电子书"
                        )
                    }
                } else {
                    ForEach(store.files) { file in
                        Button {
                            openFile = file
                        } label: {
                            FileRow(item: file)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("打开阅读")
                        .contextMenu { fileMenu(file) }
                        // 需求：文件行「从右向左滑动出现删除」。`edge: .trailing` 就是左滑，
                        // 开整行滑到底直接删，手不用停在按钮上；误删还有撤销栈兜底。
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button("删除", role: .destructive) {
                                moveToRecycleBin(file)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { store.reload() }
    }

    // MARK: - 搜索（文档 §5）

    private var isSearching: Bool {
        !LibrarySearch.normalized(searchQuery).isEmpty
    }

    /// 输入停顿 250ms 再查：连续打字时不必每敲一个字就遍历一遍库，也避免 PDF 抽文本排队卡住输入。
    private func runSearch(_ query: String) {
        searchToken &+= 1
        let token = searchToken
        guard isSearching else {
            searchHits = []
            return
        }
        let store = self.store
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard token == searchToken else { return }
            let hits = await Task.detached(priority: .userInitiated) { store.search(query) }.value
            guard token == searchToken else { return }
            searchHits = hits
        }
    }

    private var searchResults: some View {
        List {
            if searchHits.isEmpty {
                FREmptyState(
                    title: "没有找到",
                    systemImage: "magnifyingglass",
                    message: "换个关键词试试。Office 文档、压缩包、电子书只按文件名搜"
                )
            } else {
                Section {
                    ForEach(searchHits) { hit in
                        if hit.isDirectory {
                            NavigationLink {
                                DirectoryView(directoryURL: hit.url)
                            } label: {
                                SearchHitRow(hit: hit)
                            }
                        } else {
                            Button {
                                openFile = LibraryStore.Item(
                                    id: hit.url,
                                    name: hit.name,
                                    isDirectory: false,
                                    modifiedAt: .distantPast,
                                    byteSize: 0
                                )
                            } label: {
                                SearchHitRow(hit: hit)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("打开阅读")
                        }
                    }
                } header: {
                    Text("\(searchHits.count) 个结果")
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - 多选与批量操作（文档 §5）

    /// 选择模式下列表把文件夹与文件摆成同一张平铺列表，行号即连续选择的下标
    private var selectableItems: [LibraryStore.Item] {
        store.folders + store.files
    }

    private var selectedItems: [LibraryStore.Item] {
        selectableItems.filter { selection.contains($0.url) }
    }

    private var allSelected: Bool {
        selection.containsAll(selectableItems.map(\.url))
    }

    private func beginSelection(with item: LibraryStore.Item? = nil) {
        isSelecting = true
        selection.clear()
        if let item { selection.set(item.url, selected: true) }
    }

    private func endSelection() {
        isSelecting = false
        selection.clear()
        rowFrames = [:]
        dragAnchor = nil
    }

    private func toggleSelectAll() {
        if allSelected {
            selection.clear()
        } else {
            selection.select(selectableItems.map(\.url))
        }
    }

    private var selectionList: some View {
        List {
            if !store.folders.isEmpty {
                Section("文件夹") {
                    ForEach(Array(store.folders.enumerated()), id: \.element.id) { offset, folder in
                        selectionRow(item: folder, index: offset) {
                            FolderRow(item: folder)
                        }
                    }
                }
            }

            Section("文件") {
                if store.files.isEmpty {
                    Text("没有文件")
                        .font(Tokens.textStyle(.footnote))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(store.files.enumerated()), id: \.element.id) { offset, file in
                        selectionRow(item: file, index: store.folders.count + offset) {
                            FileRow(item: file)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .coordinateSpace(name: Self.selectionSpace)
        .onPreferenceChange(RowFramePreferenceKey.self) { frames in
            rowFrames = frames
        }
    }

    /// 一行：勾选圈 + 原行内容；点一下切换，按住上下滑过即连续选择。
    private func selectionRow<Label: View>(
        item: LibraryStore.Item,
        index: Int,
        @ViewBuilder label: () -> Label
    ) -> some View {
        let isSelected = selection.contains(item.url)
        return HStack(spacing: 10) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(Tokens.textStyle(.body))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 24, alignment: .center)
            label()
        }
        .contentShape(Rectangle())
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: RowFramePreferenceKey.self,
                    value: [index: proxy.frame(in: .named(Self.selectionSpace))]
                )
            }
        )
        .onTapGesture { selection.toggle(item.url) }
        .simultaneousGesture(selectionDrag(item: item, index: index))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// 连续选择：起点那行决定这次是「选中」还是「取消」，滑过的行统一跟随。
    /// 阈值 6pt 才启动：点一下走 `onTapGesture`，两边不会各切一次导致「点了没反应」。
    private func selectionDrag(item: LibraryStore.Item, index: Int) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.selectionSpace))
            .onChanged { value in
                if dragAnchor == nil {
                    dragAnchor = index
                    dragSelects = !selection.contains(item.url)
                    selection.set(item.url, selected: dragSelects)
                }
                guard let anchor = dragAnchor, let target = rowIndex(at: value.location.y) else { return }
                let urls = selectableItems.map(\.url)
                for i in LibrarySelection.span(anchor, target) where urls.indices.contains(i) {
                    selection.set(urls[i], selected: dragSelects)
                }
            }
            .onEnded { _ in
                dragAnchor = nil
            }
    }

    private func rowIndex(at y: CGFloat) -> Int? {
        rowFrames
            .filter { $0.value.minY <= y && y <= $0.value.maxY }
            .min { $0.value.height < $1.value.height }?
            .key
    }

    private var batchBar: some View {
        HStack(spacing: 0) {
            batchButton("删除", systemImage: "trash", isEnabled: !selection.isEmpty) {
                batchDelete()
            }
            batchButton("移动", systemImage: "folder", isEnabled: !selection.isEmpty) {
                batchMoveURLs = selectedItems.map(\.url)
            }
            batchButton(
                "复制",
                systemImage: "plus.square.on.square",
                isEnabled: selectedItems.contains { !$0.isDirectory }
            ) {
                batchDuplicate()
            }
            batchButton("分享", systemImage: "square.and.arrow.up", isEnabled: !selection.isEmpty) {
                sharePayload = SharePayload(urls: selectedItems.map(\.url))
            }
            batchButton(
                "重命名",
                systemImage: "pencil",
                isEnabled: selectedItems.contains { !$0.isDirectory }
            ) {
                showBatchRename = true
            }
        }
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("已选 \(selection.count) 项")
    }

    private func batchButton(
        _ title: String,
        systemImage: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(Tokens.textStyle(.body))
                Text(title)
                    .font(Tokens.textStyle(.caption2))
            }
            .frame(maxWidth: .infinity, minHeight: Tokens.minHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(title)
    }

    /// 批量删除：逐项进回收站，整批合成一条撤销（一次点撤销全部回来）。
    private func batchDelete() {
        let items = selectedItems
        guard !items.isEmpty else { return }

        let trash = TrashStore(rootURL: store.rootURL)
        var entries: [TrashEntry] = []
        var firstError: String?
        for item in items {
            do {
                entries.append(
                    try trash.moveToTrash(
                        at: item.url,
                        isDirectory: item.isDirectory,
                        relativePath: store.relativePath(of: item)
                    )
                )
            } catch let error as TrashError {
                firstError = firstError ?? error.message
            } catch {
                firstError = firstError ?? error.localizedDescription
            }
        }

        if !entries.isEmpty {
            let rootURL = store.rootURL
            undo.record("删除 \(entries.count) 项") {
                let restoreStore = TrashStore(rootURL: rootURL)
                var restored = 0
                for entry in entries {
                    if (try? restoreStore.restore(entry)) != nil { restored += 1 }
                }
                return "已恢复 \(restored) 项"
            }
        }

        endSelection()
        store.reload()
        if let firstError {
            alertMessage = firstError
        } else {
            notice = "已移入回收站 \(entries.count) 项，30 天内可恢复"
        }
    }

    /// 批量移动：整批合成一条撤销；文件名冲突时按「名称 1」落位，不会覆盖。
    private func performBatchMove(into destination: URL) {
        let items = selectedItems
        batchMoveURLs = nil
        guard !items.isEmpty else { return }

        let rootURL = store.rootURL
        let fileOperator = FileOperator(rootURL: rootURL)
        var moves: [(new: URL, old: URL, oldPath: String, newPath: String, isDirectory: Bool)] = []
        var firstError: String?

        for item in items {
            do {
                let oldPath = store.relativePath(of: item)
                let moved = try fileOperator.move(item.url, into: destination)
                let newPath = PathRelation.relativePath(of: moved, in: rootURL)
                if oldPath != newPath {
                    PersistenceCascade.rekey(
                        from: oldPath,
                        to: newPath,
                        isDirectory: item.isDirectory,
                        context: modelContext
                    )
                    settingsStore.rekey(from: item.url, to: moved)
                }
                moves.append((moved, item.url, oldPath, newPath, item.isDirectory))
            } catch let error as FileOperationError {
                firstError = firstError ?? error.message
            } catch {
                firstError = firstError ?? error.localizedDescription
            }
        }

        if !moves.isEmpty {
            let settings = settingsStore
            let context = modelContext
            undo.record("移动 \(moves.count) 项") {
                var restored = 0
                for entry in moves {
                    let parent = entry.old.deletingLastPathComponent()
                    guard let back = try? FileOperator(rootURL: rootURL).move(entry.new, into: parent) else {
                        continue
                    }
                    let backPath = PathRelation.relativePath(of: back, in: rootURL)
                    if backPath != entry.newPath {
                        PersistenceCascade.rekey(
                            from: entry.newPath,
                            to: backPath,
                            isDirectory: entry.isDirectory,
                            context: context
                        )
                        settings.rekey(from: entry.new, to: back)
                    }
                    restored += 1
                }
                return "已移回 \(restored) 项"
            }
        }

        endSelection()
        store.reload()
        if let firstError {
            alertMessage = firstError
        } else {
            notice = "已移动 \(moves.count) 项"
        }
    }

    /// 批量复制只处理文件：文件夹不参与复制（文档 §4.5）。
    private func batchDuplicate() {
        let files = selectedItems.filter { !$0.isDirectory }
        guard !files.isEmpty else { return }

        let fileOperator = FileOperator(rootURL: store.rootURL)
        var copied = 0
        for file in files {
            if (try? fileOperator.duplicate(file.url)) != nil { copied += 1 }
        }
        endSelection()
        store.reload()
        notice = "已复制 \(copied) 项"
    }

    /// 批量重命名只处理文件；文件夹改名会牵动整棵子树的路径与设置键，不做隐式批量。
    private func performBatchRename(prefix: String) {
        let files = selectedItems.filter { !$0.isDirectory }
        guard !files.isEmpty else { return }

        let rootURL = store.rootURL
        let names = files.map(\.name)
        let plan: [String]
        do {
            plan = try BatchNaming.plan(for: names, prefix: prefix, existing: store.items.map(\.name))
        } catch let error as FileNamingError {
            alertMessage = error.message
            return
        } catch {
            alertMessage = error.localizedDescription
            return
        }

        let fileOperator = FileOperator(rootURL: rootURL)
        var renames: [(new: URL, old: URL, oldPath: String, newPath: String)] = []
        var firstError: String?
        for (file, newName) in zip(files, plan) {
            do {
                let oldPath = store.relativePath(of: file)
                let renamed = try fileOperator.rename(file.url, to: newName)
                let newPath = PathRelation.relativePath(of: renamed, in: rootURL)
                if oldPath != newPath {
                    PersistenceCascade.rekey(
                        from: oldPath,
                        to: newPath,
                        isDirectory: false,
                        context: modelContext
                    )
                    settingsStore.rekey(from: file.url, to: renamed)
                }
                renames.append((renamed, file.url, oldPath, newPath))
            } catch let error as FileOperationError {
                firstError = firstError ?? error.message
            } catch {
                firstError = firstError ?? error.localizedDescription
            }
        }

        if !renames.isEmpty {
            let settings = settingsStore
            let context = modelContext
            undo.record("重命名 \(renames.count) 项") {
                var restored = 0
                for entry in renames {
                    guard let back = try? FileOperator(rootURL: rootURL).rename(
                        entry.new,
                        to: entry.old.lastPathComponent
                    ) else { continue }
                    let backPath = PathRelation.relativePath(of: back, in: rootURL)
                    if backPath != entry.newPath {
                        PersistenceCascade.rekey(
                            from: entry.newPath,
                            to: backPath,
                            isDirectory: false,
                            context: context
                        )
                        settings.rekey(from: entry.new, to: back)
                    }
                    restored += 1
                }
                return "已把 \(restored) 个名字改回"
            }
        }

        endSelection()
        store.reload()
        if let firstError {
            alertMessage = firstError
        } else {
            notice = "已重命名 \(renames.count) 项"
        }
    }

    // MARK: - ZIP 解压（文档 §5）

    /// 解压到当前目录下与包同名的文件夹；重名就走「名称 1」。
    /// 失败或取消只回收本次新建的目录，不会连带删掉用户已有的同名文件夹。
    private func unzip(_ item: LibraryStore.Item) {
        #if canImport(ReadiumZIPFoundation)
        guard unzipProgress == nil else { return }

        let folderName = ArchiveExtraction.destinationFolderName(
            for: item.name,
            existing: store.items.map(\.name)
        )
        let destination = store.directoryURL.appendingPathComponent(folderName, isDirectory: true)
        let progress = ArchiveService.makeProgress()
        unzipProgress = progress
        unzippingItem = item

        Task { @MainActor in
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    _ = try await ArchiveService.unzip(archive: item.url, into: destination, progress: progress)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value

            unzipProgress = nil
            unzippingItem = nil
            store.reload()

            switch result {
            case .success:
                notice = "已解压到「\(folderName)」"
            case .failure(let error):
                let cancelled = ArchiveService.isCancellation(error)
                alertMessage = ArchiveExtraction.failureMessage(
                    cancelled: cancelled,
                    reason: cancelled ? nil : error.localizedDescription
                )
            }
        }
        #else
        alertMessage = "当前环境没有 ZIP 解压能力"
        #endif
    }

    // MARK: - 菜单

    @ViewBuilder
    private func fileMenu(_ file: LibraryStore.Item) -> some View {
        Button("打开", systemImage: "book") { openFile = file }
        Divider()
        if FileRoute.resolve(for: file.url) == .archive {
            Button("解压到当前文件夹", systemImage: "archivebox") { unzip(file) }
        }
        Button("选择", systemImage: "checkmark.circle") { beginSelection(with: file) }
        Button("重命名", systemImage: "pencil") { renameTarget = file }
        Button("移动", systemImage: "folder") { moveTarget = file }
        Button("复制", systemImage: "plus.square.on.square") { duplicate(file) }
        Button("导出", systemImage: "square.and.arrow.up") { sharePayload = SharePayload(url: file.url) }
        Button("信息", systemImage: "info.circle") { infoTarget = file }
        Divider()
        Button("删除", systemImage: "trash", role: .destructive) { moveToRecycleBin(file) }
    }

    /// 文件夹没有「复制」（文档口径：文件夹不参与复制），也没有「导出」。
    @ViewBuilder
    private func folderMenu(_ folder: LibraryStore.Item) -> some View {
        Button("选择", systemImage: "checkmark.circle") { beginSelection(with: folder) }
        Button("重命名", systemImage: "pencil") { renameTarget = folder }
        Button("移动", systemImage: "folder") { moveTarget = folder }
        Button("信息", systemImage: "info.circle") { infoTarget = folder }
        Divider()
        Button("删除", systemImage: "trash", role: .destructive) { moveToRecycleBin(folder) }
    }

    // MARK: - 删除

    /// 删除 = 移入回收站，30 天内可恢复，所以不再加确认弹窗。
    ///
    /// 这里**不级联删记录**（文档 §4.4：只有彻底删除才级联）：文件还在 `.trash`
    /// 里的时候把进度删掉，恢复回来也回不到原来那一页。记录的清理交给
    /// `RecycleBinView` 的单条删除 / 清空 / 30 天过期三处。
    private func moveToRecycleBin(_ item: LibraryStore.Item) {
        let relativePath = store.relativePath(of: item)
        do {
            let entry = try TrashStore(rootURL: store.rootURL).moveToTrash(
                at: item.url,
                isDirectory: item.isDirectory,
                relativePath: relativePath
            )
            store.reload()
            notice = "已移入回收站，30 天内可在设置里恢复"
            recordTrashUndo(entry, name: item.name)
        } catch let error as TrashError {
            alertMessage = error.message
        } catch {
            alertMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    /// 删除的撤销 = 按回收站条目原样恢复；阅读记忆本来就没删（B04），恢复后直接续上。
    private func recordTrashUndo(_ entry: TrashEntry, name: String) {
        let rootURL = store.rootURL
        undo.record("删除「\(name)」") {
            switch try TrashStore(rootURL: rootURL).restore(entry) {
            case .restored:
                return "已恢复「\(name)」"
            case .renamed(_, let newName):
                return "原位置已有同名文件，已恢复为「\(newName)」"
            case .fellBackToRoot:
                return "原文件夹已不存在，已恢复到根目录"
            }
        }
    }

    // MARK: - 重命名

    private func performRename(_ item: LibraryStore.Item, to newName: String) {
        let oldPath = store.relativePath(of: item)
        do {
            let renamed = try store.rename(item, to: newName)
            // 改名保留阅读记忆：把记录里的路径改成新路径，页码不动（文档 §4.4）
            let newPath = PathRelation.relativePath(of: renamed, in: store.rootURL)
            if oldPath != newPath {
                PersistenceCascade.rekey(
                    from: oldPath,
                    to: newPath,
                    isDirectory: item.isDirectory,
                    context: modelContext
                )
                settingsStore.rekey(from: item.url, to: renamed)
            }
            recordRenameUndo(item: item, renamed: renamed, newPath: newPath, oldPath: oldPath)
        } catch let error as FileOperationError {
            alertMessage = error.message
        } catch {
            alertMessage = "重命名失败：\(error.localizedDescription)"
        }
    }

    private func recordRenameUndo(
        item: LibraryStore.Item,
        renamed: URL,
        newPath: String,
        oldPath: String
    ) {
        let rootURL = store.rootURL
        let settings = settingsStore
        let isDirectory = item.isDirectory
        let originalName = item.name
        let context = modelContext
        undo.record("改名「\(originalName)」→「\(renamed.lastPathComponent)」") {
            let restored = try FileOperator(rootURL: rootURL).rename(renamed, to: originalName)
            let backPath = PathRelation.relativePath(of: restored, in: rootURL)
            if backPath != newPath {
                PersistenceCascade.rekey(
                    from: newPath,
                    to: backPath,
                    isDirectory: isDirectory,
                    context: context
                )
                settings.rekey(from: renamed, to: restored)
            }
            return "已把「\(renamed.lastPathComponent)」改回「\(originalName)」"
        }
    }

    // MARK: - 移动 / 复制

    private func performMove(_ item: LibraryStore.Item, into destination: URL) {
        let oldPath = store.relativePath(of: item)
        do {
            let moved = try store.move(item, into: destination)
            let newPath = PathRelation.relativePath(of: moved, in: store.rootURL)
            if oldPath != newPath {
                // 移动同样保留阅读记忆
                PersistenceCascade.rekey(
                    from: oldPath,
                    to: newPath,
                    isDirectory: item.isDirectory,
                    context: modelContext
                )
                settingsStore.rekey(from: item.url, to: moved)
            }
            if moved.lastPathComponent != item.name {
                notice = "目标位置已有同名文件，已改名为「\(moved.lastPathComponent)」"
            }
            recordMoveUndo(item: item, moved: moved, newPath: newPath)
        } catch let error as FileOperationError {
            alertMessage = error.message
        } catch {
            alertMessage = "移动失败：\(error.localizedDescription)"
        }
    }

    private func recordMoveUndo(item: LibraryStore.Item, moved: URL, newPath: String) {
        let rootURL = store.rootURL
        let settings = settingsStore
        let isDirectory = item.isDirectory
        let parent = item.url.deletingLastPathComponent()
        let name = item.name
        let context = modelContext
        undo.record("移动「\(name)」") {
            let back = try FileOperator(rootURL: rootURL).move(moved, into: parent)
            let backPath = PathRelation.relativePath(of: back, in: rootURL)
            if backPath != newPath {
                PersistenceCascade.rekey(
                    from: newPath,
                    to: backPath,
                    isDirectory: isDirectory,
                    context: context
                )
                settings.rekey(from: moved, to: back)
            }
            return "已把「\(back.lastPathComponent)」移回「\(parent.lastPathComponent)」"
        }
    }

    private func duplicate(_ item: LibraryStore.Item) {
        do {
            let copy = try store.duplicate(item)
            notice = "已复制为「\(copy.lastPathComponent)」"
        } catch let error as FileOperationError {
            alertMessage = error.message
        } catch {
            alertMessage = "复制失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 撤销

    /// 新建（文件夹 / 文件）的撤销 = 把它移进回收站（仍走 30 天保留，不直接物理删）。
    private func recordCreateUndo(_ created: LibraryStore.Item) {
        let rootURL = store.rootURL
        let path = PathRelation.relativePath(of: created.url, in: rootURL)
        let name = created.name
        let isDirectory = created.isDirectory
        let noun = isDirectory ? "文件夹" : "文件"
        undo.record("新建\(noun)「\(name)」") {
            _ = try TrashStore(rootURL: rootURL).moveToTrash(
                at: created.url,
                isDirectory: isDirectory,
                relativePath: path
            )
            return "已撤销新建\(noun)「\(name)」"
        }
    }

    private func performUndo() {
        guard let result = undo.undo() else { return }
        switch result {
        case .success(let message):
            store.reload()
            notice = message
        case .failure(let error):
            if let trash = error as? TrashError {
                alertMessage = "撤销失败：\(trash.message)"
            } else if let operation = error as? FileOperationError {
                alertMessage = "撤销失败：\(operation.message)"
            } else {
                alertMessage = "撤销失败：\(error.localizedDescription)"
            }
        }
    }
}

/// 行在列表中的位置。连续选择靠它把手指的 y 坐标换算成行号，
/// 不依赖 `List` 自己的行几何（那是私有实现）。
private struct RowFramePreferenceKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]

    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

private struct SearchHitRow: View {

    let hit: SearchHit

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: hit.isDirectory ? "folder.fill" : "doc.text")
                    .foregroundStyle(.tint)
                Text(hit.name)
                    .font(Tokens.textStyle(.body))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            // 同名文件很多时靠路径区分，所以位置一行始终显示
            Text(hit.relativePath)
                .font(Tokens.textStyle(.caption))
                .foregroundStyle(Tokens.UI.secondaryLabel)
                .lineLimit(1)

            if let snippet = hit.snippet {
                Text(snippet)
                    .font(Tokens.textStyle(.caption))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(hit.isDirectory ? "文件夹 \(hit.name)" : "文件 \(hit.name)，位于 \(hit.relativePath)")
    }
}

/// 文件夹网格（文档 §5）：2 列，图标 + 名称，长按出菜单。
private struct FolderGrid: View {

    let folders: [LibraryStore.Item]
    let menu: (LibraryStore.Item) -> AnyView
    let onOpen: (LibraryStore.Item) -> Void

    private let columns = [
        GridItem(.flexible(), spacing: Tokens.Spacing.m),
        GridItem(.flexible(), spacing: Tokens.Spacing.m)
    ]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: Tokens.Spacing.m) {
            ForEach(folders) { folder in
                // 用 Button 而不是 NavigationLink：List 会给行里的链接补一个箭头，
                // 那个箭头会落在两列网格的卡片外面，看着像多出来的控件。
                Button {
                    onOpen(folder)
                } label: {
                    FolderGridCell(item: folder)
                }
                .buttonStyle(.plain)
                .contextMenu { menu(folder) }
                .accessibilityLabel("文件夹 \(folder.name)")
                .accessibilityHint("打开文件夹")
            }
        }
    }
}

private struct FolderGridCell: View {

    let item: LibraryStore.Item

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            Image(systemName: "folder.fill")
                .font(.title2)
                .foregroundStyle(Tokens.UI.tint)

            Text(item.name)
                .font(Tokens.textStyle(.subheadline, weight: .medium))
                .foregroundStyle(Tokens.UI.label)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Tokens.Spacing.m)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: Tokens.cornerRadius, style: .continuous)
                .fill(Tokens.UI.surface)
        )
        .contentShape(RoundedRectangle(cornerRadius: Tokens.cornerRadius, style: .continuous))
    }
}
#endif
