#if !os(macOS)
import SwiftUI

/// 整页加载态：居中大号转圈，可选一句文案。
///
/// 文件库冷启动、移动到面板的候选加载原来是两处各写一遍
/// `ProgressView().controlSize(.large).frame(maxWidth:maxHeight:)`。
struct FRLoadingView: View {

    var title: String? = nil

    var body: some View {
        Group {
            if let title {
                ProgressView(title)
            } else {
                ProgressView()
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel(Text(title ?? "加载中"))
    }
}
#endif
