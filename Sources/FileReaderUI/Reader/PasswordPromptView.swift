#if !os(macOS)
import SwiftUI

/// 加密 PDF 的密码面板（文档 §13.3 验证边界）。
///
/// 密码错误留在本面板内重试，不退出阅读器；取消则关闭阅读器，
/// 因为锁着的文档没有可读内容，留在「需要密码」空页上没有意义。
struct PasswordPromptView: View {

    let fileName: String
    /// 返回 true 表示解锁成功，面板自动收起。
    let onUnlock: (String) -> Bool
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var error: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("打开密码", text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .focused($isFocused)
                        .onSubmit(attempt)
                } header: {
                    Text(fileName)
                        .lineLimit(2)
                } footer: {
                    Text(error ?? "这个 PDF 受密码保护，输入打开密码后继续阅读。")
                        .foregroundStyle(error == nil ? Color.secondary : Color.red)
                }
            }
            .navigationTitle("需要密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        onCancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("解锁", action: attempt)
                        .disabled(password.isEmpty)
                }
            }
            .onAppear { isFocused = true }
        }
        .interactiveDismissDisabled()
    }

    private func attempt() {
        guard !password.isEmpty else { return }
        if onUnlock(password) {
            dismiss()
        } else {
            error = "密码不正确，请重试"
        }
    }
}
#endif
