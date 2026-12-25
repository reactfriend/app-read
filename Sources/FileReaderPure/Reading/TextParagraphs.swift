import Foundation

/// 段落切分（供「画线」按段落取范围用）。
///
/// 只做一件事：把整篇文本按换行切成段，给出每段在 `NSString` 坐标下的范围。
/// 为什么要下沉到纯层：
/// - 断句规则（连续空行只算一个分隔、首尾空白行不算段、`\r\n` 与 `\r` 都算换行）
///   要能用单测锁死，而不是在视图里随手 `components(separatedBy:)`；
/// - 画线存的是字符范围而不是页码——改字号后页边界会变，字符范围不会。
public enum TextParagraphs {

    /// 每段的范围（`UTF-16` 偏移，与 `NSAttributedString` 的 `NSRange` 同一坐标系）。
    /// 空段落（只有空白字符）不返回，避免出现「点了没反应」的隐形热区。
    public static func ranges(in text: String) -> [NSRange] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString

        var result: [NSRange] = []
        var cursor = 0
        while cursor < ns.length {
            var lineStart = 0
            var lineEnd = 0
            var contentEnd = 0
            ns.getLineStart(
                &lineStart,
                end: &lineEnd,
                contentsEnd: &contentEnd,
                for: NSRange(location: cursor, length: 0)
            )
            let length = max(contentEnd - lineStart, 0)
            if length > 0 {
                let candidate = NSRange(location: lineStart, length: length)
                // 纯空白行（缩进、制表符）不单列成段
                let body = ns.substring(with: candidate)
                if body.trimmingCharacters(in: .whitespaces).isEmpty == false {
                    result.append(candidate)
                }
            }
            if lineEnd <= cursor { break }
            cursor = lineEnd
        }
        return result
    }

    /// 点中某段时，返回与它相交的已存区间（画线按「段」存，但历史数据可能跨段）。
    public static func intersections(of span: NSRange, in spans: [NSRange]) -> [NSRange] {
        spans.filter { NSIntersectionRange($0, span).length > 0 }
    }

    /// 一页的首句摘要（目录用）：去掉换行与多余空白，超长截断加省略号。
    ///
    /// 目录面板不显示页码转义或富文本，只给人一眼看出「这页讲什么」。
    public static func preview(in text: String, range: NSRange, limit: Int = 28) -> String {
        guard !text.isEmpty, range.length > 0, limit > 0 else { return "" }
        let ns = text as NSString
        let safe = NSIntersectionRange(range, NSRange(location: 0, length: ns.length))
        guard safe.length > 0 else { return "" }

        let raw = ns.substring(with: safe)
        let flattened = raw
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{3000}" })
            .joined(separator: " ")
        guard flattened.isEmpty == false else { return "" }
        if flattened.count <= limit { return flattened }
        return String(flattened.prefix(limit)) + "…"
    }
}
