#if !os(macOS)
import SwiftUI

/// 非阻塞提示条：操作成功的反馈不再弹 alert 打断当前阅读。
///
/// 口径：可逆的、只作告知的（已复制、已移入回收站、已保存、上次未保存的批注）用提示条；
/// 不可逆的（彻底删除、清空回收站）和必须处理的失败，仍然用 `confirmationDialog` / `alert`。
private struct NoticeBarModifier: ViewModifier {

    @Binding var message: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    Text(message)
                        .font(Tokens.textStyle(.footnote))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.thinMaterial, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(.quaternary)
                        }
                        .padding(.horizontal, 24)
                        .padding(.bottom, 28)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .onTapGesture { self.message = nil }
                        .accessibilityAddTraits(.isStaticText)
                        .task(id: message) {
                            try? await Task.sleep(for: .seconds(2.6))
                            guard !Task.isCancelled else { return }
                            withAnimation(.easeOut(duration: 0.2)) { self.message = nil }
                        }
                }
            }
            .animation(.easeOut(duration: 0.2), value: message)
    }
}

extension View {
    /// 绑定一个字符串，非空时在底部显示提示条，2.6 秒后自动消失（点一下也能收起）。
    func notice(_ message: Binding<String?>) -> some View {
        modifier(NoticeBarModifier(message: message))
    }
}
#endif
