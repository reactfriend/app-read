#if !os(macOS)
import SwiftUI
import FileReaderCore

/// 批量重命名：只给一个前缀，序号自动补零、扩展名各自保留。
/// 预览直接调纯层的 `BatchNaming.plan`，用户看到的就是将要落盘的名字。
struct BatchRenameSheet: View {

    let names: [String]
    let existing: [String]
    let onConfirm: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var prefix = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("前缀，如「旅行」", text: $prefix)
                        .textInputAutocapitalization(.never)
                        .onChange(of: prefix) { _, _ in errorMessage = nil }
                } header: {
                    Text("重命名 \(names.count) 个文件")
                } footer: {
                    Text("会得到「前缀-01」「前缀-02」这样的名字，扩展名保持不变。文件夹不参与批量改名。")
                }

                Section("预览") {
                    ForEach(Array(preview.enumerated()), id: \.offset) { _, name in
                        Text(name)
                            .font(Tokens.textStyle(.footnote))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(Tokens.textStyle(.footnote))
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("批量重命名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("重命名") { confirm() }
                        .disabled(preview.isEmpty)
                }
            }
        }
    }

    private var preview: [String] {
        (try? BatchNaming.plan(for: names, prefix: prefix, existing: existing))?.prefix(5).map { $0 } ?? []
    }

    private func confirm() {
        do {
            _ = try BatchNaming.plan(for: names, prefix: prefix, existing: existing)
        } catch let error as FileNamingError {
            errorMessage = error.message
            return
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        onConfirm(prefix.trimmingCharacters(in: .whitespacesAndNewlines))
        dismiss()
    }
}
#endif
