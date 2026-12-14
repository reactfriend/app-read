import SwiftUI
import FileReaderCore

/// 最近阅读：按修改时间倒序，最多 20 本（文档 §5）。
public struct RecentView: View {

    @State private var store = LibraryStore()
    @State private var openFile: LibraryStore.Item?

    private let maxCount = 20

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                if recentFiles.isEmpty {
                    ContentUnavailableView(
                        "暂无阅读记录",
                        systemImage: "clock",
                        description: Text("打开文件库里的文档后，这里会按时间倒序排列")
                    )
                    .padding(.vertical, 24)
                } else {
                    ForEach(recentFiles) { file in
                        Button {
                            openFile = file
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "book.closed")
                                    .font(Tokens.textStyle(.body))
                                    .foregroundStyle(.tint)
                                    .frame(width: 28, alignment: .center)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.name)
                                        .font(Tokens.textStyle(.body))
                                        .lineLimit(1)
                                    Text(file.modifiedAt, format: .relative(presentation: .named))
                                        .font(Tokens.textStyle(.footnote))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: Tokens.minHitTarget)
                            .contentShape(Rectangle())
                            .accessibilityElement(children: .combine)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("打开阅读")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("最近阅读")
            .task { store.reload() }
            .fullScreenCover(item: $openFile) { file in
                ReaderView(fileURL: file.url)
            }
        }
    }

    private var recentFiles: [LibraryStore.Item] {
        Array(
            store.files
                .sorted { $0.modifiedAt > $1.modifiedAt }
                .prefix(maxCount)
        )
    }
}