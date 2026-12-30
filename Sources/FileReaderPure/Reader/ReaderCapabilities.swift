import Foundation

/// 阅读器能力表（`docs/技术选型与竞品对照.md` T5）。
///
/// 三个阅读器今天各自拼工具条，差异散在视图里（「显示注释仅 PDF」「EPUB 没有画线」）。
/// 这里把差异收成数据：视图只声明**自己支持哪些能力**，工具条项由能力表 + 当前状态生成。
///
/// 放纯逻辑层是为了能在 Windows 上单测「哪个引擎出哪几项」，
/// 视图层只负责把这些项画成 44pt 按钮。
public struct ReaderCapabilities: OptionSet, Hashable, Sendable {

    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// 字号 / 版式。
    public static let textSettings = ReaderCapabilities(rawValue: 1 << 0)
    /// 目录。
    public static let outline = ReaderCapabilities(rawValue: 1 << 1)
    /// 全文搜索。
    public static let search = ReaderCapabilities(rawValue: 1 << 2)
    /// 画线（TXT 按段落、PDF 手写）。
    public static let highlight = ReaderCapabilities(rawValue: 1 << 3)
    /// PDF 注释显隐。
    public static let annotations = ReaderCapabilities(rawValue: 1 << 4)
    /// 书签面板（TXT / PDF）或书签列表（EPUB）。
    public static let bookmarks = ReaderCapabilities(rawValue: 1 << 5)
    /// 「一按即加/删当前页书签」——只有 EPUB 的流式定位能这么用。
    public static let bookmarkToggle = ReaderCapabilities(rawValue: 1 << 6)
    /// 朗读（T8 / U6）。入口放工具条内，不做悬浮球（避免遮挡正文）。
    public static let listen = ReaderCapabilities(rawValue: 1 << 7)

    /// TXT：字号 / 目录 / 搜索 / 画线 / 朗读 / 书签。
    public static let text: ReaderCapabilities = [.textSettings, .outline, .search, .highlight, .listen, .bookmarks]
    /// PDF：在 TXT 基础上多「显示注释」。
    public static let pdf: ReaderCapabilities = [.textSettings, .outline, .search, .highlight, .listen, .annotations, .bookmarks]
    /// EPUB：没有自绘画线，多一个「一按即加书签」（流式定位没有页码可画）。
    /// EPUB 暂不接朗读：Readium 的正文要按 Locator 逐段取，等 T6 的按需解析一起做。
    public static let epub: ReaderCapabilities = [.textSettings, .outline, .search, .bookmarkToggle, .bookmarks]

    public static func standard(for engine: ReadingAnchor.Engine) -> ReaderCapabilities {
        switch engine {
        case .text: return .text
        case .pdf: return .pdf
        case .epub: return .epub
        }
    }
}

/// 工具条上的一项。纯数据，视图不判断格式。
public struct ReaderToolbarItem: Identifiable, Equatable, Sendable {

    public enum Kind: String, CaseIterable, Sendable {
        case textSettings
        case outline
        case search
        case highlight
        case annotations
        case bookmarks
        case bookmarkToggle
        case listen
    }

    public let kind: Kind
    /// 无障碍标签，也是长按提示。
    public let title: String
    public let systemImage: String
    public let isEnabled: Bool
    /// 当前处于「已开启」态（画线模式）：视图据此画实心胶囊。
    public let isEmphasized: Bool

    public init(kind: Kind, title: String, systemImage: String, isEnabled: Bool = true, isEmphasized: Bool = false) {
        self.kind = kind
        self.title = title
        self.systemImage = systemImage
        self.isEnabled = isEnabled
        self.isEmphasized = isEmphasized
    }

    public var id: Kind { kind }
}

/// 生成工具条项时视图要交代的状态。
public struct ReaderToolbarState: Equatable, Sendable {

    /// 当前页 / 当前位置是否已加书签。
    public var isBookmarked: Bool
    /// TXT 画线模式是否开着。
    public var isHighlightActive: Bool
    /// PDF 手写是否进行中。
    public var isInking: Bool
    /// PDF 注释是否可见。
    public var annotationsVisible: Bool
    /// 目录有没有内容（EPUB 解析失败时为空）。
    public var isOutlineEnabled: Bool
    /// 有没有书签可列（EPUB 书签列表）。
    public var isBookmarksEnabled: Bool
    /// 正在朗读（T8）：工具条那一项要变成「停止朗读」并画实心。
    public var isSpeaking: Bool

    public init(
        isBookmarked: Bool = false,
        isHighlightActive: Bool = false,
        isInking: Bool = false,
        annotationsVisible: Bool = true,
        isOutlineEnabled: Bool = true,
        isBookmarksEnabled: Bool = true,
        isSpeaking: Bool = false
    ) {
        self.isBookmarked = isBookmarked
        self.isHighlightActive = isHighlightActive
        self.isInking = isInking
        self.annotationsVisible = annotationsVisible
        self.isOutlineEnabled = isOutlineEnabled
        self.isBookmarksEnabled = isBookmarksEnabled
        self.isSpeaking = isSpeaking
    }
}

public enum ReaderToolbar {

