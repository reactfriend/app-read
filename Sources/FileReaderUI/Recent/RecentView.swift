#if !os(macOS)
import SwiftUI
import SwiftData
import FileReaderCore

/// 最近阅读（文档 §5）：真实打开记录 + 页码进度，最多 20 条。
///
/// 记录来自 SwiftData（`RecentFile`），不再按文件修改时间猜——
/// 改名 / 移动过的文件不会假装「刚读过」，启动对账会把失效记录清掉。
public struct RecentView: View {

    /// 快照行：列表只渲染值类型，避免删除后仍持有已失效的 `@Model` 实例。
    private struct Row: Identifiable {
        let id: String
        let displayName: String
        let lastOpenedAt: Date
        let hasProgress: Bool
        let progress: Double
        let pageDescription: String
        let progressDescription: String
        let fileURL: URL
    }

    private struct OpenedFile: Identifiable {
        let id: URL
    }

    @Environment(\.modelContext) private var modelContext

    @State private var rows: [Row] = []
    @State private var openedFile: OpenedFile?
    @State private var pendingClear = false
    @State private var notice: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                if rows.isEmpty {
                    ContentUnavailableView(
                        "暂无阅读记录",
                        systemImage: "clock",
                        description: Text("打开文件库里的文档后，这里会按最近阅读时间排列")
                    )
                    .padding(.vertical, 24)
                } else {
                    ForEach(rows) { row in
                        Button {
                            open(row)
                        } label: {
                            recentRow(row)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("打开阅读")
                        .swipeActions(edge: .trailing) {
                            Button("移出记录", role: .destructive) {
                                removeRecent(path: row.id)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("最近阅读")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("清空", role: .destructive) { pendingClear = true }
                        .disabled(rows.isEmpty)
                }
            }
            .confirmationDialog("清空最近阅读记录？", isPresented: $pendingClear, titleVisibility: .visible) {
                Button("清空 \(rows.count) 条", role: .destructive) { clearAll() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只清记录，不动文件本身")
            }
            .task { reload() }
            .refreshable { reload() }
            .onChange(of: openedFile == nil) { _, closed in
                if closed { reload() }
            }
            .fullScreenCover(item: $openedFile) { item in
                ReaderView(fileURL: item.id)
            }
            .notice($notice)
        }
    }

    // MARK: - 行

    @ViewBuilder
    private func recentRow(_ row: Row) -> some View {
        HStack(spacing: 12) {
            Image(systemName: iconName(for: row.displayName))
                .font(Tokens.textStyle(.body))
                .foregroundStyle(.tint)
                .frame(width: 28, alignment: .center)

            VStack(alignment: .leading, spacing: 3) {
                Text(row.displayName)
                    .font(Tokens.textStyle(.body))
                    .lineLimit(1)

                Text(subtitle(for: row))
                    .font(Tokens.textStyle(.footnote))
                    .foregroundStyle(.secondary)

                if row.hasProgress {
                    ProgressView(value: row.progress)
                        .tint(.accentColor)
                        .frame(height: 2)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 0)

            Text(row.lastOpenedAt, format: .relative(presentation: .named))
                .font(Tokens.textStyle(.caption))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(minHeight: Tokens.minHitTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func subtitle(for row: Row) -> String {
        if row.hasProgress {
            // EPUB 没有页码，`pageDescription` 为空，只显示百分比，不留出「 · 42%」
            return row.pageDescription.isEmpty
                ? row.progressDescription
                : "\(row.pageDescription) · \(row.progressDescription)"
        }
        return "上次打开 \(row.lastOpenedAt.formatted(date: .abbreviated, time: .shortened))"
    }

    private func iconName(for name: String) -> String {
        switch FileRoute.resolve(for: URL(fileURLWithPath: name)) {
        case .pdf: return "doc.richtext"
        case .archive: return "doc.zipper"
        case .epub: return "book"
        case .book: return "book.closed"
        case .quickLook: return "doc.text"
        }
    }

    // MARK: - 数据

    private func reload() {
        var descriptor = FetchDescriptor<RecentFile>(
            sortBy: [SortDescriptor(\RecentFile.lastOpenedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 20
        let stored = (try? modelContext.fetch(descriptor)) ?? []
        let documents = documentsURL
        rows = stored.compactMap { row in
            let fileURL = documents.appendingPathComponent(row.relativePath)
            // 文件可能暂存在回收站：记录要留着（恢复后还能续读），但列表不显示打不开的行
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
            return Row(
                id: row.relativePath,
                displayName: row.displayName,
                lastOpenedAt: row.lastOpenedAt,
                hasProgress: row.hasProgress,
                progress: row.progress,
                pageDescription: row.pageDescription,
                progressDescription: row.progressDescription,
                fileURL: fileURL
            )
        }
    }

    /// 点开前先确认文件还在：文件已不在就直接摘掉这条记录，不再进阅读器报「无法打开」。
    private func open(_ row: Row) {
        guard FileManager.default.fileExists(atPath: row.fileURL.path) else {
            removeRecent(path: row.id)
            notice = "文件已不在，已从最近阅读移除"
            return
        }
        openedFile = OpenedFile(id: row.fileURL)
    }

    private func removeRecent(path: String) {
        let descriptor = FetchDescriptor<RecentFile>(predicate: #Predicate { $0.relativePath == path })
        for row in (try? modelContext.fetch(descriptor)) ?? [] {
            modelContext.delete(row)
        }
        try? modelContext.save()
        reload()
    }

    private func clearAll() {
        for row in (try? modelContext.fetch(FetchDescriptor<RecentFile>())) ?? [] {
            modelContext.delete(row)
        }
        try? modelContext.save()
        reload()
    }

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }
}
#endif
