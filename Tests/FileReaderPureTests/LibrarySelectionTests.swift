import XCTest
@testable import FileReaderPure

final class LibrarySelectionTests: XCTestCase {

    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/lib/\(name)") }

    func testToggleAddsAndRemoves() {
        var selection = LibrarySelection()
        selection.toggle(url("a.pdf"))
        XCTAssertTrue(selection.contains(url("a.pdf")))
        XCTAssertEqual(selection.count, 1)

        selection.toggle(url("a.pdf"))
        XCTAssertFalse(selection.contains(url("a.pdf")))
        XCTAssertTrue(selection.isEmpty)
    }

    func testSetSelectedExplicitly() {
        var selection = LibrarySelection()
        selection.set(url("a.pdf"), selected: true)
        selection.set(url("a.pdf"), selected: true)
        XCTAssertEqual(selection.count, 1, "重复选中不应重复计数")

        selection.set(url("a.pdf"), selected: false)
        XCTAssertTrue(selection.isEmpty)
    }

    func testSpanIsDirectionAgnostic() {
        XCTAssertEqual(LibrarySelection.span(2, 5), 2...5)
        XCTAssertEqual(LibrarySelection.span(5, 2), 2...5)
        XCTAssertEqual(LibrarySelection.span(3, 3), 3...3)
    }

    func testRetainOnlyDropsGoneItems() {
        var selection = LibrarySelection(ids: [url("a.pdf"), url("b.pdf")])
        selection.retainOnly([url("a.pdf"), url("c.pdf")])
        XCTAssertEqual(selection.ids, [url("a.pdf")])
    }

    func testContainsAll() {
        var selection = LibrarySelection()
        XCTAssertFalse(selection.containsAll([]), "空目录不算全选")

        selection.select([url("a.pdf"), url("b.pdf")])
        XCTAssertTrue(selection.containsAll([url("a.pdf"), url("b.pdf")]))
        XCTAssertFalse(selection.containsAll([url("a.pdf"), url("c.pdf")]))
    }

    func testClear() {
        var selection = LibrarySelection(ids: [url("a.pdf")])
        selection.clear()
        XCTAssertTrue(selection.isEmpty)
    }
}
