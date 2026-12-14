import SwiftUI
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
struct DirectoryView: View {

    @State private var store: LibraryStore

    @State private var isImporting = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var openFile: LibraryStore.Item?
    @State private var alertMessage: String?

    @State private var pendingDelete: LibraryStore.Item?
    @State private var renameTarget: LibraryStore.Item?
    @State private var moveTarget: LibraryStore.Item?
    @State private var infoTarget: LibraryStore.Item?
    @State private var sharePayload: SharePayload?

    init(directoryURL: URL?) {
        _store = State(initialValue: LibraryStore(directoryURL: directoryURL))
    }

    var body: some View {
        List {
            if !store.folders.isEmpty {
                Section("文件夹") {
                    ForEach(store.folders) { folder in
                        NavigationLink {
                            DirectoryView(directoryURL: folder.url)
                        } label: {
                            FolderRow(item: folder)
                        }
                        .contextMenu { folderMenu(folder) }
                        .swipeActions(edge: .trailing) {
                            Button("删除", role: .destructive) {
                                pendingDelete = folder
                            }
                        }
                    }
                }
            }

            Section("文件") {
                if store.files.isEmpty {
                    ContentUnavailableView(
                        "还没有文件",
                        systemImage: "doc",
                        description: Text("点右上角「＋」导入 PDF、Office 文档或电子书")
                    )
                    .padding(.vertical, 24)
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
                        .swipeActions(edge: .trailing) {
                            Button("删除", role: .destructive) {
                                pendingDelete = file
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(store.title)
        .navigationBarTitleDisplayMode(store.isRootDirectory ? .large : .inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("导入文件", systemImage: "square.and.arrow.down") { isImporting = true }
                    Button("新建文件夹", systemImage: "folder.badge.plus") { showNewFolder = true }
                } label: {
                    Image(systemName: "plus")
                        .font(Tokens.textStyle(.body, weight: .semibold))
                        .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("导入或新建文件夹")
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.pdf, .plainText, .zip, .spreadsheet, .wordProcessing, .item],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                let accessed = urls.map { url -> URL in
                    _ = url.startAccessingSecurityScopedResource()
                    return url
                }
                store.importFiles(from: accessed)
                accessed.forEach { $0.stopAccessingSecurityScopedResource() }
                if let message = store.errorMessage { alertMessage = message }
            case .failure(let error):
                alertMessage = "选择文件失败：\(error.localizedDescription)"
            }
        }
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("名称", text: $newFolderName)
            Button("取消", role: .cancel) { newFolderName = "" }
            Button("创建") {
                do {
                    try store.createFolder(named: newFolderName)
                } catch let error as FileNamingError {
                    alertMessage = error.message
                } catch {
                    alertMessage = error.localizedDescription
                }
                newFolderName = ""
            }
        } message: {
            Text("同层不能重名，最多 80 个字符")
        }
        .alert("提示", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
        .confirmationDialog(
            "删除「\(pendingDelete?.name ?? "")」？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("移入回收站", role: .destructive) { performDeletePending() }
            Button("取消", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("会保留 30 天，可在「设置 → 回收站」恢复")
        }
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
            ShareSheet(url: payload.url)
        }
        .task { store.reload() }
        .refreshable { store.reload() }
        .fullScreenCover(item: $openFile) { file in
            ReaderView(fileURL: file.url)
        }
    }

    // MARK: - 菜单

    @ViewBuilder
    private func fileMenu(_ file: LibraryStore.Item) -> some View {
        Button("打开", systemImage: "book") { openFile = file }
        Divider()
        Button("重命名", systemImage: "pencil") { renameTarget = file }
        Button("移动", systemImage: "folder") { moveTarget = file }
        Button("复制", systemImage: "plus.square.on.square") { duplicate(file) }
        Button("导出", systemImage: "square.and.arrow.up") { sharePayload = SharePayload(url: file.url) }
        Button("信息", systemImage: "info.circle") { infoTarget = file }
        Divider()
        Button("删除", systemImage: "trash", role: .destructive) { pendingDelete = file }
    }

    /// 文件夹没有「复制」（文档口径：文件夹不参与复制），也没有「导出」。
    @ViewBuilder
    private func folderMenu(_ folder: LibraryStore.Item) -> some View {
        Button("重命名", systemImage: "pencil") { renameTarget = folder }
        Button("移动", systemImage: "folder") { moveTarget = folder }
        Button("信息", systemImage: "info.circle") { infoTarget = folder }
        Divider()
        Button("删除", systemImage: "trash", role: .destructive) { pendingDelete = folder }
    }

    // MARK: - 删除

    private func performDeletePending() {
        guard let item = pendingDelete else { return }
        pendingDelete = nil
        do {
            _ = try TrashStore(rootURL: store.rootURL).moveToTrash(
                at: item.url,
                isDirectory: item.isDirectory,
                relativePath: store.relativePath(of: item)
            )
            store.reload()
        } catch let error as TrashError {
            alertMessage = error.message
        } catch {
            alertMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 重命名

    private func performRename(_ item: LibraryStore.Item, to newName: String) {
        do {
            try store.rename(item, to: newName)
        } catch let error as FileOperationError {
            alertMessage = error.message
        } catch {
            alertMessage = "重命名失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 移动 / 复制

    private func performMove(_ item: LibraryStore.Item, into destination: URL) {
        do {
            let moved = try store.move(item, into: destination)
            if moved.lastPathComponent != item.name {
                alertMessage = "目标位置已有同名文件，已改名为「\(moved.lastPathComponent)」"
            }
        } catch let error as FileOperationError {
            alertMessage = error.message
        } catch {
            alertMessage = "移动失败：\(error.localizedDescription)"
        }
    }

    private func duplicate(_ item: LibraryStore.Item) {
        do {
            let copy = try store.duplicate(item)
            alertMessage = "已复制为「\(copy.lastPathComponent)」"
        } catch let error as FileOperationError {
            alertMessage = error.message
        } catch {
            alertMessage = "复制失败：\(error.localizedDescription)"
        }
    }
}