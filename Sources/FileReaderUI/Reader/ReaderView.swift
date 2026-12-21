#if !os(macOS)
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

    @MainActor
    @ViewBuilder
    private var routed: some View {
        switch FileRoute.resolve(for: fileURL) {
        case .pdf:
            PDFReaderView(fileURL: fileURL)

        case .quickLook, .archive:
            // §8.1 的 P0：Office / TXT / 未知格式都交给系统 QuickLook。
            // ZIP 先用 QuickLook 只读查看包内列表，解压能力由后续 ZipBrowserView 承担。
            QuickLookReaderView(fileURL: fileURL)

        case .epub:
            // 引擎在 iOS-only 子包里，经工厂注册进来（见 `EpubReaderFactory`）
            if let reader = EpubReaderFactory.makeView(for: fileURL) {
                reader
            } else {
                EpubEngineMissingView(fileName: fileURL.lastPathComponent)
            }

        case .book:
            UnsupportedFormatView(fileName: fileURL.lastPathComponent)
        }
    }
}

/// EPUB 引擎未注册（macOS 构建 / 子包未链接）。这不是「格式不支持」，是装配缺失，文案要区分开。
private struct EpubEngineMissingView: View {

    let fileName: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label("EPUB 引擎未加载", systemImage: "books.vertical")
            } description: {
                Text("「\(fileName)」需要 Readium 渲染，当前构建没有链接 EPUB 组件。真机与 iOS 模拟器构建会正常打开。")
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

/// MOBI / AZW3 / FB2：Foliate-js 引擎尚未接入，给明确提示。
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
#endif
