import Foundation
import ReadiumNavigator
import FileReaderPure

/// 阅读设置 → Readium 渲染参数。
///
/// 映射规则本身在纯层（`EpubStyle`，Windows 上可单测）；这里只负责把字符串和数字
/// 变成 Readium 的类型，所以除了 `Color(hex:)` / `Theme(rawValue:)` 的解析失败，
/// 没有别的分支。
enum EpubPreferencesBuilder {

    static func make(from settings: ReaderSettings) -> EPUBPreferences {
        let style = EpubStyle.resolved(for: settings)
        return EPUBPreferences(
            backgroundColor: ReadiumNavigator.Color(hex: style.backgroundHex),
            fontFamily: fontFamily(for: settings.fontFamily),
            fontSize: style.fontSize,
            lineHeight: style.lineHeight,
            pageMargins: style.pageMargins,
            // 关掉出版社样式，否则自定义字号 / 主题会被书里的 CSS 覆盖
            publisherStyles: false,
            textColor: ReadiumNavigator.Color(hex: style.textHex),
            theme: Theme(rawValue: style.themeName)
        )
    }

    /// Readium 只提供 `serif` / `sans-serif` 这类通用字族；
    /// 圆体没有对应的 CSS 通用族，落到 sans-serif（比衬线更接近原意）。
    private static func fontFamily(for family: ReaderFontFamily) -> FontFamily {
        switch family {
        case .system: return .sansSerif
        case .serif: return .serif
        case .rounded: return .sansSerif
        }
    }
}
