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
    public static let lineHeightRange = 1.0...3.0
    public static let paragraphSpacingRange = 0.0...2.0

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
        self.lineHeight = Self.lineHeightRange.clamped(lineHeight)
        self.paragraphSpacing = Self.paragraphSpacingRange.clamped(paragraphSpacing)
    }
}

public extension ReaderSettings {

    /// 文件级设置：未设置的项跟随全局默认。
    /// 行距 / 段距也要能被文件覆盖：版式预设（U3）会一起改行距，
    /// 只存字号的话重开文件会退回全局行距，版式跟当时看到的不一样。
    struct Override: Codable, Equatable, Sendable {
        public var fontSize: Int?
        public var fontFamily: ReaderFontFamily?
        public var theme: ReaderTheme?
        public var margin: ReaderMargin?
        public var pageTurnMode: PageTurnMode?
        public var brightness: Double?
        public var lineHeight: Double?
        public var paragraphSpacing: Double?

        public init(
            fontSize: Int? = nil,
            fontFamily: ReaderFontFamily? = nil,
            theme: ReaderTheme? = nil,
            margin: ReaderMargin? = nil,
            pageTurnMode: PageTurnMode? = nil,
            brightness: Double? = nil,
            lineHeight: Double? = nil,
            paragraphSpacing: Double? = nil
        ) {
            self.fontSize = fontSize
            self.fontFamily = fontFamily
            self.theme = theme
            self.margin = margin
            self.pageTurnMode = pageTurnMode
            self.brightness = brightness
            self.lineHeight = lineHeight
            self.paragraphSpacing = paragraphSpacing
        }

        public var isEmpty: Bool {
            fontSize == nil && fontFamily == nil && theme == nil
                && margin == nil && pageTurnMode == nil && brightness == nil
                && lineHeight == nil && paragraphSpacing == nil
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
            lineHeight: override.lineHeight.map { Self.lineHeightRange.clamped($0) } ?? lineHeight,
            paragraphSpacing: override.paragraphSpacing.map { Self.paragraphSpacingRange.clamped($0) } ?? paragraphSpacing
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
            brightness: brightness == global.brightness ? nil : brightness,
            lineHeight: abs(lineHeight - global.lineHeight) < 0.0001 ? nil : lineHeight,
            paragraphSpacing: abs(paragraphSpacing - global.paragraphSpacing) < 0.0001 ? nil : paragraphSpacing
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

// MARK: - 版式预设（U3）

/// 一键版式（`docs/技术选型与竞品对照.md` U3，参考 Kindle 的 Compact / Standard / Large / Low Vision）。
///
/// 预设只动「字号 + 行距 + 页边距」这一组互相影响的参数；主题、亮度、翻页方式不碰——
/// 那几项和光线、设备、习惯有关，不该被「换个版式」顺手改掉。
/// 用户逐项微调后就不再等于任何预设（`layoutPreset` 返回 nil），界面据此不硬套选中态。
public enum ReaderLayoutPreset: String, CaseIterable, Codable, Sendable {
    /// 紧凑：一屏塞更多字，适合熟悉内容后快速重读。
    case compact
    /// 标准：默认值。
    case standard
    /// 大字：弱视 / 远距离。
    case large
    /// 大字高对比：字更大、行距更松、留白更宽。
    case largeContrast

    public var title: String {
        switch self {
        case .compact: return "紧凑"
        case .standard: return "标准"
        case .large: return "大字"
        case .largeContrast: return "特大字"
        }
    }

    public var fontSize: Int {
        switch self {
        case .compact: return 15
        case .standard: return 17
        case .large: return 21
        case .largeContrast: return 25
        }
    }

    public var lineHeight: Double {
        switch self {
        case .compact: return 1.45
        case .standard: return 1.6
        case .large: return 1.7
        case .largeContrast: return 1.8
        }
    }

    public var margin: ReaderMargin {
        switch self {
        case .compact: return .narrow
        case .standard: return .standard
        case .large: return .standard
        case .largeContrast: return .wide
        }
    }

    /// 逐项对应的说明，面板上做辅助文案。
    public var detail: String {
        "\(fontSize) 磅 · 行距 \(String(format: "%.2g", lineHeight)) · \(margin.title)边距"
    }
}

public extension ReaderSettings {

    func applying(_ preset: ReaderLayoutPreset) -> ReaderSettings {
        ReaderSettings(
            fontSize: preset.fontSize,
            fontFamily: fontFamily,
            theme: theme,
            margin: preset.margin,
            pageTurnMode: pageTurnMode,
            brightness: brightness,
            lineHeight: preset.lineHeight,
            paragraphSpacing: paragraphSpacing
        )
    }

    /// 当前参数恰好等于哪个预设；逐项改过就不属于任何预设。
    var layoutPreset: ReaderLayoutPreset? {
        ReaderLayoutPreset.allCases.first { preset in
            fontSize == preset.fontSize
                && abs(lineHeight - preset.lineHeight) < 0.0001
                && margin == preset.margin
        }
    }
}