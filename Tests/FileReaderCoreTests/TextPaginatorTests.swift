import XCTest
import CoreText
@testable import FileReaderCore

/// B19：TXT 分页测量（macOS 跑 `swift test`，iOS 侧由模拟器编译兜底）。
///
/// 这里不测「好不好看」，只测三条会直接影响翻页正确性的约束：
/// 每页都必须有内容、相邻页首尾相接、合起来覆盖整篇（不重不漏）。
final class TextPaginatorTests: XCTestCase {

    private func attributed(_ text: String, fontSize: CGFloat = 17) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        return NSAttributedString(
            string: text,
            attributes: [
                .font: CTFontCreateWithName("Helvetica" as CFString, fontSize, nil),
                .paragraphStyle: style
            ]
        )
    }

    func testLongTextIsSplitIntoContiguousPages() throws {
        let paragraph = "这是一段用于验证分页的中文正文，长度足够撑满一页。\n"
        let text = String(repeating: paragraph, count: 60)
        let ranges = TextPaginator.pageRanges(
            attributed: attributed(text),
            pageSize: CGSize(width: 300, height: 400)
        )

        XCTAssertGreaterThan(ranges.count, 1, "60 段长文在 300×400 的页面里不可能只有一页")
        XCTAssertEqual(ranges.first?.location, 0)
        for (index, range) in ranges.enumerated() {
            XCTAssertGreaterThan(range.length, 0, "第 \(index + 1) 页没有内容")
            if index > 0 {
                let previous = ranges[index - 1]
                XCTAssertEqual(
                    range.location,
                    previous.location + previous.length,
                    "第 \(index + 1) 页与上一页之间有空隙或重叠"
                )
            }
        }
        let last = try XCTUnwrap(ranges.last)
        XCTAssertEqual(last.location + last.length, attributed(text).length, "最后一页没有到正文末尾")
    }

    func testEmptyTextGivesOneEmptyPage() {
        let ranges = TextPaginator.pageRanges(
            attributed: attributed(""),
            pageSize: CGSize(width: 300, height: 400)
        )
        XCTAssertEqual(ranges, [NSRange(location: 0, length: 0)])
    }

    func testUnmeasuredCanvasKeepsSinglePage() {
        let text = "画布还没量出来时先整篇一页"
        let ranges = TextPaginator.pageRanges(
            attributed: attributed(text),
            pageSize: .zero
        )
        XCTAssertEqual(ranges, [NSRange(location: 0, length: text.utf16.count)])
    }
}
