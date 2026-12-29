import Testing
import Foundation
@testable import FileReaderPure

/// 统一阅读锚点（`docs/技术选型与竞品对照.md` T1）。纯逻辑，Windows 上实测。
struct ReadingAnchorTests {

    private let locatorJSON = """
    {"href":"/OEBPS/chapter2.xhtml","locations":{"progression":0.42,"totalProgression":0.17}}
    """

    // MARK: - 文本

    @Test func textAnchorKeepsCharOffset() throws {
        let anchor = try #require(ReadingAnchor.text(charOffset: 1234, progression: 0.25, context: "  某段  \n文字 "))
        #expect(anchor.engine == .text)
        #expect(anchor.charOffset == 1234)
        #expect(anchor.hasPrecisePosition)
        #expect(anchor.context == "某段   文字")   // 换行压成空格、去首尾空白
        #expect(anchor.percentText == "25%")
    }

    @Test func textAnchorRejectsNegativeOffset() {
        #expect(ReadingAnchor.text(charOffset: -1, progression: 0.1) == nil)
    }

    @Test func contextIsTruncated() throws {
        let long = String(repeating: "句", count: 200)
        let anchor = try #require(ReadingAnchor.text(charOffset: 0, progression: 0, context: long))
        #expect(anchor.context?.count == ReadingAnchor.maxContextLength)
    }

    // MARK: - PDF

    @Test func pdfAnchorComputesProgression() throws {
        let anchor = try #require(ReadingAnchor.pdf(page: 9, pageCount: 20))
        #expect(anchor.page == 9)
        #expect(anchor.pageCount == 20)
        #expect(abs(anchor.progression - 0.5) < 0.0001)
        #expect(anchor.hasPrecisePosition)
    }

    @Test func pdfAnchorWithoutPageCountKeepsPage() throws {
        let anchor = try #require(ReadingAnchor.pdf(page: 3, pageCount: 0))
        #expect(anchor.page == 3)
        #expect(anchor.pageCount == 4)   // 收敛成「至少到这一页」，避免除以 0
        #expect(anchor.progression == 0)
    }

    @Test func rejectsMalformedPayloads() {
        #expect(ReadingAnchor(engine: .pdf, payload: "p:3", progression: 0.1) == nil)
        #expect(ReadingAnchor(engine: .pdf, payload: "p:5:3", progression: 0.1) == nil)   // 页码越界
        #expect(ReadingAnchor(engine: .text, payload: "x:1", progression: 0.1) == nil)
        #expect(ReadingAnchor(engine: .epub, payload: "{broken", progression: 0.1) == nil)
    }

    // MARK: - EPUB

    @Test func epubAnchorKeepsLocator() throws {
        let anchor = try #require(ReadingAnchor.epub(locatorJSON: locatorJSON, totalProgression: 0.17))
        #expect(anchor.epubLocatorJSON == locatorJSON)
        #expect(anchor.progression == 0.17)
        #expect(anchor.hasPrecisePosition)
    }

    @Test func epubBadJSONFallsBackToProgression() throws {
        let anchor = try #require(ReadingAnchor.epub(locatorJSON: "not json", totalProgression: 0.4))
        #expect(anchor.epubLocatorJSON == nil)
        #expect(anchor.progression == 0.4)
        #expect(!anchor.hasPrecisePosition)
    }

    // MARK: - 迁移与兜底

    @Test func legacyFromPageIndex() throws {
        let anchor = try #require(ReadingAnchor.legacy(engine: .text, pageIndex: 4, pageCount: 10))
        #expect(anchor.charOffset == nil)
        #expect(abs(anchor.progression - 0.5) < 0.0001)
        #expect(!anchor.hasPrecisePosition)
    }

    @Test func legacyWithoutPagesKeepsZero() throws {
        let anchor = try #require(ReadingAnchor.legacy(engine: .pdf, pageIndex: nil, pageCount: nil))
        #expect(anchor.progression == 0)
        #expect(anchor.isAtStart)
    }

    @Test func legacyClampsOutOfRangePage() throws {
        let anchor = try #require(ReadingAnchor.legacy(engine: .text, pageIndex: 99, pageCount: 10))
        #expect(anchor.progression == 1)
    }

    // MARK: - 序列化

    @Test func jsonRoundTrip() throws {
        let anchor = try #require(ReadingAnchor.pdf(page: 2, pageCount: 8, context: "上下文"))
        let json = try #require(anchor.jsonString)
        let decoded = try #require(ReadingAnchor.decode(json))
        #expect(decoded == anchor)
    }

    @Test func decodingRejectsGarbageAndOversize() {
        #expect(ReadingAnchor.decode(nil) == nil)
        #expect(ReadingAnchor.decode("{oops") == nil)
        #expect(ReadingAnchor.decode(String(repeating: "x", count: ReadingAnchor.maxJSONBytes + 1)) == nil)
    }

    @Test func oversizedPayloadRejected() {
        let huge = String(repeating: "x", count: ReadingAnchor.maxPayloadBytes + 1)
        #expect(ReadingAnchor(engine: .text, payload: "c:1", progression: 0.1, context: huge) != nil)  // 上下文会被截断
        #expect(ReadingAnchor(engine: .epub, payload: huge, progression: 0.1) == nil)
    }
}
