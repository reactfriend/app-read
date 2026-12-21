import Foundation

/// 多选集合（文档 §5：多选后批量删除 / 移动）。
///
/// 只按 URL 记账，不持有列表快照：目录重读后由调用方用 `retainOnly` 清掉已消失的项，
/// 避免批量操作拿到一行已经不在的位置。
public struct LibrarySelection: Equatable, Sendable {

    public private(set) var ids: Set<URL>

    public init(ids: Set<URL> = []) {
        self.ids = ids
    }

    public var count: Int { ids.count }
    public var isEmpty: Bool { ids.isEmpty }

    public func contains(_ url: URL) -> Bool { ids.contains(url) }

    public mutating func toggle(_ url: URL) {
        if ids.contains(url) {
            ids.remove(url)
        } else {
            ids.insert(url)
        }
    }

    public mutating func set(_ url: URL, selected: Bool) {
        if selected {
            ids.insert(url)
        } else {
            ids.remove(url)
        }
    }

    public mutating func select<S: Sequence>(_ urls: S) where S.Element == URL {
        ids.formUnion(urls)
    }

    public mutating func clear() {
        ids.removeAll()
    }

    /// 目录重读后只保留仍然存在的项（已删除、已移走的自动退出选择）。
    public mutating func retainOnly(_ urls: [URL]) {
        ids.formIntersection(Set(urls))
    }

    /// 是否已全选（空列表视为未全选，防止「全选」按钮在空目录里亮着）。
    public func containsAll(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        return Set(urls).isSubset(of: ids)
    }

    /// 连续选择的区间：起点终点顺序任意，滑动方向不上不下都算。
    public static func span(_ anchor: Int, _ target: Int) -> ClosedRange<Int> {
        min(anchor, target)...max(anchor, target)
    }
}
