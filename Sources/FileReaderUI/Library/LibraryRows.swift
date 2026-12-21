#if !os(macOS)
import SwiftUI
import FileReaderCore

/// 文件夹行：文件库里所有层级共用。
struct FolderRow: View {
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
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("文件夹 \(item.name)")
    }
}

/// 文件行。
struct FileRow: View {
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
                Text(subtitle)
                    .font(Tokens.textStyle(.footnote))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .frame(minHeight: Tokens.minHitTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.name)，\(subtitle)")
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
