import Foundation
import ReadiumShared
import ReadiumStreamer
import FileReaderPure

/// 打开一本 EPUB，拿到 Readium 的 `Publication`（文档 §9）。
///
/// 只做「文件 → Publication」这一步：不碰 UI、不碰续读记录，
/// 这样打开失败的错误文案可以集中在一处，阅读器和测试都能复用。
enum EpubDocument {

    enum Failure: LocalizedError {
        /// 路径不是合法 file URL（沙盒外的临时 URL、被删掉的文件）
        case notFileURL
        case asset(AssetRetrieveURLError)
        case opening(PublicationOpenError)
        case restricted
        case navigator(Error)

        var errorDescription: String? {
            switch self {
            case .notFileURL:
                return "这个 EPUB 的路径无效，可能已被移动或删除。"
            case .asset:
                return "读不到文件内容，EPUB 可能已损坏。"
            case .opening(.formatNotSupported):
                return "这个文件不是可识别的 EPUB，或者它的目录结构不完整。"
            case .opening:
                return "EPUB 解析失败，文件可能已损坏或被加密。"
            case .restricted:
                return "这本 EPUB 受版权保护，当前版本无法打开。"
            case .navigator:
                return "EPUB 渲染失败，请稍后重试。"
            }
        }
    }

    static func open(url: URL) async throws -> Publication {
        guard let fileURL = FileURL(url: url) else { throw Failure.notFileURL }

        // 本地文件也要 httpClient：Readium 的 parser 走同一套资源抽象
        let httpClient = DefaultHTTPClient()
        let assetRetriever = AssetRetriever(httpClient: httpClient)
        let parser = DefaultPublicationParser(
            httpClient: httpClient,
            assetRetriever: assetRetriever,
            pdfFactory: PDFKitPDFDocumentFactory()
        )
        let opener = PublicationOpener(parser: parser)

        let asset: Asset
        switch await assetRetriever.retrieve(url: fileURL) {
        case let .success(retrieved):
            asset = retrieved
        case let .failure(error):
            throw Failure.asset(error)
        }

        switch await opener.open(asset: asset, allowUserInteraction: false) {
        case let .success(publication):
            return publication
        case let .failure(error):
            throw Failure.opening(error)
        }
    }

    /// 续读位置的 JSON → Readium `Locator`。
    /// 解不出来返回 nil，调用方按比例或不定位处理，不抛错打断阅读。
    static func locator(fromJSON json: String?) -> Locator? {
        guard let json else { return nil }
        return try? Locator(jsonString: json)
    }

    /// `Locator` → 纯层的 `EpubLocation`（保存用）。
    static func location(from locator: Locator) -> EpubLocation? {
        let json = try? locator.jsonString()
        return EpubLocation(
            locatorJSON: json,
            totalProgression: locator.locations.totalProgression
        )
    }

    /// 只有比例、没有精确位置时，按 `positions` 找最接近的一处。
    /// 解析顺序：精确位置（并让引擎归一化校验一遍）→ 整本书比例 → 不定位（从头开始）。
    static func locator(for location: EpubLocation, in publication: Publication) async -> Locator? {
        if let saved = locator(fromJSON: location.locatorJSON),
           let normalized = await publication.locate(saved) {
            return normalized
        }
        guard location.totalProgression > 0 else { return nil }
        return await publication.locate(progression: location.totalProgression)
    }
}
