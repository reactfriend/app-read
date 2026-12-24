import Foundation

/// 信息面板数据：名称、类型、大小、位置、子项数量全部**实时**读 `FileManager`，
/// 不写任何持久化（P0-5 建 SwiftData 容器时不需要回填）。
public struct FileItemInfo: Equatable, Sendable {
    public let name: String
    public let kindDescription: String
    public let isDirectory: Bool
    public let byteSize: Int64
    public let childCount: Int?
    public let createdAt: Date?
    public let modifiedAt: Date?
    public let relativePath: String

    public var sizeDescription: String? {
        guard !isDirectory else { return nil }
        return DisplayFormat.byteSize(byteSize)
    }

    public var locationDescription: String {
        relativePath.isEmpty ? "文件库（根目录）" : relativePath
    }
}

public enum FileItemInfoLoader {

    public static func load(
        url: URL,
        rootURL: URL? = nil,
        fileManager: FileManager = .default
    ) -> FileItemInfo {
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .fileSizeKey,
            .creationDateKey,
            .contentModificationDateKey
        ]
        let values = try? url.resourceValues(forKeys: Set(keys))
        let isDirectory = values?.isDirectory ?? false
        let childCount: Int? = isDirectory
            ? (try? fileManager.contentsOfDirectory(atPath: url.path).count)
            : nil
        let relativePath = rootURL.map { PathRelation.relativePath(of: url, in: $0) } ?? url.lastPathComponent

        return FileItemInfo(
            name: url.lastPathComponent,
            kindDescription: isDirectory ? "文件夹" : kindDescription(for: url),
            isDirectory: isDirectory,
            byteSize: Int64(values?.fileSize ?? 0),
            childCount: childCount,
            createdAt: values?.creationDate,
            modifiedAt: values?.contentModificationDate,
            relativePath: relativePath
        )
    }

    /// 类型名走 `FileRoute`，保证「信息面板说的格式」和「点开时走的阅读器」是同一套判断。
    private static func kindDescription(for url: URL) -> String {
        switch FileRoute.resolve(for: url) {
        case .pdf:
            return "PDF 文档"
        case .text:
            return textDescription(for: url.pathExtension.lowercased())
        case .quickLook:
            return quickLookDescription(for: url.pathExtension.lowercased())
        case .archive:
            return "压缩包"
        case .epub:
            return "EPUB 电子书"
        case .book:
            return "电子书"
        }
    }

    private static func textDescription(for ext: String) -> String {
        switch ext {
        case "txt": return "纯文本"
        case "md", "markdown": return "Markdown 文本"
        case "log": return "日志文本"
        default: return "纯文本"
        }
    }

    private static func quickLookDescription(for ext: String) -> String {
        switch ext {
        case "doc", "docx": return "Word 文档"
        case "xls", "xlsx", "csv": return "表格"
        case "ppt", "pptx": return "演示文稿"
        case "txt", "md": return "纯文本"
        case "rtf": return "富文本"
        case "jpg", "jpeg", "png", "heic", "gif": return "图片"
        case "": return "文件"
        default: return "\(ext.uppercased()) 文件"
        }
    }
}