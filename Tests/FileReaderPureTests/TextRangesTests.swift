import Testing
import Foundation
@testable import FileReaderPure

/// U2：长按取句 / 取段的边界规则（UI 层只负责把坐标换成字符位置）。
@Suite("选中范围")
struct TextRangesTests {

    @Test("点在句子中间取整句，含句末标点")
    func sentenceAroundMiddle() {
        let text = "第一句话。第二句话！第三句？"
        let ns = text as NSString
        let hit = ns.range(of: "二").location
        let range = SentenceRange.expand(in: text, around: hit)
        #expect(ns.substring(with: range) == "第二句话！")
    }

    @Test("点在句末标点上仍归这一句")
    func sentenceOnTerminator() {
        let text = "甲乙丙。丁戊己。"
        let ns = text as NSString
        let hit = ns.range(of: "。").location
        let range = SentenceRange.expand(in: text, around: hit)
        #expect(ns.substring(with: range) == "甲乙丙。")
    }

    @Test("句末引号跟这一句走")
    func sentenceIncludesClosingQuote() {
        let text = "他说：「走。」然后走了。"
        let ns = text as NSString
        let hit = ns.range(of: "走").location
        let range = SentenceRange.expand(in: text, around: hit)
        #expect(ns.substring(with: range) == "他说：「走。」")
    }

    @Test("没有句末标点时停在段落换行处")
    func sentenceStopsAtNewline() {
        let text = "第一段没有标点\n第二段"
        let ns = text as NSString
        let hit = ns.range(of: "没").location
        let range = SentenceRange.expand(in: text, around: hit)
        #expect(ns.substring(with: range) == "第一段没有标点")
    }

    @Test("超长无标点句按上限截断")
    func sentenceIsCapped() {
        let text = String(repeating: "字", count: SentenceRange.maxLength + 50)
        let range = SentenceRange.expand(in: text, around: 0)
        #expect(range.length == SentenceRange.maxLength)
    }

    @Test("空文本返回空范围，不越界")
    func emptyTextIsSafe() {
        let range = SentenceRange.expand(in: "", around: 0)
        #expect(range.length == 0)
    }

    @Test("越界位置被夹到最后一个字符")
    func outOfRangeLocationIsClamped() {
        let text = "只有一句。"
        let ns = text as NSString
        let range = SentenceRange.expand(in: text, around: 9999)
        #expect(ns.substring(with: range) == "只有一句。")
    }

    @Test("段落范围跨多句、去掉首尾空白")
    func paragraphRangeCoversWholeParagraph() {
        let text = "  第一句。第二句。\n下一段"
        let ns = text as NSString
        let hit = ns.range(of: "第二句").location
        let range = ParagraphRange.expand(in: text, around: hit)
        #expect(ns.substring(with: range) == "第一句。第二句。")
    }

    @Test("段落范围在首段和末段都不会越界")
    func paragraphRangeAtEdges() {
        let text = "甲\n乙"
        let ns = text as NSString
        #expect(ns.substring(with: ParagraphRange.expand(in: text, around: 0)) == "甲")
        let last = ns.length - 1
        #expect(ns.substring(with: ParagraphRange.expand(in: text, around: last)) == "乙")
    }
}
