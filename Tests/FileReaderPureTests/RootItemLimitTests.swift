import XCTest
@testable import FileReaderPure

final class RootItemLimitTests: XCTestCase {

    func testAddsUntilExactlyLimit() {
        XCTAssertNil(ImportLimits.validateRootItems(existing: 29, adding: 1))
        XCTAssertNil(ImportLimits.validateRootItems(existing: 0, adding: 30))
    }

    func testExceedingLimitIsRejected() {
        let violation = ImportLimits.validateRootItems(existing: 30, adding: 1)
        XCTAssertEqual(violation, .rootTooFull(existing: 30, adding: 1, limit: 30))
    }

    func testReplaceOnlyAddsNoItems() {
        // 替换不增加项数：existing 30 + adding 0 不拦
        XCTAssertNil(ImportLimits.validateRootItems(existing: 30, adding: 0))
    }

    func testMessageMentionsRoom() {
        let message = ImportLimits.validateRootItems(existing: 28, adding: 5)?.message ?? ""
        XCTAssertTrue(message.contains("最多 30 项"))
        XCTAssertTrue(message.contains("还能放 2 项"))
        XCTAssertTrue(message.contains("归档"))
    }
}
