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

    /// 取消/失败时的提示文案，UI 直接展示。
    public static func failureMessage(cancelled: Bool, reason: String?) -> String {
        if cancelled { return "已取消解压，已解出的部分已清理" }
        if let reason, !reason.isEmpty { return "解压失败：\(reason)" }
        return "解压失败，压缩包可能已损坏"
    }
}
