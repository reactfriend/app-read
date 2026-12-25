import XCTest
@testable import FileReaderPure

/// 画线存储与段落切分的用例。
///
/// 这些用例锁的是「改字号后画线还指在同一段字上」这条体验承诺：
/// 存的是字符区间，分页怎么变都不影响。
final class HighlightStoreTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("highlights-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> HighlightStore {
        HighlightStore(indexURL: directory.appendingPathComponent("highlights.json"))
    }

    // MARK: - 存储

    func testToggleAddsThenRemoves() {
        let store = makeStore()
        let key = "书.txt"
        let paragraph = NSRange(location: 10, length: 20)

        XCTAssertTrue(store.toggle(paragraph, for: key))
        XCTAssertEqual(store.ranges(for: key), [paragraph])

        XCTAssertFalse(store.toggle(paragraph, for: key))
        XCTAssertTrue(store.ranges(for: key).isEmpty)
    }

    func testPartiallyOverlappingSpanIsReplacedNotDuplicated() {
        let store = makeStore()
        let key = "书.txt"
        store.add(NSRange(location: 0, length: 40), for: key)
        store.add(NSRange(location: 30, length: 40), for: key)

        XCTAssertEqual(store.ranges(for: key), [NSRange(location: 30, length: 40)])
    }

    func testSpansPersistAcrossInstances() {
        let key = "书.txt"
        makeStore().add(NSRange(location: 5, length: 7), for: key)

        let reopened = makeStore()
        XCTAssertEqual(reopened.ranges(for: key), [NSRange(location: 5, length: 7)])
    }

    func testSpansAreSortedByLocation() {
        let store = makeStore()
        let key = "书.txt"
        store.add(NSRange(location: 100, length: 4), for: key)
        store.add(NSRange(location: 10, length: 4), for: key)

        XCTAssertEqual(store.spans(for: key).map(\.location), [10, 100])
    }

    func testCapRejectsExtraSpans() {
        let store = makeStore()
        let key = "书.txt"
        for index in 0..<(HighlightStore.maxSpansPerFile + 5) {
            store.add(NSRange(location: index * 10, length: 4), for: key)
        }
        XCTAssertEqual(store.spans(for: key).count, HighlightStore.maxSpansPerFile)
    }

    func testRekeyFollowsRename() {
        let store = makeStore()
        store.add(NSRange(location: 1, length: 2), for: "旧名.txt")
        store.rekey(from: "旧名.txt", to: "新名.txt")

        XCTAssertTrue(store.ranges(for: "旧名.txt").isEmpty)
        XCTAssertEqual(store.ranges(for: "新名.txt"), [NSRange(location: 1, length: 2)])
    }

    func testRemoveUnderDropsFolderContents() {
        let store = makeStore()
        store.add(NSRange(location: 1, length: 2), for: "资料/子/a.txt")
        store.add(NSRange(location: 3, length: 4), for: "另一本.txt")
        store.remove(under: "资料")

        XCTAssertTrue(store.ranges(for: "资料/子/a.txt").isEmpty)
        XCTAssertEqual(store.ranges(for: "另一本.txt"), [NSRange(location: 3, length: 4)])
    }

    func testHasSpanIntersectingPage() {
        let store = makeStore()
        let key = "书.txt"
        store.add(NSRange(location: 50, length: 10), for: key)

        XCTAssertTrue(store.hasSpan(intersecting: NSRange(location: 0, length: 60), for: key))
        XCTAssertFalse(store.hasSpan(intersecting: NSRange(location: 0, length: 50), for: key))
    }

    // MARK: - 段落切分

    func testParagraphRangesSkipBlankLines() throws {
        let text = "第 1 段\n\n第 2 段\r\n  \n第 3 段"
        let ranges = TextParagraphs.ranges(in: text)

        let bodies = ranges.map { (text as NSString).substring(with: $0) }
        XCTAssertEqual(bodies, ["第 1 段", "第 2 段", "第 3 段"])
    }

    func testParagraphRangesUseUTF16Offsets() {
        let text = "😀 表情段\n第二段"
        let ranges = TextParagraphs.ranges(in: text)
        let ns = text as NSString

        XCTAssertEqual(ranges.count, 2)
        // 首段含一个 4 字节 emoji：按 UTF-16 是 2 个单元 + 「 表情段」4 个 = 6
        XCTAssertEqual(ranges[0], NSRange(location: 0, length: 6))
        XCTAssertEqual(ns.substring(with: ranges[1]), "第二段")
    }

    func testIntersectionsPickOverlappingSpans() {
        let spans = [NSRange(location: 0, length: 10), NSRange(location: 20, length: 5)]
        let hit = TextParagraphs.intersections(of: NSRange(location: 8, length: 4), in: spans)
        XCTAssertEqual(hit, [NSRange(location: 0, length: 10)])
    }
}
