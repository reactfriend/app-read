import Foundation

#if canImport(PDFKit)
import PDFKit

/// PDF 文本抽取，只服务全局搜索的内容匹配（文档 §5）。
///
/// 只抽前若干页：搜索要的是「这本书里有没有提到这个词」，不是全文索引；
/// 整本抽会在大文件上把搜索拖成秒级。
public enum PDFTextExtractor {

    public static let defaultPageLimit = 20

    /// 抽取失败（加密、损坏、非 PDF）返回 nil，由调用方当作「该文件不参与内容搜索」。
    public static func text(at url: URL, pageLimit: Int = defaultPageLimit) -> String? {
        guard let document = PDFDocument(url: url) else { return nil }
        if document.isLocked {
            guard document.unlock(withPassword: "") else { return nil }
        }
        guard document.pageCount > 0 else { return nil }

        let upper = min(document.pageCount, max(1, pageLimit))
        var parts: [String] = []
        for index in 0..<upper {
            guard let page = document.page(at: index), let text = page.string else { continue }
            parts.append(text)
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "\n")
    }

    /// 单页正文（朗读 T8 用）：按页取，避免一次抽出整本把内存拉高。
    public static func pageText(in document: PDFDocument, at index: Int) -> String? {
        guard index >= 0, index < document.pageCount, let page = document.page(at: index) else {
            return nil
        }
        return page.string
    }
}
#endif
