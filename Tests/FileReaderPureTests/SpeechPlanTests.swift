import Testing
import Foundation
@testable import FileReaderPure

/// 朗读切句（T8 / `SpeechPlan`）：切错了会读破句、高亮错位。
struct SpeechPlanTests {

    @Test func splitsAtSentenceEnders() {
        let text = "第一句。第二句！第三句？"
        let chunks = SpeechPlan.chunks(in: text)
        #expect(chunks.map(\.text) == ["第一句。", "第二句！", "第三句？"])
        #expect(chunks.first?.range.location == 0)
    }

    @Test func rangesAreOffsetsInWholeText() {
        let text = "开头一段没有标点\n第二句在这里。"
        let chunks = SpeechPlan.chunks(in: text)
        let source = text as NSString
        for chunk in chunks {
            #expect(source.substring(with: chunk.range) == chunk.text)
        }
    }

    @Test func startsFromGivenOffset() {
        let text = "第一句。第二句。第三句。"
        let start = ("第一句。" as NSString).length
        let chunks = SpeechPlan.chunks(in: text, from: start)
        #expect(chunks.first?.text == "第二句。")
        #expect(chunks.count == 2)
    }

    @Test func closingQuoteBelongsToSentence() {
        let text = "他说：“这样挺好。”然后走了。"
        let chunks = SpeechPlan.chunks(in: text)
        #expect(chunks.first?.text.hasSuffix("”") == true)
        #expect(chunks.count == 2)
    }

    @Test func longSentenceBreaksAtSoftPunctuation() {
        let text = String(repeating: "很长的分句，", count: 30) + "。"
        let chunks = SpeechPlan.chunks(in: text, maxLength: 40)
        #expect(chunks.count > 1)
        // 每块都在软断点或句末收尾，不能把词劈在中间
        for chunk in chunks.dropLast() {
            #expect(chunk.text.hasSuffix("，") || chunk.text.count <= 40)
        }
    }

    @Test func hardCutNeverSplitsSurrogatePair() {
        // emoji 在 UTF-16 里占两个单元：硬切必须落在完整字符上
        let text = String(repeating: "😀", count: 60)
        let chunks = SpeechPlan.chunks(in: text, maxLength: 10)
        let source = text as NSString
        for chunk in chunks {
            let sequence = source.rangeOfComposedCharacterSequence(at: chunk.range.location)
            #expect(sequence.location == chunk.range.location)
            #expect(chunk.text.isEmpty == false)
        }
    }

    @Test func emptyAndBlankTextProducesNothing() {
        #expect(SpeechPlan.chunks(in: "").isEmpty)
        #expect(SpeechPlan.chunks(in: "  \n\n\t ").isEmpty)
    }

    @Test func limitStopsEarly() {
        let text = String(repeating: "一句话。", count: 50)
        #expect(SpeechPlan.chunks(in: text, limit: 5).count == 5)
    }

    @Test func outOfRangeStartIsClamped() {
        let text = "只有一句。"
        #expect(SpeechPlan.chunks(in: text, from: 99_999).isEmpty)
        #expect(SpeechPlan.chunks(in: text, from: -5).first?.text == "只有一句。")
    }

    @Test func chunkIndexFindsCoveringSentence() {
        let text = "第一句。第二句。第三句。"
        let chunks = SpeechPlan.chunks(in: text)
        #expect(SpeechPlan.chunkIndex(at: 0, in: chunks) == 0)
        #expect(SpeechPlan.chunkIndex(at: 5, in: chunks) == 1)
        #expect(SpeechPlan.chunkIndex(at: 9_999, in: chunks) == 2)
    }

    @Test func chunkIntersectsPageRange() {
        let chunk = SpeechChunk(range: NSRange(location: 10, length: 5), text: "abcde")
        #expect(chunk.intersects(NSRange(location: 0, length: 12)))
        #expect(!chunk.intersects(NSRange(location: 20, length: 5)))
        #expect(!chunk.intersects(NSRange(location: 0, length: 0)))
    }
}
