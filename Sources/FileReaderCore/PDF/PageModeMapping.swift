import Foundation
import FileReaderPure

#if canImport(PDFKit)
import PDFKit

/// 档位 → PDFKit 的实际映射。`PageTurnMode` 本体在纯逻辑层
/// （`Sources/FileReaderPure/Settings/PageTurnMode.swift`）。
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