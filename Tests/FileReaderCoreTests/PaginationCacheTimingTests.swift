import XCTest
import CoreText
@testable import FileReaderCore
import FileReaderPure

/// T3 分页缓存的验收口径：同样的内容 + 同样的参数，第二次进入不再量一遍 CoreText。
///
/// 量的就是 `TXTReaderView.repaginate` 命中缓存那一条分支——读缓存 + 用每页字符数
/// 重建页区间；不含富文本构造（那一步无论命中与否都要做）。
/// 不在模拟器里计时：那边噪声太大，测出来的数不可复现。
final class PaginationCacheTimingTests: XCTestCase {

    private func attributed(_ text: String, fontSize: CGFloat = 17) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 6
        style.paragraphSpacing = 12
        return NSAttributedString(
            string: text,
            attributes: [
                .font: CTFontCreateWithName("Helvetica" as CFString, fontSize, nil),
                .paragraphStyle: style
            ]
        )
    }

    func testCacheHitSkipsLayoutAndStaysUnderBudget() throws {
        let text = (1...80)
            .map { "第 \($0) 段：这是用来验证分页缓存命中链路的示例文本，故意写长一点。" }
            .joined(separator: "\n\n")
        let attributed = attributed(text)
        let pageSize = CGSize(width: 320, height: 520)

        let coldStart = Date()
        let coldRanges = TextPaginator.pageRanges(attributed: attributed, pageSize: pageSize)
        let coldMilliseconds = Date().timeIntervalSince(coldStart) * 1000
        XCTAssertGreaterThan(coldRanges.count, 3, "80 段文本在 320×520 的页面里应当排出多页")

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("layout-timing-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = LayoutCache(directory: directory)
        let key = LayoutKey(
            contentID: "示例笔记.txt",
            fontSize: 17,
            lineSpacing: 1.6,
            paragraphSpacing: 12,
            fontFamily: "Helvetica",
            width: Double(pageSize.width),
            height: Double(pageSize.height)
        )
        cache.store(pageLengths: coldRanges.map(\.length), for: key)

        // 第二次进入：只读缓存 + 重建页区间，不碰 CoreText
        let warmStart = Date()
        let cached = try XCTUnwrap(cache.pageLengths(for: key), "缓存没写进去")
        XCTAssertEqual(cached.reduce(0, +), attributed.length, "缓存总长与正文不一致，命中会被判无效")
        let rebuilt = TXTPageMath.ranges(pageLengths: cached)
        let warmMilliseconds = Date().timeIntervalSince(warmStart) * 1000

        XCTAssertEqual(rebuilt, coldRanges, "缓存重建出来的页区间与冷启动结果不一致，命中会跳字")
        let report = "T3 分页计时：冷启动 \(String(format: "%.1f", coldMilliseconds)) ms，"
            + "缓存命中 \(String(format: "%.1f", warmMilliseconds)) ms（\(coldRanges.count) 页）"
        print(report)
        // `swift test` 默认不回显通过用例的 stdout，数字要留成文件才拿得到证据（CI 会 cat 出来）
        let reportURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("build/t3-timing.txt")
        try? FileManager.default.createDirectory(
            at: reportURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? (report + "\n").write(to: reportURL, atomically: true, encoding: .utf8)
        XCTAssertLessThan(warmMilliseconds, 100, "缓存命中路径超过 100ms，用户仍要等一次量页：\(report)")
    }
}
