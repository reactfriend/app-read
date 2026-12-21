import Foundation
import SwiftData
import FileReaderPure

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

    // MARK: - 改键（改名 / 移动）

    /// 改名或移动之后改写记录里的路径，保住「读到第几页」（文档 §4.4）。
    ///
    /// 只改路径，不动页码；文件夹会连带改写子孙记录。
    /// 目标位置已经有记录时（同一本书两个路径都读过），保留目标那条、丢掉旧的一条，
    /// 避免撞唯一约束。写库失败就整体回滚，让调用方看到「记录没跟上」而不是脏上下文。
    /// - Returns: 实际改写成功的记录条数。
    @discardableResult
    public static func rekey(
        from oldPath: String,
        to newPath: String,
        isDirectory: Bool,
        context: ModelContext
    ) -> Int {
        guard !oldPath.isEmpty, !newPath.isEmpty, oldPath != newPath else { return 0 }

        let recentsAll = recents(in: context)
        let matched = recentsAll.filter { matches($0.relativePath, key: oldPath, isDirectory: isDirectory) }
        let matchedPendings = pendings(in: context)
            .filter { matches($0.relativePath, key: oldPath, isDirectory: isDirectory) }
        guard !matched.isEmpty || !matchedPendings.isEmpty else { return 0 }

        // 没被这次改名覆盖的记录还占着原位置，改写时不能落到同一个键上
        var occupied = Set(recentsAll.map(\.relativePath))
        for row in matched { occupied.remove(row.relativePath) }

        var rewritten = 0
        for row in matched {
            let target = rewrittenPath(row.relativePath, from: oldPath, to: newPath)
            if occupied.contains(target) {
                context.delete(row)
                continue
            }
            row.relativePath = target
            occupied.insert(target)
            rewritten += 1
        }

        // 待同步标记只是崩溃兜底，改名后旧标记已经没有意义，直接清掉
        for row in matchedPendings {
            context.delete(row)
        }

        do {
            try context.save()
        } catch {
            context.rollback()
            return 0
        }
        return rewritten
    }

    /// `旧前缀` → `新前缀`；非文件夹只匹配完全相同的那一条。
    private static func rewrittenPath(_ path: String, from oldPath: String, to newPath: String) -> String {
        guard path != oldPath else { return newPath }
        return newPath + String(path.dropFirst(oldPath.count))
    }

    // MARK: - 启动对账

    /// 回收站里仍可恢复的路径。对账时这些记录要保住（`docs/BUG清单.md` B04）：
    /// 文件只是进了 `.trash`，删掉记录等于「恢复」也回不到原进度。
    public struct PreservedPath: Equatable, Sendable {
        public let relativePath: String
        public let isDirectory: Bool

        public init(relativePath: String, isDirectory: Bool) {
            self.relativePath = relativePath
            self.isDirectory = isDirectory
        }
    }

    @discardableResult
    public static func reconcile(
        rootURL: URL,
        context: ModelContext,
        preserving: [PreservedPath] = [],
        fileManager: FileManager = .default
    ) -> ReconcileResult {
        let existing = existingRelativePaths(under: rootURL, fileManager: fileManager)

        func isPreserved(_ path: String) -> Bool {
            preserving.contains { matches(path, key: $0.relativePath, isDirectory: $0.isDirectory) }
        }

        var removedRecent = 0
        for row in recents(in: context) where !existing.contains(row.relativePath) && !isPreserved(row.relativePath) {
            context.delete(row)
            removedRecent += 1
        }

        var removedPending = 0
        for row in pendings(in: context) where !existing.contains(row.relativePath) && !isPreserved(row.relativePath) {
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