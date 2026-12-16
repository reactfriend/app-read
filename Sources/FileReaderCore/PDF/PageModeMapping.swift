import Foundation
import FileReaderPure

#if canImport(PDFKit)
import PDFKit
#endif

/// 文档 §10.1：翻页方式三档。PDF 只有连续 / 非连续两种语义，映射必须写死且对外说明。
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

#if canImport(PDFKit)
public extension PageTurnMode {

    var pdfDisplayMode: PDFDisplayMode {
        switch self {
        case .auto, .scroll:
            return .singlePageContinuous
        case .page:
            return .singlePage
        }
    }

    /// 切换档位后必须执行的动作：重置自适应缩放并重排文档视图。
    @MainActor
    func apply(to pdfView: PDFView) {
        pdfView.displayMode = pdfDisplayMode
        pdfView.autoScales = true
        pdfView.layoutDocumentView()
    }
}
#endif