import SwiftUI

/// 分享面板的载荷包装，`sheet(item:)` 需要 `Identifiable`。
struct SharePayload: Identifiable {
    let id = UUID()
    let url: URL
}

#if os(iOS)
import UIKit

/// 系统分享面板。导出的是沙盒里的文件副本，不是「另存到别处」，不改动原文件。
struct ShareSheet: UIViewControllerRepresentable {

    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

#else

struct ShareSheet: View {
    let url: URL

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.and.arrow.up")
                .font(.largeTitle)
            Text("当前平台不支持系统分享面板")
                .font(Tokens.textStyle(.body))
            Text(url.lastPathComponent)
                .font(Tokens.textStyle(.footnote))
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(minWidth: 280, minHeight: 200)
    }
}

#endif