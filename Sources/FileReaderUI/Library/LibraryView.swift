import SwiftUI
import UniformTypeIdentifiers
import FileReaderCore

/// 文件库：根目录文件夹 + 文件列表 + 导入 + 新建文件夹（文档 §5）。
/// 视觉遵循 HIG：系统分组列表、语义字号、44pt 命中区、不自造卡片。
public struct LibraryView: View {

    @State private var store = LibraryStore()
    @State private var isImporting = false
    @State private var newFolderName = ""
    @State private var showNewFolder = false
    @State private var openFile: LibraryStore.Item?
    @State private var alertMessage: String?
    @State private var pendingDelete: LibraryStore.Item?

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                if !store.folders.isEmpty {
                    Section("文件夹") {
                        ForEach(store.folders) { folder in
                            FolderRow(item: folder)
                                .contentShape(Rectangle())
                                .contextMenu {
                                    Button("删除", systemImage: "trash", role: .destructive) {
                                        pendingDelete = folder
                                    }
                                }
                                .swipeActions {
                                    Button("删除", role: .destructive) { pendingDelete = folder }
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
                            .contextMenu {
                                Button("删除", systemImage: "trash", role: .destructive) {
                                    pendingDelete = file
                                }
                            }
                            .swipeActions {
                                Button("删除", role: .destructive) { pendingDelete = file }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("文件库")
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
                Button("移入回收站", role: .destructive) { movePendingItemToTrash() }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("会保留 30 天，可在「设置 → 回收站」恢复")
            }
            .task { store.reload() }
            .refreshable { store.reload() }
            .fullScreenCover(item: $openFile) { file in
                ReaderView(fileURL: file.url)
            }
        }
    }

    /// 删除 = 移进回收站，不做物理删除（文档 §4.3）。
    private func movePendingItemToTrash() {
        guard let item = pendingDelete else { return }
        pendingDelete = nil
        do {
            _ = try TrashStore(rootURL: store.rootURL).moveToTrash(
                at: item.url,
                isDirectory: item.isDirectory,
                relativePath: item.name
            )
            store.reload()
        } catch let error as TrashError {
            alertMessage = error.message
        } catch {
            alertMessage = "删除失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 行

private struct FolderRow: View {
    let item: LibraryStore.Item

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(Tokens.textStyle(.body))
                .foregroundStyle(.tint)
                .frame(width: 28, alignment: .center)
            Text(item.name)
                .font(Tokens.textStyle(.body))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: Tokens.minHitTarget)
        .accessibilityElement(children: .combine)
    }
}

private struct FileRow: View {
    let item: LibraryStore.Item

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(Tokens.textStyle(.body))
                .foregroundStyle(.tint)
                .frame(width: 28, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(Tokens.textStyle(.body))
                    .lineLimit(1)
                Text(item.modifiedAt, format: .dateTime.year().month().day())
                    .font(Tokens.textStyle(.footnote))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .frame(minHeight: Tokens.minHitTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var iconName: String {
        switch item.url.pathExtension.lowercased() {
        case "pdf": return "doc.richtext"
        case "epub", "mobi", "azw3": return "book.closed"
        case "docx", "doc": return "doc.text"
        case "xlsx", "xls": return "tablecells"
        case "zip": return "archivebox"
        default: return "doc.plaintext"
        }
    }
}