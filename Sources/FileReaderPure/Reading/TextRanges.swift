import Foundation

/// 选中范围（U2）：长按取词 / 取句。
///
/// 为什么在纯逻辑层做：`CTLineGetStringIndexForPosition` 只能给出一个字符位置，
/// 「这一句从哪到哪」是语言层规则（中文句号、英文句点、引号归属、段落换行），
/// 放在这里就能脱离 CoreText 单测，UI 层只负责把坐标换成字符位置。
public enum SentenceRange {

    /// 单句上限。超长句（整段无标点）按上限截断，避免选中后弹层里出现半屏字。
    public static let maxLength = 240

    private static let terminators: Set<Character> = [
        "。", "！", "？", "；", "…", ".", "!", "?", ";", "\n", "\r"
    ]

    /// 句末的收尾符号归前一句：`他说：「走。」` 里的 `」` 属于这句话。
    private static let closingMarks: Set<Character> = [
        "”", "」", "』", "）", ")", "】", "》", "’", "'", "\""
    ]

    /// 返回位置 `location` 落在的那一句（UTF-16 偏移，可直接喂给 `NSAttributedString`）。
    public static func expand(in text: String, around location: Int) -> NSRange {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return NSRange(location: 0, length: 0) }

        var index = min(max(location, 0), length - 1)
        // 点在行尾换行或缩进空白上：往前挪到最近的可见字符，否则会选出一段空白
        while index > 0, isBlank(ns.character(at: index)) { index -= 1 }

        var start = index
        while start > 0 {
            let previous = character(ns.character(at: start - 1))
            if terminators.contains(previous) { break }
            start -= 1
        }

        var end = index
        while end < length {
            let current = character(ns.character(at: end))
            end += 1
            if terminators.contains(current) { break }
        }
        // 句末引号 / 括号跟这一句走
        while end < length, closingMarks.contains(character(ns.character(at: end))) {
            end += 1
        }

        while start < end, isBlank(ns.character(at: start)) { start += 1 }
        while end > start, isBlank(ns.character(at: end - 1)) { end -= 1 }

        guard end > start else { return NSRange(location: start, length: 0) }
        if end - start > maxLength { end = start + maxLength }
        return NSRange(location: start, length: end - start)
    }
}

/// 段落范围：画线仍然以「段」为单位（与 v3.1.1 的画线粒度一致），
/// 长按选句后点「画线」就把这一句所在的整段标上。
public enum ParagraphRange {

    public static func expand(in text: String, around location: Int) -> NSRange {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return NSRange(location: 0, length: 0) }

        let index = min(max(location, 0), length - 1)

        var start = index
        while start > 0 {
            let previous = ns.character(at: start - 1)
            if previous == 10 || previous == 13 { break }
            start -= 1
        }

        var end = index
        while end < length {
            let current = ns.character(at: end)
            if current == 10 || current == 13 { break }
            end += 1
        }

        while start < end, isBlankCharacter(ns.character(at: start)) { start += 1 }
        while end > start, isBlankCharacter(ns.character(at: end - 1)) { end -= 1 }

        return NSRange(location: start, length: max(end - start, 0))
    }
}

// MARK: - 共用小工具

private func character(_ unit: unichar) -> Character {
    guard let scalar = UnicodeScalar(UInt32(unit)) else { return "\0" }
    return Character(scalar)
}

private func isBlank(_ unit: unichar) -> Bool {
    isBlankCharacter(unit)
}
private func isBlankCharacter(_ unit: unichar) -> Bool {
    guard let scalar = UnicodeScalar(UInt32(unit)) else { return false }
    return CharacterSet.whitespacesAndNewlines.contains(scalar)
}
