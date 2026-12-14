import SwiftUI
import FileReaderCore

/// 视觉 token：主题色与间距的唯一来源，视图不写裸数值。
public enum Tokens {

    public static let cornerRadius: CGFloat = 12
    public static let rowHeight: CGFloat = 56
    public static let pageInset: CGFloat = 20
    public static let toolbarHeight: CGFloat = 52

    public struct Palette {
        public let background: Color
        public let surface: Color
        public let label: Color
        public let secondaryLabel: Color
        public let separator: Color
        public let ink: Color
    }

    public static func palette(for theme: ReaderTheme) -> Palette {
        switch theme {
        case .light:
            return Palette(
                background: Color(red: 0.949, green: 0.949, blue: 0.969),
                surface: .white,
                label: Color(red: 0.11, green: 0.11, blue: 0.118),
                secondaryLabel: Color(red: 0.42, green: 0.42, blue: 0.447),
                separator: Color(red: 0.78, green: 0.78, blue: 0.8),
                ink: Color(red: 0.11, green: 0.11, blue: 0.118)
            )
        case .sepia:
            return Palette(
                background: Color(red: 0.961, green: 0.933, blue: 0.886),
                surface: Color(red: 0.984, green: 0.965, blue: 0.933),
                label: Color(red: 0.227, green: 0.192, blue: 0.157),
                secondaryLabel: Color(red: 0.45, green: 0.4, blue: 0.34),
                separator: Color(red: 0.85, green: 0.8, blue: 0.72),
                ink: Color(red: 0.227, green: 0.192, blue: 0.157)
            )
        case .green:
            return Palette(
                background: Color(red: 0.878, green: 0.918, blue: 0.855),
                surface: Color(red: 0.925, green: 0.949, blue: 0.902),
                label: Color(red: 0.13, green: 0.19, blue: 0.13),
                secondaryLabel: Color(red: 0.33, green: 0.4, blue: 0.33),
                separator: Color(red: 0.76, green: 0.82, blue: 0.72),
                ink: Color(red: 0.13, green: 0.19, blue: 0.13)
            )
        case .dark:
            return Palette(
                background: Color(red: 0.11, green: 0.11, blue: 0.118),
                surface: Color(red: 0.157, green: 0.157, blue: 0.165),
                label: Color(red: 0.949, green: 0.949, blue: 0.969),
                secondaryLabel: Color(red: 0.78, green: 0.78, blue: 0.8),
                separator: Color(red: 0.28, green: 0.28, blue: 0.29),
                ink: Color(red: 0.902, green: 0.902, blue: 0.902)
            )
        case .pureDark:
            return Palette(
                background: .black,
                surface: Color(red: 0.07, green: 0.07, blue: 0.07),
                label: .white,
                secondaryLabel: Color(red: 0.7, green: 0.7, blue: 0.7),
                separator: Color(red: 0.22, green: 0.22, blue: 0.22),
                ink: Color(red: 0.9, green: 0.9, blue: 0.9)
            )
        }
    }

    public static func font(for family: ReaderFontFamily, size: CGFloat) -> Font {
        switch family {
        case .system: return .system(size: size)
        case .serif: return .system(size: size, design: .serif)
        case .rounded: return .system(size: size, design: .rounded)
        }
    }
}