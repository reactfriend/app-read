import Testing
@testable import FileReaderPure

/// U3：一键版式只动字号 / 行距 / 页边距，其余设置原样保留。
@Suite("版式预设")
struct ReaderLayoutPresetTests {

    @Test("四个预设的字号都在允许范围内")
    func fontSizesStayInRange() {
        for preset in ReaderLayoutPreset.allCases {
            #expect(ReaderSettings.fontSizeRange.contains(preset.fontSize))
        }
    }

    @Test("预设字号严格递增，版式之间不会互相撞车")
    func presetsAreOrdered() {
        let sizes = ReaderLayoutPreset.allCases.map(\.fontSize)
        #expect(sizes == sizes.sorted())
        #expect(Set(sizes).count == sizes.count)
    }

    @Test("应用预设后字号 / 行距 / 页边距与预设一致")
    func applyingPresetWritesTheThreeValues() {
        let base = ReaderSettings()
        for preset in ReaderLayoutPreset.allCases {
            let applied = base.applying(preset)
            #expect(applied.fontSize == preset.fontSize)
            #expect(abs(applied.lineHeight - preset.lineHeight) < 0.0001)
            #expect(applied.margin == preset.margin)
        }
    }

    @Test("应用预设不碰主题 / 亮度 / 翻页 / 字体族")
    func applyingPresetKeepsUnrelatedSettings() {
        var base = ReaderSettings()
        base = base.setting(theme: .sepia)
        base = base.setting(brightness: 0.72)
        base = base.setting(pageTurnMode: .scroll)
        base = base.setting(fontFamily: .serif)

        let applied = base.applying(.largeContrast)
        #expect(applied.theme == .sepia)
        #expect(abs(applied.brightness - 0.72) < 0.0001)
        #expect(applied.pageTurnMode == .scroll)
        #expect(applied.fontFamily == .serif)
    }

    @Test("应用预设后能被识别回同一个预设")
    func appliedPresetIsRecognised() {
        let base = ReaderSettings()
        for preset in ReaderLayoutPreset.allCases {
            #expect(base.applying(preset).layoutPreset == preset)
        }
    }

    @Test("逐项微调后不再属于任何预设")
    func tweakedSettingsHaveNoPreset() {
        let applied = ReaderSettings().applying(.large)
        let tweaked = applied.setting(fontSize: applied.fontSize + 1)
        #expect(tweaked.layoutPreset == nil)
    }

    @Test("默认设置就是标准预设")
    func defaultSettingsEqualStandardPreset() {
        #expect(ReaderSettings().layoutPreset == .standard)
    }
}
