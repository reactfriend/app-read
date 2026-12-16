import XCTest
@testable import FileReaderPure

/// 纯逻辑用例：只依赖 Foundation，Windows / Linux 上也能跑。
final class ImportLimitsTests: XCTestCase {

    func testFileSizeBoundary() {
        let limit = ImportLimits.maxFileSizeBytes
        XCTAssertNil(ImportLimits.validateFileSize(limit))
        XCTAssertNotNil(ImportLimits.validateFileSize(limit + 1))
    }

    func testBatchBoundary() {
        XCTAssertNil(ImportLimits.validateBatchCount(200))
        XCTAssertNotNil(ImportLimits.validateBatchCount(201))
    }

    func testViolationMessagesContainNumbers() {
        let tooBig = ImportLimits.validateFileSize(600 * 1024 * 1024)
        XCTAssertTrue(tooBig?.message.contains("500") ?? false)

        let batch = ImportLimits.validateBatchCount(240)
        XCTAssertTrue(batch?.message.contains("200") ?? false)
    }

    func testTrashExpiry() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(ImportLimits.isExpired(deletedAt: now.addingTimeInterval(-29 * 86_400), now: now))
        XCTAssertTrue(ImportLimits.isExpired(deletedAt: now.addingTimeInterval(-31 * 86_400), now: now))
    }

    func testAvailableSpaceBoundary() {
        // 刚好够用不算越界
        XCTAssertNil(ImportLimits.validateAvailableSpace(required: 100, available: 100))
        // 差一个字节就拒
        XCTAssertNotNil(ImportLimits.validateAvailableSpace(required: 101, available: 100))
    }

    func testAvailableSpaceSkipsWhenCapacityUnknown() {
        XCTAssertNil(ImportLimits.validateAvailableSpace(required: 10, available: 0))
        XCTAssertNil(ImportLimits.validateAvailableSpace(required: 0, available: 10))
    }

    func testInsufficientSpaceMessageContainsBothSizes() {
        let violation = ImportLimits.validateAvailableSpace(
            required: 20 * 1024 * 1024,
            available: 5 * 1024 * 1024
        )
        XCTAssertTrue(violation?.message.contains("20.0 MB") ?? false)
        XCTAssertTrue(violation?.message.contains("5.0 MB") ?? false)
    }
}

final class ReaderSettingsTests: XCTestCase {

    func testClampsOnInit() {
        XCTAssertEqual(ReaderSettings(fontSize: 4).fontSize, 12)
        XCTAssertEqual(ReaderSettings(fontSize: 99).fontSize, 32)
        XCTAssertEqual(ReaderSettings(brightness: 2).brightness, 1.0, accuracy: 0.0001)
        XCTAssertEqual(ReaderSettings(brightness: 0.1).brightness, 0.6, accuracy: 0.0001)
    }

    func testResolvedFollowsGlobalWhenOverrideEmpty() {
        let global = ReaderSettings(fontSize: 18, theme: .sepia)
        XCTAssertEqual(global.resolved(with: nil), global)
        XCTAssertEqual(global.resolved(with: .init()), global)
    }

    func testResolvedAppliesOverride() {
        let global = ReaderSettings(fontSize: 18, theme: .sepia, pageTurnMode: .auto)
        let resolved = global.resolved(with: .init(fontSize: 24, theme: .dark, pageTurnMode: .page))
        XCTAssertEqual(resolved.fontSize, 24)
        XCTAssertEqual(resolved.theme, .dark)
        XCTAssertEqual(resolved.pageTurnMode, .page)
        XCTAssertEqual(resolved.lineHeight, global.lineHeight)
    }

    func testDifferenceIsEmptyForSameValues() {
        let settings = ReaderSettings(fontSize: 20, theme: .green)
        XCTAssertTrue(settings.difference(from: settings).isEmpty)
    }

    func testDifferenceCapturesOnlyChanges() {
        let global = ReaderSettings(fontSize: 18, theme: .light, margin: .standard)
        let local = ReaderSettings(fontSize: 26, theme: .light, margin: .wide)
        let diff = local.difference(from: global)
        XCTAssertEqual(diff.fontSize, 26)
        XCTAssertNil(diff.theme)
        XCTAssertEqual(diff.margin, .wide)
    }
}