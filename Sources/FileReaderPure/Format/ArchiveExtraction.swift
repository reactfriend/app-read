import Foundation

/// ZIP 解压的纯逻辑部分（文档 §5「ZIP 浏览与解压」）。
///
/// 真正解包交给 ZIPFoundation，这里只负责三件可以脱离平台验证的事：
/// 落到哪个目录名、包内条目是否安全、失败/取消后要清哪些东西。
public enum ArchiveExtraction {

    /// 解压目标目录名：包名去掉 `.zip`，与现有条目重名时走「名称 1」。
    public static func destinationFolderName(for archiveName: String, existing: [String]) -> String {
        let base = FileNaming.split(archiveName).base
        return FileNaming.uniqueName(
            base: base.isEmpty ? FileNaming.fallbackBase : base,
            pathExtension: nil,
            existing: existing
        )
    }

    /// 包内条目路径是否该跳过：`__MACOSX/`、`._` 资源叉、隐藏文件都不是用户内容。
    public static func isSkippable(entryPath: String) -> Bool {
        let path = entryPath.replacingOccurrences(of: "\\", with: "/")
        if path.hasPrefix("__MACOSX/") { return true }
        let last = path.split(separator: "/").last.map(String.init) ?? path
        if last.hasPrefix("._") { return true }
        if last.hasPrefix("."), last != ".", last != ".." { return true }
        return false
    }

    /// 规范化成可以安全拼到目标目录下的相对路径。
    ///
    /// 返回 nil 表示这个条目**不能解**：绝对路径、盘符、`..` 上跳。
    /// 这类条目构成 zip-slip，宁可整条丢弃，也不做「尽力而为」的截断——截断会把
    /// `../../etc/x` 变成合法文件，反而更难排查。
    public static func safeRelativePath(_ raw: String) -> String? {
        let unified = raw.replacingOccurrences(of: "\\", with: "/")
        guard !unified.isEmpty, !unified.hasPrefix("/") else { return nil }
        guard !unified.contains(":") else { return nil }

        var parts: [String] = []
        for component in unified.split(separator: "/", omittingEmptySubsequences: true) {
            if component == "." { continue }
            if component == ".." { return nil }
            parts.append(String(component))
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "/")
    }

    /// 解压失败的清理范围：只删本次创建的目录，不动用户原有目录。
    public static func shouldRemoveOnFailure(createdDestination: Bool) -> Bool {
        createdDestination
    }

    // MARK: - 解包计划（B35）

    /// 包内一条原始条目。`isDirectory` 与 `isSymbolicLink` 由解包库给出
    /// （若压缩包把目录条目写错，按文件落盘也比丢内容好）。
    public struct RawEntry: Equatable, Sendable {
        public let path: String
        public let isDirectory: Bool
        public let isSymbolicLink: Bool

        public init(path: String, isDirectory: Bool = false, isSymbolicLink: Bool = false) {
            self.path = path
            self.isDirectory = isDirectory
            self.isSymbolicLink = isSymbolicLink
        }
    }

    /// 一条要落盘的条目：`source` 用来从压缩包里取数据，`relativePath` 是目标目录下的相对路径。
    public struct PlannedEntry: Equatable, Sendable {
        public let source: String
        public let relativePath: String
        public let isDirectory: Bool

        public init(source: String, relativePath: String, isDirectory: Bool) {
            self.source = source
            self.relativePath = relativePath
            self.isDirectory = isDirectory
        }
    }

    public struct UnzipPlan: Equatable, Sendable {
        public let entries: [PlannedEntry]
        /// 被安全规则或系统垃圾规则丢掉的条目数（`__MACOSX`、`._` 资源叉、zip-slip 条目、软链接）
        public let dropped: Int
        /// 压平掉的顶层目录名；没压平就是 nil
        public let flattenedPrefix: String?

        public var fileCount: Int { entries.filter { !$0.isDirectory }.count }
        public var isEmpty: Bool { entries.isEmpty }
    }

