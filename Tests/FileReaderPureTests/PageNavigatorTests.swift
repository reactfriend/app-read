import XCTest
@testable import FileReaderPure

/// 页码胶囊与跳页的边界（B20）：`ceil`/夹取口径写死在这里，
/// 以后改「越界跳最后一页」这种行为会立刻红。
final class PageNavigatorTests: XCTestCase {

    func testLabelUsesOneBasedCurrentPage() {
        XCTAssertEqual(PageNavigator.label(currentIndex: 0, pageCount: 12), "1 / 12")
        XCTAssertEqual(PageNavigator.label(currentIndex: 11, pageCount: 12), "12 / 12")
    }

    func testLabelIsEmptyBeforeDocumentLoads() {
        XCTAssertEqual(PageNavigator.label(currentIndex: 0, pageCount: 0), "")
    }

    func testClampKeepsIndexInsideDocument() {
        XCTAssertEqual(PageNavigator.clamp(-5, pageCount: 12), 0)
        XCTAssertEqual(PageNavigator.clamp(99, pageCount: 12), 11)
        XCTAssertEqual(PageNavigator.clamp(3, pageCount: 12), 3)
        XCTAssertEqual(PageNavigator.clamp(3, pageCount: 0), 0)
    }

    func testUserInputAcceptsNormalAndFullWidthDigits() {
        XCTAssertEqual(PageNavigator.index(fromUserInput: "3", pageCount: 12), 2)
        XCTAssertEqual(PageNavigator.index(fromUserInput: " 7 ", pageCount: 12), 6)
        // 中文输入法下很容易打出全角数字
        XCTAssertEqual(PageNavigator.index(fromUserInput: "１２", pageCount: 12), 11)
    }

    func testUserInputRejectsOutOfRangeAndGarbage() {
        XCTAssertNil(PageNavigator.index(fromUserInput: "0", pageCount: 12))
        XCTAssertNil(PageNavigator.index(fromUserInput: "13", pageCount: 12))
        XCTAssertNil(PageNavigator.index(fromUserInput: "", pageCount: 12))
        XCTAssertNil(PageNavigator.index(fromUserInput: "第三页", pageCount: 12))
        XCTAssertNil(PageNavigator.index(fromUserInput: "-2", pageCount: 12))
        XCTAssertNil(PageNavigator.index(fromUserInput: "3", pageCount: 0))
    }
}
