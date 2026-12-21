import XCTest
@testable import FileReaderPure

final class LibrarySearchTests: XCTestCase {

    private let root = URL(fileURLWithPath: "/lib")

    private func candidate(_ name: String, isDirectory: Bool = false) -> SearchCandidate {
        SearchCandidate(
            url: root.appendingPathComponent(name),
            name: name,
            isDirectory: isDirectory
        )
    }

    func testEmptyQueryReturnsNoHits() {
        let hits = LibrarySearch.search("   ", in: [candidate("年报.pdf")], rootURL: root)
        XCTAssertTrue(hits.isEmpty)
    }

    func testFileNameMatchIsCaseAndDiacriticInsensitive() {
        let hits = LibrarySearch.search("annu", in: [candidate("Annual Report.pdf")], rootURL: root)
        XCTAssertEqual(hits.count, 1)
        XCTAssertTrue(hits[0].matchedInName)
        XCTAssertNil(hits[0].snippet)

        let accented = LibrarySearch.search("resume", in: [candidate("Résumé.docx")], rootURL: root)
        XCTAssertEqual(accented.count, 1)
    }

    func testFileNameHitWinsOverContentAndSkipsReading() {
        var readCount = 0
        let hits = LibrarySearch.search(
            "报告",
            in: [candidate("报告.pdf")],
            rootURL: root,
            content: { _ in
                readCount += 1
                return "正文里也有报告两个字"
            }
        )
        XCTAssertEqual(hits.count, 1)
        XCTAssertTrue(hits[0].matchedInName)
        XCTAssertEqual(readCount, 0, "文件名命中后不应再读内容")
    }

    func testContentMatchProducesSnippet() {
        let text = "第一章 总则\n\n     本年度报告     由董事会编制。"
        let hits = LibrarySearch.search(
            "董事会",
            in: [candidate("finance.txt")],
            rootURL: root,
            content: { _ in text }
        )
        XCTAssertEqual(hits.count, 1)
        XCTAssertFalse(hits[0].matchedInName)
        let snippet = try? XCTUnwrap(hits[0].snippet)
        XCTAssertEqual(snippet?.contains("\n"), false, "片段要压掉换行")
        XCTAssertEqual(snippet?.contains("董事会"), true)
    }

    func testFoldersAreNotSearchedByContent() {
        var readCount = 0
        let hits = LibrarySearch.search(
            "合同",
            in: [candidate("归档", isDirectory: true)],
            rootURL: root,
            content: { _ in
                readCount += 1
                return "合同正文"
            }
        )
        XCTAssertTrue(hits.isEmpty)
        XCTAssertEqual(readCount, 0)
    }

    func testContentNilSkipsFile() {
        let hits = LibrarySearch.search(
            "合同",
            in: [candidate("scan.pdf")],
            rootURL: root,
            content: { _ in nil }
        )
        XCTAssertTrue(hits.isEmpty)
    }

    func testLimitStopsScanning() {
        let many = (1...10).map { candidate("报告\($0).pdf") }
        let hits = LibrarySearch.search("报告", in: many, limit: 3, rootURL: root)
        XCTAssertEqual(hits.count, 3)
    }

    func testZeroLimitReturnsNothing() {
        let hits = LibrarySearch.search("报告", in: [candidate("报告.pdf")], limit: 0, rootURL: root)
        XCTAssertTrue(hits.isEmpty)
    }

    func testRelativePathUsesRoot() {
        let nested = SearchCandidate(
            url: root.appendingPathComponent("合同/2026/甲方.pdf"),
            name: "甲方.pdf",
            isDirectory: false
        )
        let hits = LibrarySearch.search("甲方", in: [nested], rootURL: root)
        XCTAssertEqual(hits.first?.relativePath, "合同/2026/甲方.pdf")
    }

    func testSnippetTrimsWithEllipsisAtEdges() {
        let filler = String(repeating: "字", count: 100)
        let text = filler + "关键词" + filler
        let snippet = LibrarySearch.snippet(in: text, query: "关键词", radius: 5)
        XCTAssertEqual(snippet, "…字字字字字关键词字字字字字…")
    }

    func testSnippetReturnsNilWhenMissing() {
        XCTAssertNil(LibrarySearch.snippet(in: "无关内容", query: "关键词"))
        XCTAssertNil(LibrarySearch.snippet(in: "无关内容", query: "  "))
    }
}
