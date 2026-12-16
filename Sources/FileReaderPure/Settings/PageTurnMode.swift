import Foundation

/// 文档 §10.1：翻页方式三档。
///
/// 放在纯逻辑层是因为 `ReaderSettings`（同样是纯逻辑）持有它；真正把档位映射到
/// `PDFDisplayMode` 的部分在 `FileReaderCore/PDF/PageModeMapping.swift`。
public enum PageTurnMode: String, CaseIterable, Codable, Sendable {
    case auto
    case scroll
    case page

    public var title: String {
        switch self {
        case .auto: return "自动"
        case .scroll: return "滚动"
        case .page: return "翻页"
        }
    }
}

public extension PageTurnMode {

    /// PDF 下该档位的实际行为说明（设置项旁边展示）。
    var pdfCapabilityNote: String? {
        switch self {
        case .auto, .scroll:
            return "PDF 为连续滚动，与 Office 预览一致"
        case .page:
            return "PDF 为单页模式，暂不支持左右滑动翻页"
        }
    }

    /// 三档之间切换后需要重置缩放，否则沿用旧模式的缩放比例。
    var requiresLayoutReset: Bool { true }
}