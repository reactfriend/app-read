import Foundation

/// 文档 §3 / §8.1：按格式决定「点开文件后进哪个阅读器」。
///
/// 这一层是纯逻辑，放在 Core 里是为了可单测——Windows 上没有 SwiftUI 也能验证路由决策。
/// 视图只负责把 `FileRoute` 映射到具体页面，不自己判断扩展名。
public enum FileRoute: String, Equatable, Sendable {
    /// PDFKit 闭环：阅读 + 批注。
    case pdf
    /// 纯文本（TXT / 日志 / Markdown 源码）：原生分页阅读（文档 §9），不再走 QuickLook。
    case text
    /// QuickLook 预览（Office、未知格式兜底），§8.1 的 P0。
    case quickLook
    /// ZIP：V1.0 先用 QuickLook 只读浏览包内列表，解压能力留给 ZipBrowserView。
    case archive
    /// EPUB：Readium swift-toolkit 渲染（文档 §9）。
    case epub
    /// MOBI / AZW3 / FB2：Foliate-js 引擎尚未接入，给明确提示而不是「无法打开」。
    case book
}

public extension FileRoute {

    /// 按扩展名判定。大小写不敏感；无扩展名、未知扩展名都走 QuickLook 兜底。
    static func resolve(pathExtension: String?) -> FileRoute {
        guard let raw = pathExtension?.lowercased(), !raw.isEmpty else { return .quickLook }
        switch raw {
        case "pdf":
            return .pdf
        case "txt", "text", "log", "md":
            // 文档 §9：TXT 要字号、主题、进度，所以走原生阅读器。
            // Markdown / 日志本质也是纯文本，按源码显示比 QuickLook 只能看不能调更好用。
            return .text
        case "epub":
            return .epub
        case "mobi", "azw", "azw3", "fb2":
            return .book
        case "zip":
            return .archive
        default:
            return .quickLook
        }
    }

    static func resolve(for url: URL) -> FileRoute {
        resolve(pathExtension: url.pathExtension)
    }
}