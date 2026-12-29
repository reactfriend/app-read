import Foundation

/// 一句话（朗读的最小单位）。`range` 是相对**整篇文本**的 UTF-16 范围，
/// 视图据此在页面上高亮「正在读哪一句」。
public struct SpeechChunk: Equatable, Sendable {

    public let range: NSRange
    public let text: String

    public init(range: NSRange, text: String) {
        self.range = range
        self.text = text
    }

    /// 这句话和某个页范围有没有交集：用来判断「该不该翻页 / 该不该在本页画高亮」。
    public func intersects(_ other: NSRange) -> Bool {
        guard range.length > 0, other.length > 0 else { return false }
        return NSIntersectionRange(range, other).length > 0
    }
}

/// 朗读切句（T8）。
///
/// 为什么不用 `NSString.enumerateSubstrings(.bySentences)`：它在 Linux 的
/// swift-corelibs-foundation 上行为不一致，而这一层必须在 Windows / Linux 上可单测。
/// 这里只认显式标点，规则可以逐条写成用例。
///
/// 切法：
/// - 句末标点（。！？；… ! ? ; 换行）断句，紧跟在后面的引号 / 括号归前句；
/// - 一句超过 `maxLength` 时，退到最近的逗号 / 顿号断（软断点），
///   再不行就硬切——但一定落在完整的字符（不劈开 emoji / 代理对）上；
/// - 空行、纯空白不成句。
public enum SpeechPlan {

    /// 句末标点：见到就断。（。！？；… ! ? ; 换行）
    /// 句内软标点：超长句退到这里断。（，、：空格 与右引号/括号）
    /// 紧跟句末标点仍算前一句的字符：右引号 / 右括号 / 连续标点。
    /// 三组字符都在 `sentenceEndCodes` / `softBreakCodes` / `trailingCodes` 里以
    /// UTF-16 单元声明——整篇扫描时不必为每个字造 `Character`；中文标点全在 BMP 内，
    /// unichar 比较与 `Character` 比较等价。

    public static let defaultMaxLength = 90

    /// 从 `start` 起按句切分，最多切 `limit` 句（防止一本书 3 万句一次全建出来）。
    public static func chunks(
        in text: String,
        from start: Int = 0,
        maxLength: Int = defaultMaxLength,
        limit: Int = 400
    ) -> [SpeechChunk] {
        let source = text as NSString
        let total = source.length
        guard total > 0, limit > 0 else { return [] }

        var cursor = clampToCharacterBoundary(max(min(start, total), 0), in: source)
        var result: [SpeechChunk] = []
        let hardLimit = max(maxLength, 8)

        while cursor < total, result.count < limit {
            // 跳过句首空白 / 空行：空白不成句，也不该让高亮停在空处
            while cursor < total, isSkippable(source.character(at: cursor)) {
                cursor += 1
            }
            guard cursor < total else { break }

            let chunkStart = cursor
            var lastSoftBreak: Int?
            var emitted = false

            while cursor < total, cursor - chunkStart < hardLimit {
                let char = source.character(at: cursor)
                if isSentenceEnd(char) {
                    cursor += 1
                    // 收尾：句末标点后的引号、括号、连续标点都归这一句
                    while cursor < total, isTrailingAttachment(source.character(at: cursor)) {
                        cursor += 1
                    }
                    emitted = true
                    break
                }
                if isSoftBreak(char), cursor > chunkStart {
                    lastSoftBreak = cursor
                }
                cursor += 1
            }

            var end = cursor
            if !emitted {
                // 没有句末标点：优先在最近的软断点收，其次硬切（但落在完整字符上）
                if let soft = lastSoftBreak, soft - chunkStart >= hardLimit / 2 {
                    end = soft + 1
                } else {
                    end = clampToCharacterBoundary(end, in: source)
                }
                if end <= chunkStart { end = min(chunkStart + 1, total) }
            }
            cursor = max(end, chunkStart + 1)

            let raw = source.substring(with: NSRange(location: chunkStart, length: cursor - chunkStart))
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // 范围按 trim 之后重算，避免高亮多覆盖一整行空白
            let leading = raw.prefix(while: { $0.isWhitespace }).utf16.count
            let trailing = raw.reversed().prefix(while: { $0.isWhitespace }).count
            let location = chunkStart + leading
            let length = max((cursor - chunkStart) - leading - trailing, 0)
            guard length > 0 else { continue }

            result.append(
                SpeechChunk(range: NSRange(location: location, length: length), text: trimmed)
            )
        }
        return result
    }

    /// 某个字符位置落在哪一句上（点「从这里开始读」时用）。
    public static func chunkIndex(at location: Int, in chunks: [SpeechChunk]) -> Int? {
        guard !chunks.isEmpty else { return nil }
        for (index, chunk) in chunks.enumerated() {
            let upper = chunk.range.location + chunk.range.length
            if location < upper { return index }
        }
        return chunks.count - 1
    }

    // MARK: - 字符判断

    static func isSkippable(_ code: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(code) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    static func isSentenceEnd(_ code: unichar) -> Bool {
        sentenceEndCodes.contains(code)
    }

    static func isSoftBreak(_ code: unichar) -> Bool {
        softBreakCodes.contains(code)
    }

    static func isTrailingAttachment(_ code: unichar) -> Bool {
        trailingCodes.contains(code)
    }

    /// 这三个集合都用 UTF-16 单元比较：整篇扫描时不必为每个字造 `Character`，
    /// 中文标点全在 BMP 内，unichar 比较与 `Character` 比较等价。
    private static let sentenceEndCodes: Set<unichar> = Set("。！？；…!?;\n\r".utf16)
    private static let softBreakCodes: Set<unichar> = Set("，,、：: 　）」「』”".utf16)
    private static let trailingCodes: Set<unichar> = Set("”』」）》。！？…!?".utf16)

    /// 不劈开 emoji / 组合字符：位置落在字符中间时往前退到字符开头。
    static func clampToCharacterBoundary(_ location: Int, in source: NSString) -> Int {
        guard location > 0, location < source.length else {
            return max(min(location, source.length), 0)
        }
        let sequence = source.rangeOfComposedCharacterSequence(at: location)
        return min(sequence.location, source.length)
    }
}
