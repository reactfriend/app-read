import Foundation

/// 文档 §10：显示设置（全局默认 + 文件级覆盖）。
public enum ReaderTheme: String, CaseIterable, Codable, Sendable {
    case light
    case sepia
    case green
    case dark
    case pureDark

    public var title: String {
        switch self {
        case .light: return "浅色"
        case .sepia: return "羊皮纸"
        case .green: return "护眼绿"
        case .dark: return "深色"
        case .pureDark: return "纯黑"
        }
    }

    public var isDark: Bool { self == .dark || self == .pureDark }
}

public enum ReaderFontFamily: String, CaseIterable, Codable, Sendable {
    case system
    case serif
    case rounded

    public var title: String {
        switch self {
        case .system: return "系统"
        case .serif: return "衬线"
        case .rounded: return "圆体"
        }
    }
}

public enum ReaderMargin: String, CaseIterable, Codable, Sendable {
    case narrow
    case standard
    case wide

    public var title: String {
        switch self {
        case .narrow: return "窄"
        case .standard: return "标准"
        case .wide: return "宽"
        }
    }

    /// 横向留白（pt），供视图层换算。
    public var horizontalInset: Double {
        switch self {
        case .narrow: return 12
        case .standard: return 20
        case .wide: return 32
        }
    }
}

public struct ReaderSettings: Codable, Equatable, Sendable {

    public static let fontSizeRange = 12...32
    public static let brightnessRange = 0.6...1.0

    public var fontSize: Int
    public var fontFamily: ReaderFontFamily
    public var theme: ReaderTheme
    public var margin: ReaderMargin
    public var pageTurnMode: PageTurnMode
    public var brightness: Double
    /// 文档 §10：行距与段距不在界面暴露，只保留默认值。
    public let lineHeight: Double
    public let paragraphSpacing: Double

    public init(
        fontSize: Int = 17,
        fontFamily: ReaderFontFamily = .system,
        theme: ReaderTheme = .light,
        margin: ReaderMargin = .standard,
        pageTurnMode: PageTurnMode = .auto,
        brightness: Double = 1.0,
        lineHeight: Double = 1.6,
        paragraphSpacing: Double = 0.5
    ) {
        self.fontSize = Self.fontSizeRange.clamped(fontSize)
        self.fontFamily = fontFamily
        self.theme = theme
        self.margin = margin
        self.pageTurnMode = pageTurnMode
        self.brightness = Self.brightnessRange.clamped(brightness)
        self.lineHeight = lineHeight
        self.paragraphSpacing = paragraphSpacing
    }
}

public extension ReaderSettings {

    /// 文件级设置：未设置的项跟随全局默认。
    struct Override: Codable, Equatable, Sendable {
        public var fontSize: Int?
        public var fontFamily: ReaderFontFamily?
        public var theme: ReaderTheme?
        public var margin: ReaderMargin?
        public var pageTurnMode: PageTurnMode?
        public var brightness: Double?

        public init(
            fontSize: Int? = nil,
            fontFamily: ReaderFontFamily? = nil,
            theme: ReaderTheme? = nil,
            margin: ReaderMargin? = nil,
            pageTurnMode: PageTurnMode? = nil,
            brightness: Double? = nil
        ) {
            self.fontSize = fontSize
            self.fontFamily = fontFamily
            self.theme = theme
            self.margin = margin
            self.pageTurnMode = pageTurnMode
            self.brightness = brightness
        }

        public var isEmpty: Bool {
            fontSize == nil && fontFamily == nil && theme == nil
                && margin == nil && pageTurnMode == nil && brightness == nil
        }
    }

    /// 全局默认 + 文件级覆盖 = 当前生效值。
    func resolved(with override: Override?) -> ReaderSettings {
        guard let override, !override.isEmpty else { return self }
        return ReaderSettings(
            fontSize: override.fontSize.map { Self.fontSizeRange.clamped($0) } ?? fontSize,
            fontFamily: override.fontFamily ?? fontFamily,
            theme: override.theme ?? theme,
            margin: override.margin ?? margin,
            pageTurnMode: override.pageTurnMode ?? pageTurnMode,
            brightness: override.brightness.map { Self.brightnessRange.clamped($0) } ?? brightness,
            lineHeight: lineHeight,
            paragraphSpacing: paragraphSpacing
        )
    }

    /// 把「当前生效值」与全局默认的差异抽成覆盖项（阅读器内调整只作用于当前文件）。
    func difference(from global: ReaderSettings) -> Override {
        Override(
            fontSize: fontSize == global.fontSize ? nil : fontSize,
            fontFamily: fontFamily == global.fontFamily ? nil : fontFamily,
            theme: theme == global.theme ? nil : theme,
            margin: margin == global.margin ? nil : margin,
            pageTurnMode: pageTurnMode == global.pageTurnMode ? nil : pageTurnMode,
            brightness: brightness == global.brightness ? nil : brightness
        )
    }

    // MARK: - 逐项修改（视图层用它构造新值，不直接改属性）

    func setting(fontSize: Int) -> ReaderSettings {
        var copy = self
        copy.fontSize = Self.fontSizeRange.clamped(fontSize)
        return copy
    }

    func setting(fontFamily: ReaderFontFamily) -> ReaderSettings {
        var copy = self
        copy.fontFamily = fontFamily
        return copy
    }

    func setting(theme: ReaderTheme) -> ReaderSettings {
        var copy = self
        copy.theme = theme
        return copy
    }

    func setting(margin: ReaderMargin) -> ReaderSettings {
        var copy = self
        copy.margin = margin
        return copy
    }

    func setting(pageTurnMode: PageTurnMode) -> ReaderSettings {
        var copy = self
        copy.pageTurnMode = pageTurnMode
        return copy
    }

    func setting(brightness: Double) -> ReaderSettings {
        var copy = self
        copy.brightness = Self.brightnessRange.clamped(brightness)
        return copy
    }
}

extension ClosedRange where Bound == Int {
    func clamped(_ value: Int) -> Int { Swift.min(Swift.max(value, lowerBound), upperBound) }
}

extension ClosedRange where Bound == Double {
    func clamped(_ value: Double) -> Double { Swift.min(Swift.max(value, lowerBound), upperBound) }
}