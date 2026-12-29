import Testing
import Foundation
@testable import FileReaderPure

/// 工具条能力表（`docs/技术选型与竞品对照.md` T5）：格式差异只能来自能力表，不能散在视图里。
struct ReaderCapabilitiesTests {

    private func kinds(
        _ capabilities: ReaderCapabilities,
        engine: ReadingAnchor.Engine,
        state: ReaderToolbarState = ReaderToolbarState()
    ) -> [ReaderToolbarItem.Kind] {
        ReaderToolbar.items(capabilities, engine: engine, state: state).map(\.kind)
    }

    @Test func textToolbarMatchesSpec() {
        #expect(kinds(.standard(for: .text), engine: .text)
            == [.textSettings, .outline, .search, .highlight, .listen, .bookmarks])
    }

    @Test func pdfToolbarAddsAnnotationsOnly() {
        let pdf = kinds(.standard(for: .pdf), engine: .pdf)
        #expect(pdf == [.textSettings, .outline, .search, .highlight, .listen, .annotations, .bookmarks])
        #expect(!pdf.contains(.bookmarkToggle))
    }

    @Test func epubToolbarHasNoHighlightButHasToggle() {
        let epub = kinds(.standard(for: .epub), engine: .epub)
        #expect(epub == [.textSettings, .outline, .search, .bookmarkToggle, .bookmarks])
        #expect(!epub.contains(.highlight))
        #expect(!epub.contains(.annotations))
        // EPUB 的朗读等 T6 的按需解析一起做，能力表里先不声明
        #expect(!epub.contains(.listen))
    }

    @Test func listenFollowsSpeakingState() {
        let idle = ReaderToolbar.item(kind: .listen, engine: .text, state: ReaderToolbarState())
        let speaking = ReaderToolbar.item(
            kind: .listen, engine: .text, state: ReaderToolbarState(isSpeaking: true)
        )
        #expect(idle.title == "朗读本页")
        #expect(idle.systemImage == "speaker.wave.2")
        #expect(!idle.isEmphasized)
        #expect(speaking.title == "停止朗读")
        #expect(speaking.isEmphasized)
    }

    @Test func bookmarkIconFollowsState() {
        let on = ReaderToolbar.items(
            .text, engine: .text, state: ReaderToolbarState(isBookmarked: true)
        ).first { $0.kind == .bookmarks }
        let off = ReaderToolbar.items(
            .text, engine: .text, state: ReaderToolbarState(isBookmarked: false)
        ).first { $0.kind == .bookmarks }

        #expect(on?.systemImage == "bookmark.fill")
        #expect(off?.systemImage == "bookmark")
        #expect(on?.title == "书签（当前页已加）")
    }

    @Test func epubBookmarksIsAListEntry() {
        let item = ReaderToolbar.item(kind: .bookmarks, engine: .epub, state: ReaderToolbarState())
        #expect(item.systemImage == "bookmark.circle")
        #expect(item.title == "书签列表")
    }

    @Test func highlightReflectsModePerEngine() {
        let textOn = ReaderToolbar.item(
            kind: .highlight,
            engine: .text,
            state: ReaderToolbarState(isHighlightActive: true)
        )
        #expect(textOn.isEmphasized)
        #expect(textOn.title.contains("已开启"))

        let pdfInking = ReaderToolbar.item(
            kind: .highlight,
            engine: .pdf,
            state: ReaderToolbarState(isInking: true)
        )
        #expect(pdfInking.title == "结束画线")
        #expect(pdfInking.systemImage == "pencil.tip.crop.circle.fill")
    }

    @Test func annotationsLabelFollowsVisibility() {
        let visible = ReaderToolbar.item(
            kind: .annotations,
            engine: .pdf,
            state: ReaderToolbarState(annotationsVisible: true)
        )
        let hidden = ReaderToolbar.item(
            kind: .annotations,
            engine: .pdf,
            state: ReaderToolbarState(annotationsVisible: false)
        )
        #expect(visible.title == "隐藏注释")
        #expect(hidden.title == "显示注释")
    }

    @Test func disabledOutlineWhenNoTableOfContents() {
        let item = ReaderToolbar.item(
            kind: .outline,
            engine: .epub,
            state: ReaderToolbarState(isOutlineEnabled: false)
        )
        #expect(!item.isEnabled)
    }

    @Test func everyItemHasAnAccessibilityTitle() {
        for engine in [ReadingAnchor.Engine.text, .pdf, .epub] {
            let items = ReaderToolbar.items(.standard(for: engine), engine: engine, state: ReaderToolbarState())
            #expect(items.allSatisfy { !$0.title.isEmpty })
            #expect(items.allSatisfy { !$0.systemImage.isEmpty })
        }
    }
}
