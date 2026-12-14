import Foundation
import Observation
import FileReaderCore

/// 文件库状态。当前版本直接读写沙盒 Documents，不引入 SwiftData 文件索引（见 README 范围）。
@Observable
public final class LibraryStore {

    public struct Item: Identifiable, Hashable, Sendable {
        public let id: URL
        public let name: String
        public let isDirectory: Bool
        public let modifiedAt: Date
        public let byteSize: Int64

        public var url: URL { id }
    }

    public private(set) var items: [Item] = []
    public private(set) var errorMessage: String?

    public let rootURL: URL
    private let fileManager: FileManager

    public init(rootURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let rootURL {
            self.rootURL = rootURL
        } else {
            self.rootURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
        }
    }

    public var folders: [Item] { items.filter(\.isDirectory) }
    public var files: [Item] { items.filter { !$0.isDirectory } }

    // MARK: - 加载

    public func reload() {
        do {
            try ensureRootExists()
            let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
            let urls = try fileManager.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )

            items = urls.compactMap { url -> Item? in
                let values = try? url.resourceValues(forKeys: Set(keys))
                let isDirectory = values?.isDirectory ?? false
                let modified = values?.contentModificationDate ?? .distantPast
                let size = Int64(values?.fileSize ?? 0)
                return Item(
                    id: url,
                    name: url.lastPathComponent,
                    isDirectory: isDirectory,
                    modifiedAt: modified,
                    byteSize: size
                )
            }
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            errorMessage = nil
        } catch {
            errorMessage = "读取文件库失败：\(error.localizedDescription)"
        }
    }

    // MARK: - 导入

    /// 导入外部文件：体积校验 → 冲突改名 → 复制进沙盒。
    @discardableResult
    public func importFiles(from urls: [URL]) -> [Item] {
        if let violation = ImportLimits.validateBatchCount(urls.count) {
            errorMessage = violation.message
            return []
        }

        var imported: [Item] = []
        let existing = items.map(\.name)

        for source in urls {
            do {
                let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
                if let violation = ImportLimits.validateFileSize(size) {
                    errorMessage = violation.message
                    continue
                }

                let candidate = FileNaming.uniqueName(
                    base: FileNaming.split(source.lastPathComponent).base,
                    pathExtension: FileNaming.split(source.lastPathComponent).pathExtension,
                    existing: existing + imported.map(\.name)
                )
                let destination = rootURL.appendingPathComponent(candidate)
                try fileManager.copyItem(at: source, to: destination)
                imported.append(Item(
                    id: destination,
                    name: candidate,
                    isDirectory: false,
                    modifiedAt: Date(),
                    byteSize: size
                ))
            } catch {
                errorMessage = "导入「\(source.lastPathComponent)」失败：\(error.localizedDescription)"
            }
        }

        reload()
        return imported
    }

    // MARK: - 新建文件夹

    @discardableResult
    public func createFolder(named rawName: String) throws -> Item {
        let name = try FileNaming.validateUserInput(rawName)
        let siblings = folders.map(\.name)
        guard !siblings.contains(where: { $0.compare(name, options: .caseInsensitive) == .orderedSame }) else {
            throw FileNamingError.nameConflict(name)
        }
        let url = rootURL.appendingPathComponent(name, isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        reload()
        return Item(id: url, name: name, isDirectory: true, modifiedAt: Date(), byteSize: 0)
    }

    // MARK: - 内部

    private func ensureRootExists() throws {
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: rootURL.path, isDirectory: &isDirectory) {
            if !isDirectory.boolValue {
                try fileManager.removeItem(at: rootURL)
                try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
            }
        } else {
            try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        }
    }
}