import Testing
import Foundation
@testable import FileReaderPure

/// EPUB 续读位置（文档 §5 续读）与样式映射（§10）。纯逻辑，Windows 上实测。
struct EpubLocationTests {

    private let goodJSON = """
    {"href":"/OEBPS/chapter2.xhtml","type":"application/xhtml+xml","locations":{"progression":0.42,"totalProgression":0.17}}
    """

    @Test func keepsValidLocatorAndClampsProgression() throws {
        let location = try #require(EpubLocation(locatorJSON: goodJSON, totalProgression: 1.7))
        #expect(location.locatorJSON == goodJSON)
        #expect(location.totalProgression == 1)
        #expect(location.percentText == "100%")
    }

    @Test func rejectsNothingUsable() {
        #expect(EpubLocation(locatorJSON: nil, totalProgression: nil) == nil)
        #expect(EpubLocation(locatorJSON: "   ", totalProgression: .nan) == nil)
        #expect(EpubLocation(locatorJSON: "{broken", totalProgression: nil) == nil)
    }

    @Test func dropsBadJSONButKeepsProgression() throws {
        // 坏 JSON 不能让整条记录报废：按比例还能回去
        let location = try #require(EpubLocation(locatorJSON: "not json", totalProgression: 0.35))
        #expect(location.locatorJSON == nil)
        #expect(location.totalProgression == 0.35)
        #expect(location.percentText == "35%")
    }

    @Test func requiresHrefInsideJSON() {
        #expect(EpubLocation(locatorJSON: #"{"locations":{"progression":0.1}}"#, totalProgression: nil) == nil)
        #expect(EpubLocation(locatorJSON: #"{"href":"   "}"#, totalProgression: nil) == nil)
        #expect(EpubLocation(locatorJSON: #"{"href":"/a.xhtml"}"#, totalProgression: nil) != nil)
    }

    @Test func rejectsOversizedLocator() {
        let huge = #"{"href":"/a.xhtml","pad":""# + String(repeating: "x", count: EpubLocation.maxLocatorJSONBytes) + #""}"#
        #expect(EpubLocation(locatorJSON: huge, totalProgression: 0.2)?.locatorJSON == nil)
    }

    @Test func clampsNegativeAndKeepsPrecision() throws {
        let location = try #require(EpubLocation(locatorJSON: nil, totalProgression: -3))
        #expect(location.totalProgression == 0)
        #expect(location.isAtStart)

        let almost = try #require(EpubLocation(locatorJSON: nil, totalProgression: 0.004))
        #expect(almost.percentText == "0%")
        #expect(!almost.isAtStart)
    }

    @Test func progressionOnlyInit() {
        let location = EpubLocation(totalProgression: 0.5)
        #expect(location.locatorJSON == nil)
        #expect(location.totalProgression == 0.5)
    }

    // MARK: - 样式映射

    @Test func mapsFiveThemesToThreeReadiumThemes() {
        func style(_ theme: ReaderTheme) -> EpubStyle {
            EpubStyle.resolved(for: ReaderSettings(theme: theme))
        }
        #expect(style(.light).themeName == "light")
        #expect(style(.sepia).themeName == "sepia")
        #expect(style(.green).themeName == "light")
        #expect(style(.dark).themeName == "dark")
        #expect(style(.pureDark).themeName == "dark")

        // 五套主题的正文色必须各自不同，避免「换了主题没变化」
        let backgrounds = Set(ReaderTheme.allCases.map { style($0).backgroundHex })
        #expect(backgrounds.count == ReaderTheme.allCases.count)
        #expect(style(.pureDark).backgroundHex == "#000000")
        for theme in ReaderTheme.allCases {
            #expect(style(theme).backgroundHex != style(theme).textHex, "\(theme) 前后景不能同色")
        }
    }

    @Test func passesFontSizeAndMargins() {
        let narrow = EpubStyle.resolved(for: ReaderSettings(fontSize: 22, margin: .narrow))
        #expect(narrow.fontSize == 22)
        #expect(narrow.pageMargins < EpubStyle.marginFactor(for: .standard))
        #expect(EpubStyle.marginFactor(for: .wide) > EpubStyle.marginFactor(for: .standard))
        #expect(narrow.lineHeight > 1)
    }
}

/// 路由：EPUB 单独一路，Kindle 格式仍是未支持提示。
struct EpubRouteTests {

    @Test func epubGoesToReadium() {
        #expect(FileRoute.resolve(pathExtension: "epub") == .epub)
        #expect(FileRoute.resolve(pathExtension: "EPUB") == .epub)
    }

    @Test func kindleFormatsStillUnsupported() {
        for ext in ["mobi", "azw", "azw3", "fb2"] {
            #expect(FileRoute.resolve(pathExtension: ext) == .book, "\(ext) 应进未支持提示")
        }
    }
}
