import Foundation

/// 阅读器页码与跳页的纯逻辑（文档 §10：底部要有「当前页 / 总页」并支持跳页）。
///
/// 三件事都只有字符串与整数，脱离 UI 可测：
/// - 把「第 3 / 12 页」这类展示文案拼出来；
/// - 把用户输入的页码收敛成 0 起索引（空、非数字、0、越界都返回 nil，
///   由调用方决定是提示还是忽略，不在纯层弹错误）；
/// - 把任意页码夹到合法范围（续读记录、书签、搜索命中都可能带越界值）。
public enum PageNavigator {

    /// 展示文案：`3 / 12`。总页数为 0（还没加载完）时返回空串，调用方据此不显示胶囊。
    public static func label(currentIndex: Int, pageCount: Int) -> String {
        guard pageCount > 0 else { return "" }
        let index = clamp(currentIndex, pageCount: pageCount)
        return "\(index + 1) / \(pageCount)"
    }

    /// 0 起索引夹取。页数非法（≤0）时返回 0，调用方不该拿它去取页。
    public static func clamp(_ index: Int, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 0 }
        return min(max(index, 0), pageCount - 1)
    }

    /// 用户输入的页码（1 起）→ 0 起索引。
    ///
    /// 接受前后空格与全角数字（中文输入法下很容易打出来）；
    /// 越界不夹取，返回 nil —— 用户输入 999 就是想知道「没有这一页」，
    /// 静默跳到最后一页会让人以为文件少了几页。
    public static func index(fromUserInput raw: String, pageCount: Int) -> Int? {
        guard pageCount > 0 else { return nil }
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        let digits = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !digits.isEmpty, digits.allSatisfy(\.isNumber), let page = Int(digits) else { return nil }
        guard page >= 1, page <= pageCount else { return nil }
        return page - 1
    }
}
