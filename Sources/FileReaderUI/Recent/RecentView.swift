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
    @Environment(\.scenePhase) private var scenePhase

    @State private var rows: [Row] = []
    @State private var openedFile: OpenedFile?
    @State private var pendingClear = false
    @State private var notice: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                if rows.isEmpty {
                    FREmptyState(
                        title: "暂无阅读记录",
                        systemImage: "clock",
                        message: "打开文件库里的文档后，这里会按最近阅读时间排列"
                    )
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
            .task { refreshFromDisk() }
            .refreshable { refreshFromDisk() }
            // B22：回到前台也可能刚被「文件」App / iCloud 删过，重新对账一次
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refreshFromDisk() }
            }
            .onChange(of: openedFile == nil) { _, closed in
                if closed { refreshFromDisk() }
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
        FRListRow(
            icon: iconName(for: row.displayName),
            title: row.displayName,
            subtitle: subtitle(for: row),
            trailingText: DisplayFormat.relative(row.lastOpenedAt),
            progress: row.hasProgress ? row.progress : nil,
            accessibilityLabel: "\(row.displayName)，\(subtitle(for: row))"
        )
    }

    private func subtitle(for row: Row) -> String {
        if row.hasProgress {
            // EPUB 没有页码，`pageDescription` 为空，只显示百分比，不留出「 · 42%」
            return row.pageDescription.isEmpty
                ? row.progressDescription
                : "\(row.pageDescription) · \(row.progressDescription)"
        }
        return "上次打开 \(DisplayFormat.dateTime(row.lastOpenedAt))"
    }

    private func iconName(for name: String) -> String {
        switch FileRoute.resolve(for: URL(fileURLWithPath: name)) {
        case .pdf: return "doc.richtext"
        case .archive: return "doc.zipper"
        case .epub: return "book"
        case .book: return "book.closed"
        case .text: return "doc.plaintext"
        case .quickLook: return "doc.text"
        }
    }

    // MARK: - 数据

    /// B22：先对账再读列表。
    ///
    /// 只读持久化记录的话，App 在后台时被「文件」App 或 iCloud 删掉的文件会一直挂在最近阅读里，
    /// 点进去才报「不存在」——那是一次白点。对账前把回收站里仍可恢复的路径保住（B04），
    /// 否则「删了再恢复」会连读到第几页一起丢掉。
    private func refreshFromDisk() {
        let documents = documentsURL
        let restorable = TrashStore(rootURL: documents).load().map {
            PersistenceCascade.PreservedPath(
                relativePath: $0.originalRelativePath,
                isDirectory: $0.isDirectory
            )
        }
        let reconciled = PersistenceCascade.reconcile(
            rootURL: documents,
            context: modelContext,
            preserving: restorable,
            identity: { FileIdentityHasher.bookID(of: $0) }
        )
        // 指纹重指向：并把书签 / 画线 / 文件级设置迁到新路径（T2）
        if !reconciled.repointed.isEmpty {
            let settings = SettingsStore()
            for pair in reconciled.repointed {
                settings.rekey(relativePath: pair.from, to: pair.to)
            }
        }
        reload()
    }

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
