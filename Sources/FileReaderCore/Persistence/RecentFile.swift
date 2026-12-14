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

    public init(
        relativePath: String,
        displayName: String,
        lastOpenedAt: Date = Date(),
        lastPageIndex: Int = 0,
        pageCount: Int = 0,
        byteSize: Int64 = 0
    ) {
        self.relativePath = relativePath
        self.displayName = displayName
        self.lastOpenedAt = lastOpenedAt
        self.lastPageIndex = lastPageIndex
        self.pageCount = pageCount
        self.byteSize = byteSize
    }
}

public extension RecentFile {

    var hasProgress: Bool { pageCount > 0 }

    /// 0…1。第 1 页算作「已读到 1/pageCount」，不是 0，避免刚打开就显示 0%。
    var progress: Double {
        guard pageCount > 0 else { return 0 }
        let current = min(max(lastPageIndex + 1, 1), pageCount)
        return Double(current) / Double(pageCount)
    }

    var progressDescription: String {
        guard pageCount > 0 else { return "" }
        return "\(Int((progress * 100).rounded()))%"
    }

    var pageDescription: String {
        guard pageCount > 0 else { return "" }
        return "第 \(lastPageIndex + 1) / \(pageCount) 页"
    }
}