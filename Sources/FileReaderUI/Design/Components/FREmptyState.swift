#if !os(macOS)
import SwiftUI

/// 空态：图标 + 标题 + 一句说明（可选一个动作按钮）。
///
/// 包在系统的 `ContentUnavailableView` 外面，只为把 5 处调用收成同一套参数，
/// 并统一 24pt 上下留白——原来每处都手写 `.padding(.vertical, 24)`。
struct FREmptyState: View {

    let title: String
    let systemImage: String
    let message: String
    /// 有动作时（比如「重试」）传入，没有就只显示说明
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var verticalPadding: CGFloat = Tokens.Spacing.xl

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action)
            }
        }
        .padding(.vertical, verticalPadding)
    }
}
#endif
