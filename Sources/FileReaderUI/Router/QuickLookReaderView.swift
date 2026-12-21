#if !os(macOS)
import SwiftUI
import QuickLook
import SwiftData
import FileReaderCore

/// 文档 §8.1：非 PDF 文件的 P0 预览通路。
///
/// 用单 item 模式包装 `QLPreviewController`：Office、TXT、图片、未知格式都由系统负责渲染，
/// 「用其他 App 打开」「分享」是系统内建能力，这里不重复实现。
public struct QuickLookReaderView: View {

    public let fileURL: URL

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var body: some View {
        NavigationStack {
            QuickLookPreview(url: fileURL)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(fileURL.lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                    }
                }
        }
        // 只有「打开系统就能预览」的格式才记最近阅读，打不开的不留记录
        .task {
            let item = fileURL as NSURL
            guard QLPreviewController.canPreview(item) else { return }
            ReaderSessionStore(context: modelContext).markOpened(fileURL: fileURL)
        }
    }
}

private struct QuickLookPreview: UIViewControllerRepresentable {

    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        context.coordinator.url = url
        controller.reloadData()
    }

    /// 只有一项：当前场景永远是「打开单个文件」，不用多 item 模式。
    final class Coordinator: NSObject, QLPreviewControllerDataSource {

        var url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

#else

/// macOS 占位：QuickLook 在 macOS 走 `QLPreviewPanel`，本工程只发 iOS，不实现。
public struct QuickLookReaderView: View {

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var body: some View {
        ContentUnavailableView(
            "需要在 iOS 运行",
            systemImage: "iphone",
            description: Text("QuickLook 预览只在 iOS 上可用")
        )
    }
}

#endif