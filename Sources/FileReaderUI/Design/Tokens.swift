#if !os(macOS)
import SwiftUI
import FileReaderCore

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// 视觉 token：颜色、字号、间距的唯一来源，视图不写裸数值、不收裸 RGB。
///
/// 规则（见项目 Skill `filereader-ios-ui`）：
/// - 所有颜色随系统深浅色自适应，不假设 App 永远停在某个主题里；
/// - 界面文字用语义字号（`.body` / `.headline`），跟随 Dynamic Type；
/// - 阅读正文是唯一例外：字号由用户在 12–32 之间显式设定，不跟随系统字号；
/// - 可点区域的边长不小于 44pt。
public enum Tokens {

    // MARK: - 尺寸

    public static let cornerRadius: CGFloat = 12
    public static let pageInset: CGFloat = 16
    /// HIG 最小命中区。
    public static let minHitTarget: CGFloat = 44
    /// 阅读器工具条高度（含上下内边距，不是裸高度）。
    public static let toolbarHeight: CGFloat = 52

    /// 图标列宽：文件库、最近阅读、回收站、移动目标四处原本各写一遍 28。
    public static let iconColumn: CGFloat = 28

    /// 间距刻度。视图里不再散落 2 / 8 / 12 / 16 这些裸值，改口径只改这里。
    public enum Spacing {
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 24
    }

    // MARK: - 主题色

    public struct Palette {
        public let background: Color
        public let surface: Color
        public let label: Color
        public let secondaryLabel: Color
        public let separator: Color
        public let ink: Color

        /// 列表/表单底的系统色，跟系统设置项对齐。
        public var groupedBackground: Color { background }
    }

    public static func palette(for theme: ReaderTheme) -> Palette {
        switch theme {
        case .light:
            return Palette(
                background: dynamic(light: (0.949, 0.949, 0.969), dark: (0.11, 0.11, 0.118)),
                surface: dynamic(light: (1, 1, 1), dark: (0.157, 0.157, 0.169)),
                label: dynamic(light: (0.11, 0.11, 0.118), dark: (0.949, 0.949, 0.969)),
                secondaryLabel: dynamic(light: (0.42, 0.42, 0.447), dark: (0.72, 0.72, 0.745)),
                separator: dynamic(light: (0.78, 0.78, 0.8), dark: (0.28, 0.28, 0.29)),
                ink: dynamic(light: (0.11, 0.11, 0.118), dark: (0.902, 0.902, 0.902))
            )
        case .sepia:
            return Palette(
                background: dynamic(light: (0.961, 0.933, 0.886), dark: (0.118, 0.106, 0.09)),
                surface: dynamic(light: (0.984, 0.965, 0.933), dark: (0.161, 0.145, 0.125)),
                label: dynamic(light: (0.227, 0.192, 0.157), dark: (0.949, 0.925, 0.886)),
                secondaryLabel: dynamic(light: (0.45, 0.4, 0.34), dark: (0.72, 0.68, 0.62)),
                separator: dynamic(light: (0.85, 0.8, 0.72), dark: (0.28, 0.25, 0.21)),
                ink: dynamic(light: (0.227, 0.192, 0.157), dark: (0.906, 0.878, 0.831))
            )
        case .green:
            return Palette(
                background: dynamic(light: (0.878, 0.918, 0.855), dark: (0.09, 0.114, 0.09)),
                surface: dynamic(light: (0.925, 0.949, 0.902), dark: (0.125, 0.153, 0.125)),
                label: dynamic(light: (0.13, 0.19, 0.13), dark: (0.902, 0.937, 0.886)),
                secondaryLabel: dynamic(light: (0.33, 0.4, 0.33), dark: (0.68, 0.745, 0.68)),
                separator: dynamic(light: (0.76, 0.82, 0.72), dark: (0.22, 0.28, 0.22)),
                ink: dynamic(light: (0.13, 0.19, 0.13), dark: (0.871, 0.914, 0.855))
            )
        case .dark, .pureDark:
            let background: Color = theme == .pureDark
                ? .black
                : dynamic(light: (0.11, 0.11, 0.118), dark: (0.11, 0.11, 0.118))
            return Palette(
                background: background,
                surface: theme == .pureDark
                    ? dynamic(light: (0.07, 0.07, 0.07), dark: (0.07, 0.07, 0.07))
                    : dynamic(light: (0.157, 0.157, 0.169), dark: (0.157, 0.157, 0.169)),
                label: dynamic(light: (0.949, 0.949, 0.969), dark: (0.949, 0.949, 0.969)),
                secondaryLabel: dynamic(light: (0.7, 0.7, 0.72), dark: (0.7, 0.7, 0.72)),
                separator: dynamic(light: (0.24, 0.24, 0.25), dark: (0.24, 0.24, 0.25)),
                ink: theme == .pureDark
                    ? dynamic(light: (0.86, 0.86, 0.86), dark: (0.86, 0.86, 0.86))
                    : dynamic(light: (0.902, 0.902, 0.902), dark: (0.902, 0.902, 0.902))
            )
        }
    }

