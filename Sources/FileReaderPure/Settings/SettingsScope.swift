import Foundation

/// 文件级阅读设置的键运算（BUG 清单 B08）。纯字符串，不碰文件系统，可在 Windows 单测。
///
/// 键一律是**库内相对路径**：`报告/年报.pdf`。绝对路径会随容器 UUID、改名、移动失效。
public enum SettingsScope {

    /// 文件在库内的相对键；本身是根或算不出来时返回空串（调用方应视为「没有键」）。
    public static func key(for url: URL, in root: URL) -> String {
        let rootPath = PathRelation.normalizedPath(root)
        let target = PathRelation.normalizedPath(url)
        guard target != rootPath, target.hasPrefix(rootPath + "/") else { return "" }
        return String(target.dropFirst(rootPath.count + 1))
    }

    /// 历史键迁移：绝对路径折算成相对键，相对键原样保留，库外键不返回（即丢弃）。
    /// 返回「旧键 → 新键」，调用方据它搬家；不在表里的键就是要丢的。
    public static func migratedKeys<S: Sequence>(from keys: S, root: URL) -> [String: String]
    where S.Element == String {
        let rootPath = PathRelation.normalizedPath(root)
        var result: [String: String] = [:]
        for key in keys {
            guard key.hasPrefix("/") else {
                result[key] = key
                continue
            }
            let path = PathRelation.normalizedPath(URL(fileURLWithPath: key))
            guard path.hasPrefix(rootPath + "/") else { continue }
            result[key] = String(path.dropFirst(rootPath.count + 1))
        }
        return result
    }

    /// 改名 / 移动后的搬家表：自身换键，子树的键统一改前缀。
    /// 返回空表表示没有键需要动（键相同、任一侧为空）。
    public static func rekeyed<S: Sequence>(_ keys: S, from oldKey: String, to newKey: String) -> [String: String]
    where S.Element == String {
        guard !oldKey.isEmpty, !newKey.isEmpty, oldKey != newKey else { return [:] }
        let prefix = oldKey + "/"
        var result: [String: String] = [:]
        for key in keys {
            if key == oldKey {
                result[key] = newKey
            } else if key.hasPrefix(prefix) {
                result[key] = newKey + "/" + key.dropFirst(prefix.count)
            }
        }
        return result
    }

    /// 彻底删除后要清的键：自身 + 整个子树。
    public static func keysToRemove<S: Sequence>(under base: String, in keys: S) -> [String]
    where S.Element == String {
        guard !base.isEmpty else { return [] }
        let prefix = base + "/"
        return keys.filter { $0 == base || $0.hasPrefix(prefix) }
    }
}
