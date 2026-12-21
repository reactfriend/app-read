#if !os(macOS)
import SwiftUI
import FileReaderCore

/// 信息面板：**只读 `FileManager` 实时值**，不写任何持久化。
/// 打开时现读一次，所以改名、移动、外部改动后重新打开就是新的。
struct ItemInfoSheet: View {

    let url: URL
    let libraryRoot: URL

    @Environment(\.dismiss) private var dismiss
    @State private var info: FileItemInfo?

    var body: some View {
        NavigationStack {
            List {
                if let info {
                    Section {
                        LabeledContent("名称", value: info.name)
                        LabeledContent("类型", value: info.kindDescription)
                        if let size = info.sizeDescription {
                            LabeledContent("大小", value: size)
                        }
                        if let count = info.childCount {
                            LabeledContent("项目数", value: "\(count) 项")
                        }
                    }

                    Section("位置") {
                        Text(info.locationDescription)
                            .font(Tokens.textStyle(.footnote))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    Section("时间") {
                        if let created = info.createdAt {
                            LabeledContent("创建", value: created.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let modified = info.modifiedAt {
                            LabeledContent("修改", value: modified.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                } else {
                    Section {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 80)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                info = FileItemInfoLoader.load(url: url, rootURL: libraryRoot)
            }
        }
    }
}
#endif
