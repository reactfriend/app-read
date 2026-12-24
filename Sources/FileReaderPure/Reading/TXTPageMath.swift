import Foundation

/// TXT 分页（文档 §9：TXT 用分页阅读，不是一整条长滚动）。
///
/// 规则只有一条，但必须两侧严格执行，否则翻页会跳字或重字：
/// **每一页都从自己的第一个字符独立排版**。所以这里是「逐页取剩余文本再量」，
/// 而不是一次量全文再把结果切段——后者会在页边界处把一行劈开，
/// 而渲染侧是从页首重新排的，两边排版不一致。
///
/// 纯逻辑、不带 CoreText：字节与文案在这里算，量高度由 Core 层用真字体完成（`TextPaginator`）。
public enum TXTPageMath {

    /// 由页边界算出每页的字符范围。参数是「每页可见字符数」，顺序即页码顺序。
    ///
    /// - 空文本给出唯一一页（长度 0），视图据此仍能显示一张空白纸，而不是「没有页」。
    /// - 计数里出现 0 或负数视为量错（页高太小），直接截断，避免死循环。
    public static func ranges(pageLengths: [Int]) -> [NSRange] {
        var ranges: [NSRange] = []
        var location = 0
        for length in pageLengths where length > 0 {
            ranges.append(NSRange(location: location, length: length))
            location += length
        }
        if ranges.isEmpty { ranges = [NSRange(location: 0, length: 0)] }
        return ranges
    }

    /// 字符下标 → 页码。越界夹到首/尾页，供「搜索命中」「书签」这类只给位置的地方换算。
    public static func pageIndex(forLocation location: Int, in ranges: [NSRange]) -> Int {
        guard !ranges.isEmpty else { return 0 }
        for (index, range) in ranges.enumerated() {
            if location < range.location + range.length { return index }
        }
        return ranges.count - 1
    }
}
