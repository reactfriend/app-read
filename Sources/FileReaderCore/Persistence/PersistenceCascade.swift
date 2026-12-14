import Foundation
import SwiftData

/// 文档 §4.4「数据一致性」：文件系统是真相，库里的记录跟着它走。
///
/// 两条路径：
/// - 删除文件时立刻级联（`remove`），不等下次启动；
/// - 启动时对账（`reconcile`），清掉崩溃 / 外部改名留下的孤儿记录。
public enum PersistenceCascade {

    public struct ReconcileResult: Equatable, Sendable {
        public let removedRecent: Int
        public let removedPending: Int

        public var total: Int { removedRecent + removedPending }
        public var isEmpty: Bool { total == 0 }
    }

    // MARK: - 级联删除

    /// 删除某个文件或整个文件夹后调用。
    /// - Parameters:
    ///   - relativePath: 相对文件库根的路径；空串表示整个文件库被清空。
    ///   - isDirectory: 文件夹要连带清掉所有子孙记录。
    public static func remove(
        relativePath: String,
        isDirectory: Bool,
        context: ModelContext
    ) {
        for row in recents(in: context) where matches(row.relativePath, key: relativePath, isDirectory: isDirectory) {
            context.delete(row)
        }
        for row in pendings(in: context) where matches(row.relativePath, key: relativePath, isDirectory: isDirectory) {
            context.delete(row)
        }
        save(context)
    }

    /// 纯字符串判定，单独提出来便于单测。
    public static func matches(_ candidate: String, key: String, isDirectory: Bool) -> Bool {
        guard !key.isEmpty else { return true }
        if candidate == key { return true }
        return isDirectory && candidate.hasPrefix(key + "/")
    }

    // MARK: - 启动对账

    @discardableResult
    public static func reconcile(
        rootURL: URL,
        context: ModelContext,
        fileManager: FileManager = .default
    ) -> ReconcileResult {
        let existing = existingRelativePaths(under: rootURL, fileManager: fileManager)

        var removedRecent = 0
        for row in recents(in: context) where !existing.contains(row.relativePath) {
            context.delete(row)
            removedRecent += 1
        }

        var removedPending = 0
        for row in pendings(in: context) where !existing.contains(row.relativePath) {
            context.delete(row)
            removedPending += 1
        }

        if removedRecent + removedPending > 0 { save(context) }
        return ReconcileResult(removedRecent: removedRecent, removedPending: removedPending)
    }

    /// 文件库下现存的所有**文件**相对路径。`.trash` 是隐藏目录，默认被跳过。
    public static func existingRelativePaths(
        under rootURL: URL,
        fileManager: FileManager = .default
    ) -> Set<String> {
        var result: Set<String> = []
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return result }

        for case let url as URL in enumerator {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard !isDirectory else { continue }
            let path = PathRelation.relativePath(of: url, in: rootURL)
            if !path.isEmpty { result.insert(path) }
        }
        return result
    }

    // MARK: - 内部

    private static func recents(in context: ModelContext) -> [RecentFile] {
        (try? context.fetch(FetchDescriptor<RecentFile>())) ?? []
    }

    private static func pendings(in context: ModelContext) -> [PendingAnnotationSync] {
        (try? context.fetch(FetchDescriptor<PendingAnnotationSync>())) ?? []
    }

    private static func save(_ context: ModelContext) {
        try? context.save()
    }
}