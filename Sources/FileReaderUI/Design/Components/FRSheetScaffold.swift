#if !os(macOS)
import SwiftUI

/// sheet 外壳：标题 + 取消 / 确认 + 内容。
///
/// 重命名、批量重命名、密码、信息、移动到这 5 个面板原本各自写一遍
/// `NavigationStack` + `navigationBarTitleDisplayMode(.inline)` + 两个 `ToolbarItem`，
/// 按钮文案、禁用条件、取消动作用法各写一次。这里收成一处：
/// - `cancelTitle` 传 nil 表示没有取消按钮（信息面板只有「完成」）；
/// - `confirmTitle` 传 nil 表示没有右上角动作（移动到只有「取消」）；
/// - `confirmDisabled` 统一控制右上角的可用性。
struct FRSheetScaffold<Content: View>: View {

    let title: String
    var cancelTitle: String? = "取消"
    var confirmTitle: String? = nil
    var confirmDisabled: Bool = false
    /// 取消时除了关闭面板还要做别的事（比如关掉整个阅读器）就传这里
    var onCancel: (() -> Void)? = nil
    var onConfirm: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            content()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let cancelTitle {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(cancelTitle) {
                                if let onCancel {
                                    onCancel()
                                } else {
                                    dismiss()
                                }
                            }
                        }
                    }
                    if let confirmTitle {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(confirmTitle) { onConfirm?() }
                                .disabled(confirmDisabled)
                        }
                    }
                }
        }
    }
}
#endif