    /// 阅读页工具条分成两区（2026-12-30 布局调整）：
    /// - 顶部**长期固定**：左「返回 + 目录」、中「文件名」、右「搜索 + 书签」——定位类动作一直在手边；
    /// - 底部随点按显隐：「其他功能」——字号、画线、注释、朗读、加书签。
    ///
    /// 分区写在这里而不是各视图里：哪个引擎的哪一项在上 / 在下只有一处答案。
    public enum Area: String, Sendable {
        case top
        case bottom
    }

    /// 顶部那三格（从左到右：目录、搜索、书签）。返回与文件名由视图自己画，不算工具条项。
    public static let topKinds: [ReaderToolbarItem.Kind] = [.outline, .search, .bookmarks]

    public static func area(for kind: ReaderToolbarItem.Kind) -> Area {
        topKinds.contains(kind) ? .top : .bottom
    }

    /// 能力表 → 顶部固定区的项（顺序即显示顺序）。
    public static func topItems(
        _ capabilities: ReaderCapabilities,
        engine: ReadingAnchor.Engine,
        state: ReaderToolbarState
    ) -> [ReaderToolbarItem] {
        items(capabilities, engine: engine, state: state).filter { area(for: $0.kind) == .top }
    }

    /// 能力表 → 底部「其他功能」的项。
    public static func bottomItems(
        _ capabilities: ReaderCapabilities,
        engine: ReadingAnchor.Engine,
        state: ReaderToolbarState
    ) -> [ReaderToolbarItem] {
        items(capabilities, engine: engine, state: state).filter { area(for: $0.kind) == .bottom }
    }

    /// 能力表 → 工具条项，顺序即显示顺序（字号、目录、搜索、画线、朗读、注释、书签）。
    public static func items(
        _ capabilities: ReaderCapabilities,
        engine: ReadingAnchor.Engine,
        state: ReaderToolbarState
    ) -> [ReaderToolbarItem] {
        let order: [ReaderToolbarItem.Kind] = [
            .textSettings, .outline, .search, .highlight, .listen,
            .annotations, .bookmarkToggle, .bookmarks
        ]
        return order
            .filter { kind in capabilities.contains(capability(for: kind)) }
            .map { item(kind: $0, engine: engine, state: state) }
    }

    /// 单项定义：同一项在不同引擎上的差异只写在这里。
    public static func item(
        kind: ReaderToolbarItem.Kind,
        engine: ReadingAnchor.Engine,
        state: ReaderToolbarState
    ) -> ReaderToolbarItem {
        switch kind {
        case .textSettings:
            return ReaderToolbarItem(kind: kind, title: "字号大小", systemImage: "textformat.size")

        case .outline:
            return ReaderToolbarItem(
                kind: kind,
                title: "目录",
                // PDF 的目录是「分段目录」，用 indent 版图标区分（沿用既有视觉）
                systemImage: engine == .pdf ? "list.bullet.indent" : "list.bullet",
                isEnabled: state.isOutlineEnabled
            )

        case .search:
            return ReaderToolbarItem(kind: kind, title: "搜索", systemImage: "magnifyingglass")

        case .highlight:
            if engine == .pdf {
                return ReaderToolbarItem(
                    kind: kind,
                    title: state.isInking ? "结束画线" : "画线",
                    systemImage: state.isInking ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle"
                )
            }
            return ReaderToolbarItem(
                kind: kind,
                title: state.isHighlightActive ? "画线（已开启，点段落画线）" : "画线",
                systemImage: "highlighter",
                isEmphasized: state.isHighlightActive
            )

        case .annotations:
            return ReaderToolbarItem(
                kind: kind,
                title: state.annotationsVisible ? "隐藏注释" : "显示注释",
                systemImage: state.annotationsVisible ? "eye.slash" : "eye"
            )

        case .bookmarkToggle:
            return ReaderToolbarItem(
                kind: kind,
                title: state.isBookmarked ? "取消书签" : "加书签",
                systemImage: state.isBookmarked ? "bookmark.fill" : "bookmark"
            )

        case .bookmarks:
            if engine == .epub {
                return ReaderToolbarItem(
                    kind: kind,
                    title: "书签列表",
                    systemImage: "bookmark.circle",
                    isEnabled: state.isBookmarksEnabled
                )
            }
            return ReaderToolbarItem(
                kind: kind,
                title: state.isBookmarked ? "书签（当前页已加）" : "书签",
                systemImage: state.isBookmarked ? "bookmark.fill" : "bookmark"
            )

        case .listen:
            return ReaderToolbarItem(
                kind: kind,
                title: state.isSpeaking ? "停止朗读" : "朗读本页",
                systemImage: state.isSpeaking ? "stop.circle.fill" : "speaker.wave.2",
                isEmphasized: state.isSpeaking
            )
        }
    }

    static func capability(for kind: ReaderToolbarItem.Kind) -> ReaderCapabilities {
        switch kind {
        case .textSettings: return .textSettings
        case .outline: return .outline
        case .search: return .search
        case .highlight: return .highlight
        case .annotations: return .annotations
        case .bookmarks: return .bookmarks
        case .bookmarkToggle: return .bookmarkToggle
        case .listen: return .listen
        }
    }
}
