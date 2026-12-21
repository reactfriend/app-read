import Foundation
import SwiftData

/// 文档 §5「最近阅读」：真实打开记录，不是「按修改时间猜」。
///
/// 主键是相对文件库根的路径；改名 / 移动后旧记录会在启动对账时清掉，
/// 不做「按内容指纹追踪」，避免把两本同名同大小的文件认成一本。
@Model
public final class RecentFile {

    @Attribute(.unique) public var relativePath: String
    public var displayName: String
    public var lastOpenedAt: Date
    /// 0-based；页面类型才有意义，文本类保持 0。
    public var lastPageIndex: Int
    /// 总页数；0 表示「该格式不提供页码」（QuickLook 预览的 Office / TXT）。
    public var pageCount: Int
    public var byteSize: Int64
    /// EPUB 精确位置（Readium `Locator` 的 JSON）。非 EPUB 恒为 nil。
    public var epubLocatorJSON: String?
    /// EPUB 整本书进度 0…1；JSON 失效时靠它按比例回去。非 EPUB 恒为 nil。
    public var totalProgression: Double?

    public init(
        relativePath: String,
        displayName: String,
        lastOpenedAt: Date = Date(),
        lastPageIndex: Int = 0,
        pageCount: Int = 0,
        byteSize: Int64 = 0,
        epubLocatorJSON: String? = nil,
        totalProgression: Double? = nil
    ) {
        self.relativePath = relativePath
        self.displayName = displayName
        self.lastOpenedAt = lastOpenedAt
        self.lastPageIndex = lastPageIndex
        self.pageCount = pageCount
        self.byteSize = byteSize
        self.epubLocatorJSON = epubLocatorJSON
        self.totalProgression = totalProgression
    }
}

public extension RecentFile {

    var isEpub: Bool { relativePath.lowercased().hasSuffix(".epub") }

    /// 「有进度可显示」：分页格式看页数，EPUB 看比例。
    var hasProgress: Bool { pageCount > 0 || totalProgression != nil }

    /// 0…1。第 1 页算作「已读到 1/pageCount」，不是 0，避免刚打开就显示 0%。
    /// EPUB 无页码，用整本书比例。
    var progress: Double {
        guard pageCount > 0 else { return totalProgression ?? 0 }
        let current = min(max(lastPageIndex + 1, 1), pageCount)
        return Double(current) / Double(pageCount)
    }

    var progressDescription: String {
        guard hasProgress else { return "" }
        return "\(Int((progress * 100).rounded()))%"
    }

    /// 页数描述只对分页格式成立；EPUB 返回空串，由 `progressDescription` 表达进度。
    var pageDescription: String {
        guard pageCount > 0 else { return "" }
        return "第 \(lastPageIndex + 1) / \(pageCount) 页"
    }
}