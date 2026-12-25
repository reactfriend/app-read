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

    // MARK: - 段落热区（「画线」按段落点）

    func testParagraphBoxesCoverVisibleParagraphsInsidePage() {
        let text = (1...6).map { "第 \($0) 段：用来验证段落热区的示例正文。" }.joined(separator: "\n")
        let styled = attributed(text)
        let pageSize = CGSize(width: 280, height: 300)
        let page = NSRange(location: 0, length: styled.length)
        let paragraphs = TextParagraphs.ranges(in: text)

        let boxes = TextPaginator.paragraphBoxes(
            attributed: styled,
            paragraphs: paragraphs,
            pageRange: page,
            pageSize: pageSize
        )

        XCTAssertFalse(boxes.isEmpty, "整页正文却没有量出任何段落热区")
        for box in boxes {
            XCTAssertGreaterThan(box.rect.height, 0)
            XCTAssertGreaterThan(box.rect.width, 0)
            XCTAssertGreaterThanOrEqual(box.rect.minX, -0.5, "热区跑到页面左边之外")
            XCTAssertLessThanOrEqual(box.rect.maxX, pageSize.width + 0.5, "热区跑到页面右边之外")
            XCTAssertGreaterThanOrEqual(box.rect.minY, -0.5, "热区跑到页面上边之外")
            XCTAssertLessThanOrEqual(box.rect.maxY, pageSize.height + 0.5, "热区跑到页面下边之外")
        }
        // 从上到下排列，界面上叠按钮时顺序才对
        XCTAssertEqual(boxes.map(\.rect.minY), boxes.map(\.rect.minY).sorted())
        XCTAssertEqual(Set(boxes.map(\.index)).count, boxes.count, "同一段出了两个热区")
    }

    func testParagraphBoxesIgnoreParagraphsOutsidePage() {
        let first = String(repeating: "铺满第一页的正文。\n", count: 40)
        let second = "这一句在第二页"
        let text = first + second
        let styled = attributed(text)
        let pageSize = CGSize(width: 300, height: 220)
        let pages = TextPaginator.pageRanges(attributed: styled, pageSize: pageSize)
        let paragraphs = TextParagraphs.ranges(in: text)
        let secondPage = pages.count > 1 ? pages[1] : pages[0]

        let boxes = TextPaginator.paragraphBoxes(
            attributed: styled,
            paragraphs: paragraphs,
            pageRange: secondPage,
            pageSize: pageSize
        )

        XCTAssertFalse(boxes.isEmpty)
        for box in boxes {
            XCTAssertGreaterThan(
                NSIntersectionRange(box.range, secondPage).length,
                0,
                "第 2 页的热区里混进了别页的段落"
            )
        }
    }
}
