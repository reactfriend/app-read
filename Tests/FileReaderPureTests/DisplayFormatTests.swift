import XCTest
@testable import FileReaderPure

/// 这两个格式会被列表、信息面板、回收站、最近阅读同时用，边界写死在测试里，
/// 以后改口径就能立刻看出谁变了。
final class DisplayFormatTests: XCTestCase {

    func testByteSizeStaysInKilobytesBelowOneMegabyte() {
        XCTAssertEqual(DisplayFormat.byteSize(1024), "1.0 KB")
        XCTAssertEqual(DisplayFormat.byteSize(1024 * 9), "9.0 KB")
        // 两位数起取整，不出现 559.0
        XCTAssertEqual(DisplayFormat.byteSize(1024 * 559), "559 KB")
    }

    /// 不足 1 KB 直接给字节：`0.5 KB` 看不出是 512 B 还是 559 B，而小文件正是用户会去核对体积的那类
    func testByteSizeShowsBytesUnderOneKilobyte() {
        XCTAssertEqual(DisplayFormat.byteSize(0), "0 B")
        XCTAssertEqual(DisplayFormat.byteSize(559), "559 B")
        XCTAssertEqual(DisplayFormat.byteSize(1023), "1023 B")
        XCTAssertEqual(DisplayFormat.byteSize(1024), "1.0 KB")
    }

    func testByteSizePromotesToMegabyteAndGigabyte() {
        XCTAssertEqual(DisplayFormat.byteSize(1024 * 1024), "1.0 MB")
        XCTAssertEqual(DisplayFormat.byteSize(Int64(1.2 * 1024 * 1024)), "1.2 MB")
        XCTAssertEqual(DisplayFormat.byteSize(1024 * 1024 * 12), "12 MB")
        XCTAssertEqual(DisplayFormat.byteSize(1024 * 1024 * 1024), "1.0 G")
        XCTAssertEqual(DisplayFormat.byteSize(Int64(3.5 * 1024 * 1024 * 1024)), "3.5 G")
    }

    func testByteSizeTreatsNegativeAsZero() {
        XCTAssertEqual(DisplayFormat.byteSize(-1), "0 B")
    }

    func testDateUsesYearMonthDayWithoutTime() {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 22
        components.hour = 17
        components.minute = 5
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: components) else { return XCTFail("构造日期失败") }

        XCTAssertEqual(DisplayFormat.date(date), "2026-12-22")
        // 需求：日期不要精确到时分秒，`dateTime` 与 `date` 同口径
        XCTAssertEqual(DisplayFormat.dateTime(date), "2026-12-22")
    }

    func testRelativeSpeaksChineseWithinAWeek() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertEqual(DisplayFormat.relative(now.addingTimeInterval(-13), now: now), "刚刚")
        XCTAssertEqual(DisplayFormat.relative(now.addingTimeInterval(-59), now: now), "刚刚")
        XCTAssertEqual(DisplayFormat.relative(now.addingTimeInterval(-3 * 60), now: now), "3 分钟前")
        XCTAssertEqual(DisplayFormat.relative(now.addingTimeInterval(-2 * 3600), now: now), "2 小时前")
        XCTAssertEqual(DisplayFormat.relative(now.addingTimeInterval(-3 * 86_400), now: now), "3 天前")
        // 超过一周换成日期，不再数天数
        XCTAssertEqual(DisplayFormat.relative(now.addingTimeInterval(-30 * 86_400), now: now), DisplayFormat.date(now.addingTimeInterval(-30 * 86_400)))
    }

    func testRelativeFallsBackToDateWhenClockGoesBackwards() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let future = now.addingTimeInterval(600)
        XCTAssertEqual(DisplayFormat.relative(future, now: now), DisplayFormat.date(future))
    }
}
