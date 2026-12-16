import Foundation

/// 路径关系判断：纯字符串运算，不触碰文件系统，便于单测。
public enum PathRelation {

    /// 去掉尾部斜杠并标准化，避免 `Documents/` 与 `Documents` 被当成两个路径。
    public static func normalizedPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    /// 相对根目录的路径，如 `报告/年报.pdf`；本身是根或不在根下时返回最后一段。
    public static func relativePath(of url: URL, in root: URL) -> String {
        let rootPath = normalizedPath(root)
        let target = normalizedPath(url)
        if target == rootPath { return "" }
        guard target.hasPrefix(rootPath + "/") else { return url.lastPathComponent }
        return String(target.dropFirst(rootPath.count + 1))
    }

    /// `candidate` 与 `parent` 相同，或位于 `parent` 之下。
    /// 用于「不能把文件夹移进自己或自己的子孙」（文档 §5）。
    public static func isSameOrDescendant(_ candidate: URL, of parent: URL) -> Bool {
        let parentPath = normalizedPath(parent)
        let candidatePath = normalizedPath(candidate)
        return candidatePath == parentPath || candidatePath.hasPrefix(parentPath + "/")
    }
}