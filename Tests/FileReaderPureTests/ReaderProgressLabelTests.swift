import Testing
import Foundation
@testable import FileReaderPure

/// 顶部进度三态（U4）：视图只消费 `ReaderProgressLabel`，三格式才不会各说各话。
struct ReaderProgressLabelTests {

    @Test func pageStyleUsesPageLabel() {
        // 与 `PageNavigator.label` 同格式：胶囊里是「3 / 10」这种紧凑写法
        #expect(
            ReaderProgressLabel.text(style: .page, pageIndex: 2, pageCount: 10) == "3 / 10"
        )
    }

    @Test func percentStyleCountsDown() {
        #expect(
            ReaderProgressLabel.text(style: .percentRemaining, pageIndex: 0, pageCount: 10)
                == "还剩 90%"
        )
        #expect(
            ReaderProgressLabel.text(style: .percentRemaining, pageIndex: 9, pageCount: 10)
                == "已读完"
        )
    }

    @Test func hiddenStyleShowsNothing() {
        #expect(ReaderProgressLabel.text(style: .hidden, pageIndex: 0, pageCount: 10) == nil)
    }

    @Test func emptyBookShowsNothing() {
        #expect(ReaderProgressLabel.text(style: .page, pageIndex: 0, pageCount: 0) == nil)
        #expect(ReaderProgressLabel.text(style: .percentRemaining, pageIndex: 0, pageCount: 0) == nil)
    }

    @Test func epubProgressionVariants() {
        #expect(ReaderProgressLabel.text(style: .page, progression: 0.25) == "已读 25%")
        #expect(ReaderProgressLabel.text(style: .percentRemaining, progression: 0.25) == "还剩 75%")
        #expect(ReaderProgressLabel.text(style: .hidden, progression: 0.25) == nil)
        #expect(ReaderProgressLabel.text(style: .percentRemaining, progression: 1) == "已读完")
    }

    @Test func styleSurvivesSettingsOverrideRoundTrip() {
        let global = ReaderSettings()
        let changed = global.setting(topProgress: .hidden)

        #expect(changed.topProgress == .hidden)
        // 文件级覆盖要能带上它，否则阅读器里改完重开文件就被全局值顶掉
        let override = changed.difference(from: global)
        #expect(override.topProgress == .hidden)
        #expect(global.resolved(with: override).topProgress == .hidden)
    }

    @Test func layoutPresetKeepsProgressStyle() {
        let custom = ReaderSettings().setting(topProgress: .percentRemaining)
        let large = custom.applying(.large)
        #expect(large.topProgress == .percentRemaining)
        #expect(large.fontSize == ReaderLayoutPreset.large.fontSize)
    }
}
