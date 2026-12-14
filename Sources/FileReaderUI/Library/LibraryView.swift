import SwiftUI
import UniformTypeIdentifiers
import FileReaderCore

/// 文件库：根目录文件夹网格 + 文件列表 + 导入 + 新建文件夹（文档 §5）。
public struct LibraryView: View {

    @State private var store = LibraryStore()
    @State private var isImporting = false
    @State private var newFolderName = ""
    @State private var showNewFolder = false
    @State private var openFile: LibraryStore.Item?
    @State private var alertMessage: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                if !store.folders.isEmpty {
                    Section("文件夹") {
                        ForEach(store.folders) { folder in
                            Label(folder.name, systemImage: "folder")
                                .frame(minHeight: Tokens.rowHeight - 12, alignment: .leading)
                        }
                    }
                }

                Section("文件") {
                    if store.files.isEmpty {
                        ContentUnavailableView(
                            "还没有文件",
                            systemImage: "doc",
                            description: Text("右上角「＋」导入 PDF、Office 文档或电子书")
                        )
                    } else {
                        ForEach(store.files) { file in
                            Button {
                                openFile = file
                            } label: {
                                FileRow(item: file)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("文件库")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("导入文件", systemImage: "square.and.arrow.down") { isImporting = true }
                        Button("新建文件夹", systemImage: "folder.badge.plus") { showNewFolder = true }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建")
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
            .task { store.reload() }
            .fullScreenCover(item: $openFile) { file in
                ReaderView(fileURL: file.url)
            }
        }
    }
}

private struct FileRow: View {
    let item: LibraryStore.Item

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .foregroundStyle(.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(1)
                Text(item.modifiedAt, format: .dateTime.year().month().day())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    private var iconName: String {
        switch item.url.pathExtension.lowercased() {
        case "pdf": return "doc.richtext"
        case "epub", "mobi", "azw3": return "book"
        case "docx", "doc": return "doc.text"
        case "xlsx", "xls": return "tablecells"
        case "zip": return "archivebox"
        default: return "doc.plaintext"
        }
    }
}