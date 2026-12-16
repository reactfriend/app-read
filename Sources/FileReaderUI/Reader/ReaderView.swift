import SwiftUI
import FileReaderCore

/// 阅读器容器（文档 §3 三级页）：先判格式，再交给对应阅读器。
///
/// 路由决策在 `FileRoute`（Core，可单测），这里只做映射，
/// 因此 `LibraryView` / `RecentView` 点文件时统一进 `ReaderView`，不需要各自判断扩展名。
///
/// 「最近阅读」由真正渲染成功的那一层记录（PDF 读到文档后、QuickLook 能预览时），
/// 容器本身不写——否则打开一个不支持的格式也会被记成读过。
public struct ReaderView: View {

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var body: some View {
        routed
    }

    @ViewBuilder
    private var routed: some View {
        switch FileRoute.resolve(for: fileURL) {
        case .pdf:
            PDFReaderView(fileURL: fileURL)

        case .quickLook, .archive:
            // §8.1 的 P0：Office / TXT / 未知格式都交给系统 QuickLook。
            // ZIP 先用 QuickLook 只读查看包内列表，解压能力由后续 ZipBrowserView 承担。
            QuickLookReaderView(fileURL: fileURL)

        case .book:
            UnsupportedFormatView(fileName: fileURL.lastPathComponent)
        }
    }
}

/// EPUB / MOBI / AZW3：渲染引擎（Readium / Foliate-js）尚未接入，给明确提示。
private struct UnsupportedFormatView: View {

    let fileName: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label("暂不支持阅读该格式", systemImage: "book.closed")
            } description: {
                Text("「\(fileName)」是电子书格式，渲染引擎还在接入中。PDF 与 Office 文档现在可以打开。")
            }
            .navigationTitle(fileName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回") { dismiss() }
                }
            }
        }
    }
}