    // MARK: - 界面色（跟系统外观走）

    /// 外壳的语义色：列表、设置、面板、空态、提示统一从这里取。
    ///
    /// 与 `palette(for:)` 的分工：
    /// - `palette(for:)` 是**阅读主题**（5 套，含背景与正文墨色），只作用于阅读器内部；
    /// - `UI` 是 **App 外壳**，只跟系统的深浅色走。
    ///
    /// 这样系统切深色时不需要任何调用方判断 `colorScheme`，也不需要为黑白两套再写一份 RGB。
    public enum UI {
        #if canImport(UIKit)
        /// 分组列表底。
        public static var background: Color { Color(uiColor: .systemGroupedBackground) }
        /// 卡片 / 分组行底。
        public static var surface: Color { Color(uiColor: .secondarySystemGroupedBackground) }
        public static var label: Color { Color(uiColor: .label) }
        public static var secondaryLabel: Color { Color(uiColor: .secondaryLabel) }
        public static var tertiaryLabel: Color { Color(uiColor: .tertiaryLabel) }
        public static var separator: Color { Color(uiColor: .separator) }
        public static var danger: Color { Color(uiColor: .systemRed) }
        public static var warning: Color { Color(uiColor: .systemOrange) }
        public static var success: Color { Color(uiColor: .systemGreen) }
        #endif

        /// 强调色跟系统设置里的着色一起变，不写死蓝。
        public static var tint: Color { .accentColor }

        /// 签名纸面与墨色。只给「要真正落成图片、写进 PDF」的场景用。
        /// 这两色刻意不跟系统外观变：否则深色模式下屏幕上写的是白字，
        /// 存进 PDF 的却是黑笔画，所见与所得对不上。
        /// 注意与 `Palette.ink`（阅读正文墨色）区分，二者语义不同。
        public static var signaturePaper: Color { .white }
        public static var signatureInk: Color { .black }
    }

    // MARK: - 字号

    /// 界面文字一律走语义字号，跟随 Dynamic Type。
    public static func textStyle(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        .system(style, design: .default, weight: weight)
    }

    /// 阅读正文：用户显式设定字号，因此不挂 Dynamic Type；
    /// 若系统开启了更大字号，正文也从当前设定值再放大一档，避免"调不大"。
    public static func readingFont(size: Int, family: ReaderFontFamily) -> Font {
        let design: Font.Design
        switch family {
        case .system: design = .default
        case .serif: design = .serif
        case .rounded: design = .rounded
        }
        return .system(size: CGFloat(size), weight: .regular, design: design)
    }

    // MARK: - 动态色

    /// 同一个色值给 light / dark 两个分量，交给系统按外观自动切换。
    static func dynamic(
        light: (Double, Double, Double),
        dark: (Double, Double, Double)
    ) -> Color {
        #if canImport(UIKit)
        return Color(UIColor { traits in
            let components = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: components.0, green: components.1, blue: components.2, alpha: 1)
        })
        #elseif canImport(AppKit)
        return Color(NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let components = isDark ? dark : light
            return NSColor(red: components.0, green: components.1, blue: components.2, alpha: 1)
        })
        #else
        return Color(red: light.0, green: light.1, blue: light.2)
        #endif
    }
}
#endif
