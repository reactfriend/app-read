import XCTest
@testable import FileReaderPure

/// 书签是「页码 → 相对键」的旁挂表，边界与改名/删除的搬家规则必须钉死：
/// 一旦搬错，用户会发现「改个名书签全没了」，而这在手工点测里很难复现。
final class BookmarkStoreTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("bookmarks-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var indexURL: URL { folder.appendingPathComponent("bookmarks.json") }

    func testToggleAddsThenRemovesSamePage() {
        let store = BookmarkStore(indexURL: indexURL)
        XCTAssertTrue(store.toggle(page: 3, for: "报告/年报.pdf"))
        XCTAssertEqual(store.pages(for: "报告/年报.pdf"), [3])
        XCTAssertTrue(store.hasBookmarks(for: "报告/年报.pdf"))

        XCTAssertFalse(store.toggle(page: 3, for: "报告/年报.pdf"))
        XCTAssertEqual(store.pages(for: "报告/年报.pdf"), [])
        XCTAssertFalse(store.hasBookmarks(for: "报告/年报.pdf"))
    }

    func testPagesStayAscendingWithoutDuplicates() {
        let store = BookmarkStore(indexURL: indexURL)
        store.add(page: 9, for: "a.pdf")
        store.add(page: 2, for: "a.pdf")
        store.add(page: 9, for: "a.pdf")
        XCTAssertEqual(store.pages(for: "a.pdf"), [2, 9])
    }

    func testEmptyKeyNeverPersists() {
        let store = BookmarkStore(indexURL: indexURL)
        store.add(page: 0, for: "")
        XCTAssertEqual(store.pages(for: ""), [])
        XCTAssertFalse(store.isBookmarked(page: 0, for: ""))
    }

    func testSurvivesRelaunch() {
        let writer = BookmarkStore(indexURL: indexURL)
        writer.add(page: 5, for: "书.epub")
        writer.add(page: 1, for: "书.epub")

        let reader = BookmarkStore(indexURL: indexURL)
        XCTAssertEqual(reader.pages(for: "书.epub"), [1, 5])
    }

    func testRenameCarriesBookmarksAndSubtree() {
        let store = BookmarkStore(indexURL: indexURL)
        store.add(page: 1, for: "资料/笔记.pdf")
        store.add(page: 7, for: "资料/年报.pdf")

        // 改的是文件夹名：整棵子树一起搬
        store.rekey(from: "资料", to: "归档")
        XCTAssertEqual(store.pages(for: "归档/笔记.pdf"), [1])
        XCTAssertEqual(store.pages(for: "归档/年报.pdf"), [7])
        XCTAssertEqual(store.pages(for: "资料/笔记.pdf"), [])
    }

    func testRemoveUnderDropsWholeSubtree() {
        let store = BookmarkStore(indexURL: indexURL)
        store.add(page: 1, for: "资料/笔记.pdf")
        store.add(page: 2, for: "其它.pdf")

        store.remove(under: "资料")
        XCTAssertEqual(store.pages(for: "资料/笔记.pdf"), [])
        XCTAssertEqual(store.pages(for: "其它.pdf"), [2])
    }

    func testCorruptFileFallsBackToEmpty() throws {
        try Data("not json".utf8).write(to: indexURL)
        let store = BookmarkStore(indexURL: indexURL)
        XCTAssertEqual(store.pages(for: "a.pdf"), [])
        // 坏文件不影响后续写入
        store.add(page: 4, for: "a.pdf")
        XCTAssertEqual(BookmarkStore(indexURL: indexURL).pages(for: "a.pdf"), [4])
    }
}
