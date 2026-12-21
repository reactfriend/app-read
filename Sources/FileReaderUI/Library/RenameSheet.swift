#if !os(macOS)
import SwiftUI
import FileReaderCore

/// 重命名面板。
///
/// 两个决定放在这个 sheet 里完成，不再回到父视图弹第二个对话框：
/// - 校验失败（空名、非法字符、超长）就地显示原因，不关闭；
/// - 改了后缀先弹一次风险确认，用户确认后才回调父视图执行。
struct RenameSheet: View {

    let originalName: String
    let isDirectory: Bool
    let onCommit: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var errorText: String?
    @State private var confirmExtension = false
    @FocusState private var isFocused: Bool

    init(originalName: String, isDirectory: Bool, onCommit: @escaping (String) -> Void) {
        self.originalName = originalName
        self.isDirectory = isDirectory
        self.onCommit = onCommit
        _text = State(initialValue: originalName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名称", text: $text)
                        .focused($isFocused)
                        .submitLabel(.done)
                        .onSubmit { commit() }
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } footer: {
                    if let errorText {
                        Text(errorText)
                            .foregroundStyle(.red)
                    } else {
                        Text("最多 80 个字符，不能包含 / \\ : * ? \" < > |")
                    }
                }
            }
            .navigationTitle("重命名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") { commit() }
                        .disabled(trimmed == originalName)
                }
            }
            .confirmationDialog(
                extensionChangeTitle,
                isPresented: $confirmExtension,
                titleVisibility: .visible
            ) {
                Button("仍然修改", role: .destructive) { finish() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("系统按扩展名决定用什么方式打开，改错后缀可能导致文件无法打开")
            }
            .onAppear { isFocused = true }
        }
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var oldExtension: String {
        FileNaming.split(originalName).pathExtension?.lowercased() ?? ""
    }

    private var newExtension: String {
        FileNaming.split(trimmed).pathExtension?.lowercased() ?? ""
    }

    private var extensionChanged: Bool {
        !isDirectory && oldExtension != newExtension
    }

    private var extensionChangeTitle: String {
        let from = oldExtension.isEmpty ? "无后缀" : "." + oldExtension
        let to = newExtension.isEmpty ? "无后缀" : "." + newExtension
        return "后缀从 \(from) 改成 \(to)？"
    }

    private func commit() {
        do {
            let validated = try FileNaming.validateUserInput(text)
            text = validated
            errorText = nil
            if extensionChanged {
                confirmExtension = true
            } else {
                finish()
            }
        } catch let error as FileNamingError {
            errorText = error.message
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func finish() {
        onCommit(trimmed)
        dismiss()
    }
}
#endif
