import Foundation

/// 把「阅读设置」翻译成 EPUB 渲染参数（文档 §10）。
///
/// 正文渲染在 WKWebView 里，拿不到 SwiftUI 的语义色，因此这里给**具体色值**：
/// UI 控件仍用 `Tokens.palette`，正文用这套 hex——两边描述的是同一份配色，
/// 但一个要随系统深浅色切、另一个要一次性塞进 CSS。
///
/// 纯逻辑：只输出字符串和数字，Readium 的类型转换留在 iOS 侧，因此 Windows 上可实测。
public struct EpubStyle: Equatable, Sendable {

    /// Readium 内置主题名，只能取 `light` / `sepia` / `dark`。
    public let themeName: String
    public let backgroundHex: String
    public let textHex: String
    public let fontSize: Double
    public let lineHeight: Double
    /// 横向留白的倍数（Readium 的 `pageMargins` 是系数，不是点数）。
    public let pageMargins: Double

    public init(
        themeName: String,
        backgroundHex: String,
        textHex: String,
        fontSize: Double,
        lineHeight: Double,
        pageMargins: Double
    ) {
        self.themeName = themeName
        self.backgroundHex = backgroundHex
        self.textHex = textHex
        self.fontSize = fontSize
        self.lineHeight = lineHeight
        self.pageMargins = pageMargins
    }

    /// 五套主题 → Readium 的三种主题 + 自定义前后景。
    /// `green` / `pureDark` 没有对应内置主题，用最接近的一种再覆盖色值。
    public static func resolved(for settings: ReaderSettings) -> EpubStyle {
        let colors: (theme: String, background: String, text: String)
        switch settings.theme {
        case .light:
            colors = ("light", "#F2F2F7", "#1C1C1E")
        case .sepia:
            colors = ("sepia", "#F5EEE2", "#3A3128")
        case .green:
            colors = ("light", "#E0EADA", "#213021")
        case .dark:
            colors = ("dark", "#1C1C1E", "#E6E6E6")
        case .pureDark:
            colors = ("dark", "#000000", "#DBDBDB")
        }
        return EpubStyle(
            themeName: colors.theme,
            backgroundHex: colors.background,
            textHex: colors.text,
            fontSize: Double(settings.fontSize),
            lineHeight: settings.lineHeight,
            pageMargins: marginFactor(for: settings.margin)
        )
    }

    /// 阅读器横向留白 → Readium 的边距系数（1.0 = 常规）。
    public static func marginFactor(for margin: ReaderMargin) -> Double {
        switch margin {
        case .narrow: return 0.6
        case .standard: return 1.0
        case .wide: return 1.6
        }
    }
}
