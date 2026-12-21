import XCTest
@testable import FileReaderPure

final class BatchNamingTests: XCTestCase {

    func testKeepsExtensionAndPadsNumber() {
        XCTAssertEqual(
            BatchNaming.proposedName(original: "照片.jpg", prefix: "旅行", index: 1, total: 12),
            "旅行-01.jpg"
        )
        XCTAssertEqual(
            BatchNaming.proposedName(original: "a.pdf", prefix: "卷", index: 10, total: 10),
            "卷-10.pdf"
        )
    }

    func testWidensNumberForLargeBatches() {
        XCTAssertEqual(
            BatchNaming.proposedName(original: "a.txt", prefix: "p", index: 100, total: 120),
            "p-100.txt"
        )
    }

    func testNameWithoutExtension() {
        XCTAssertEqual(
            BatchNaming.proposedName(original: "README", prefix: "文档", index: 2, total: 3),
            "文档-02"
        )
    }

    func testPlanAvoidsExistingNames() throws {
        let plan = try BatchNaming.plan(
            for: ["a.jpg", "b.jpg"],
            prefix: "照片",
            existing: ["照片-01.jpg", "keep.txt"]
        )
        XCTAssertEqual(plan.count, 2)
        XCTAssertNotEqual(plan[0].lowercased(), "照片-01.jpg", "库里已有的名字要避开")
        XCTAssertTrue(plan[0].hasSuffix(".jpg"))
    }

    func testPlanIgnoresItsOwnOriginalNames() throws {
        // 原名本身参与替换，不应把自己算成冲突
        let plan = try BatchNaming.plan(
            for: ["p-01.jpg", "p-02.jpg"],
            prefix: "p",
            existing: ["p-01.jpg", "p-02.jpg"]
        )
        XCTAssertEqual(plan, ["p-01.jpg", "p-02.jpg"])
    }

    func testPlanRejectsEmptyPrefix() {
        XCTAssertThrowsError(try BatchNaming.plan(for: ["a.jpg"], prefix: "   ", existing: []))
    }

    func testPlanOnEmptyList() throws {
        XCTAssertEqual(try BatchNaming.plan(for: [], prefix: "x", existing: []), [])
    }
}
