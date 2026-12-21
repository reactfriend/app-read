#if !os(macOS)
import SwiftUI

/// 分享面板的载荷包装，`sheet(item:)` 需要 `Identifiable`。
/// 支持单文件（行菜单「导出」）与多选批量分享。
struct SharePayload: Identifiable {
    let id = UUID()
    let urls: [URL]

    init(url: URL) {
        self.urls = [url]
    }

    init(urls: [URL]) {
        self.urls = urls
    }
}

#if os(iOS)
import UIKit

/// 系统分享面板。导出的是沙盒里的文件副本，不是「另存到别处」，不改动原文件。
struct ShareSheet: UIViewControllerRepresentable {

    let urls: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

#else

struct ShareSheet: View {
    let urls: [URL]

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.and.arrow.up")
                .font(.largeTitle)
            Text("当前平台不支持系统分享面板")
                .font(Tokens.textStyle(.body))
            Text(urls.map(\.lastPathComponent).joined(separator: "、"))
                .font(Tokens.textStyle(.footnote))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(minWidth: 280, minHeight: 200)
    }
}

#endif
#endif