    /// 规划整包解压（B35）：安全过滤 + 「包内只有一个顶层文件夹」压平。
    ///
    /// 为什么要在解包**前**做完整清单：
    /// - zip-slip 只能靠拼路径之前拦（`../` 一旦落到文件系统就已经晚了）；
    /// - 压平要看「所有条目是不是都在同一个顶层目录下」，这只能靠全量条目判断；
    /// - 解包库自带的 `unzipItem` 会把包结构原样铺开，做不到上面两条。
    public static func plan(entryPaths: [RawEntry]) -> UnzipPlan {
        var dropped = 0
        var safe: [PlannedEntry] = []
        var seen = Set<String>()

        for entry in entryPaths {
            guard !entry.isSymbolicLink else { dropped += 1; continue }
            let raw = entry.path.replacingOccurrences(of: "\\", with: "/")
            guard !isSkippable(entryPath: raw) else { dropped += 1; continue }
            // 纯目录条目允许以 `/` 结尾，校验前先去掉尾斜杠
            let trimmed = raw.hasSuffix("/") ? String(raw.dropLast()) : raw
            guard let relative = safeRelativePath(trimmed) else { dropped += 1; continue }
            let isDirectory = entry.isDirectory
            // 同一个相对路径出现两次（目录条目重复、文件重名）时只认第一条，不去覆盖
            guard !seen.contains(relative) else { dropped += 1; continue }
            seen.insert(relative)
            safe.append(PlannedEntry(source: entry.path, relativePath: relative, isDirectory: isDirectory))
        }

        // 压平判定：所有条目都是「某个共同顶层目录」的后代，且这个目录本身不算内容。
        // 判定时先剔掉「顶层目录自己的条目」——它是那个目录，不是它下面的内容，
        // 带着它算会让「所有条目都在同一目录下」永远不成立。
        let contentPaths = safe
            .filter { !($0.isDirectory && !$0.relativePath.contains("/")) }
            .map(\.relativePath)
        let prefix = commonTopLevelDirectory(of: contentPaths)
        guard let prefix else {
            return UnzipPlan(
                entries: droppingImpliedDirectories(safe),
                dropped: dropped,
                flattenedPrefix: nil
            )
        }

        var flattened: [PlannedEntry] = []
        for entry in safe {
            let stripped = String(entry.relativePath.dropFirst(prefix.count + 1))
            // 顶层目录自身的条目（`资料/`）剥完为空：压平后它就是目标目录本身，不用再建
            guard !stripped.isEmpty else { dropped += 1; continue }
            flattened.append(PlannedEntry(source: entry.source, relativePath: stripped, isDirectory: entry.isDirectory))
        }
        return UnzipPlan(
            entries: droppingImpliedDirectories(flattened),
            dropped: dropped,
            flattenedPrefix: prefix
        )
    }

    /// 去掉「已有子条目」的目录条目：解包时建子文件会自动建出父目录，
    /// 再单独解一条同名目录会被当成重复条目（个别压缩包会把目录条目写两遍）。
    /// 空目录条目保留 —— 那种没有子条目，删了就丢结构。
    static func droppingImpliedDirectories(_ entries: [PlannedEntry]) -> [PlannedEntry] {
        guard entries.count > 1 else { return entries }
        var implied = Set<String>()
        for entry in entries {
            var parent = (entry.relativePath as NSString).deletingLastPathComponent
            while !parent.isEmpty, parent != "." {
                implied.insert(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        guard !implied.isEmpty else { return entries }
        return entries.filter { !($0.isDirectory && implied.contains($0.relativePath)) }
    }

    /// 所有路径都在同一个顶层目录下时返回该目录名。
    ///
    /// 只要出现一个「直接放在根上」的条目（`readme.txt` 或深度为 1 的目录）就不压平 ——
    /// 那种包本来就该原样展开，压平会把文件挪进用户不认识的目录层级。
    static func commonTopLevelDirectory(of paths: [String]) -> String? {
        guard !paths.isEmpty else { return nil }
        var prefix: String?
        for path in paths {
            let parts = path.split(separator: "/", omittingEmptySubsequences: true)
            guard parts.count >= 2 else { return nil }
            let head = String(parts[0])
            if let current = prefix, current != head { return nil }
            prefix = head
        }
        return prefix
    }

    /// 取消/失败时的提示文案，UI 直接展示。
    public static func failureMessage(cancelled: Bool, reason: String?) -> String {
        if cancelled { return "已取消解压，已解出的部分已清理" }
        if let reason, !reason.isEmpty { return "解压失败：\(reason)" }
        return "解压失败，压缩包可能已损坏"
    }
}
