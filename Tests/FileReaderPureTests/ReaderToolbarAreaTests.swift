import XCTest
@testable import FileReaderPure

/// 工具栏分区（2026-12-30）：顶部长期固定「目录 / 搜索 / 书签」，底部是「其他功能」。
/// 分区写在纯层，三引擎共用一份，视图不再各写一遍「哪几项在上面」。
final class ReaderToolbarAreaTests: XCTestCase {

    private let engines: [(ReaderCapabilities, ReadingAnchor.Engine)] = [
        (.text, .text),
        (.pdf, .pdf),
        (.epub, .epub)
    ]

    func testTopKindsAreOutlineSearchBookmarksInOrder() {
        XCTAssertEqual(ReaderToolbar.topKinds, [.outline, .search, .bookmarks])
        XCTAssertEqual(ReaderToolbar.area(for: .outline), .top)
        XCTAssertEqual(ReaderToolbar.area(for: .search), .top)
        XCTAssertEqual(ReaderToolbar.area(for: .bookmarks), .top)
        XCTAssertEqual(ReaderToolbar.area(for: .textSettings), .bottom)
        XCTAssertEqual(ReaderToolbar.area(for: .highlight), .bottom)
        XCTAssertEqual(ReaderToolbar.area(for: .listen), .bottom)
        XCTAssertEqual(ReaderToolbar.area(for: .annotations), .bottom)
        XCTAssertEqual(ReaderToolbar.area(for: .bookmarkToggle), .bottom)
    }

    /// 切分必须「不重不漏」：上下两簇并起来正好等于完整列表。
    func testSplitCoversEveryItemExactlyOnce() {
        for (capabilities, engine) in engines {
            let all = ReaderToolbar.items(
                capabilities,
                engine: engine,
                state: ReaderToolbarState()
            )
            let top = ReaderToolbar.topItems(
                capabilities,
                engine: engine,
                state: ReaderToolbarState()
            )
            let bottom = ReaderToolbar.bottomItems(
                capabilities,
                engine: engine,
                state: ReaderToolbarState()
            )

            XCTAssertEqual(
                (top + bottom).count,
                all.count,
                "\(engine) 的上下分区加起来应等于完整列表"
            )
            XCTAssertEqual(
                Set(top.map(\.kind)).intersection(Set(bottom.map(\.kind))),
                [],
                "\(engine) 有项同时出现在上下两区"
            )
            XCTAssertTrue(all.allSatisfy { ReaderToolbar.area(for: $0.kind) == .top ? top.contains($0) : bottom.contains($0) })
        }
    }

    /// 顺序稳定：顶部恒为「目录 → 搜索 → 书签」，不随状态翻转。
    func testTopOrderStableAcrossStates() {
        for (capabilities, engine) in engines {
            let states: [ReaderToolbarState] = [
                ReaderToolbarState(),
                ReaderToolbarState(isBookmarked: true),
                ReaderToolbarState(isOutlineEnabled: false),
                ReaderToolbarState(isBookmarksEnabled: false)
            ]
            for state in states {
                let top = ReaderToolbar.topItems(capabilities, engine: engine, state: state)
                let expected = ReaderToolbar.topKinds.filter { kind in
                    ReaderToolbar.items(capabilities, engine: engine, state: state)
                        .contains { $0.kind == kind }
                }
                XCTAssertEqual(top.map(\.kind), expected, "\(engine) 顶部顺序不稳定")
            }
        }
    }

    /// 三引擎各自的分区结果（写死期望值，防止改能力表时悄悄改变布局）。
    func testAreasPerEngine() {
        let text = ReaderToolbar.topItems(.text, engine: .text, state: ReaderToolbarState())
        XCTAssertEqual(text.map(\.kind), [.outline, .search, .bookmarks])
        let textBottom = ReaderToolbar.bottomItems(.text, engine: .text, state: ReaderToolbarState())
        XCTAssertEqual(textBottom.map(\.kind), [.textSettings, .highlight, .listen])

        let pdf = ReaderToolbar.topItems(.pdf, engine: .pdf, state: ReaderToolbarState())
        XCTAssertEqual(pdf.map(\.kind), [.outline, .search, .bookmarks])
        let pdfBottom = ReaderToolbar.bottomItems(.pdf, engine: .pdf, state: ReaderToolbarState())
        XCTAssertEqual(pdfBottom.map(\.kind), [.textSettings, .highlight, .listen, .annotations])

        let epub = ReaderToolbar.topItems(.epub, engine: .epub, state: ReaderToolbarState())
        XCTAssertEqual(epub.map(\.kind), [.outline, .search, .bookmarks])
        let epubBottom = ReaderToolbar.bottomItems(.epub, engine: .epub, state: ReaderToolbarState())
        XCTAssertEqual(epubBottom.map(\.kind), [.textSettings, .bookmarkToggle])
    }
}
