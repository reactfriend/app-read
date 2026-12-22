#if !os(macOS)
import SwiftUI
import FileReaderCore

/// 文件夹行：文件库里所有层级共用。
struct FolderRow: View {
    let item: LibraryStore.Item

    var body: some View {
        FRListRow(
            icon: "folder.fill",
            title: item.name,
            accessibilityLabel: "文件夹 \(item.name)"
        )
    }
}

/// 文件行。
struct FileRow: View {
    let item: LibraryStore.Item

    var body: some View {
        FRListRow(
            icon: iconName,
            title: item.name,
            subtitle: subtitle,
            accessibilityLabel: "\(item.name)，\(subtitle)"
        )
    }

    private var subtitle: String {
        let size = ByteCountFormatter.string(fromByteCount: item.byteSize, countStyle: .file)
        let date = item.modifiedAt.formatted(.dateTime.year().month().day())
        return "\(date) · \(size)"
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
#endif
