#if canImport(SwiftData)
import Foundation
import Observation
import SwiftData
import FileReaderCore

/// 阅读会话的旁挂记录：最近阅读 + 待同步标记（文档 §5、§6.3）。
///
/// 视图不直接碰 SwiftData，统一走这里；路径一律相对文件库根，
/// 这样重命名 / 移动后能和 `PersistenceCascade` 对上账。
///
/// 不加 `@MainActor`：`ModelContext` 本来就不是 `Sendable`，
/// 而这个类的实例只在视图层（主线程）创建和调用，加了反而让视图的普通方法无法使用它。
@Observable
public final class ReaderSessionStore {

    /// 退出确认弹窗需要的三个值。
    public struct PendingSummary: Equatable, Sendable {
        public let title: String
        public let detail: String
        public let count: Int
    }

    /// 最近阅读最多保留多少条（文档 §5）。
    public static let maxRecentRows = 20

    private let context: ModelContext
    public let rootURL: URL

    public init(context: ModelContext, rootURL: URL? = nil) {
        self.context = context
        self.rootURL = rootURL
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    public func relativePath(of fileURL: URL) -> String {
        PathRelation.relativePath(of: fileURL, in: rootURL)
    }

    // MARK: - 最近阅读

    /// 打开文件时调用：插入或刷新记录。
    public func markOpened(fileURL: URL, pageIndex: Int? = nil, pageCount: Int? = nil) {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty else { return }

        let row = recentOrCreate(path: path, displayName: fileURL.lastPathComponent)

        row.displayName = fileURL.lastPathComponent
        row.byteSize = byteSize(of: fileURL)
        row.lastOpenedAt = Date()
        if let pageIndex { row.lastPageIndex = max(0, pageIndex) }
        if let pageCount { row.pageCount = max(0, pageCount) }

        trimRecents()
        save()
    }

    /// 打开前读上次读到哪一页（文档 §5 续读）。
    ///
    /// 返回 `nil` 表示没有记录；调用方负责按 `document.pageCount` 夹取范围。
    public func progress(for fileURL: URL) -> (pageIndex: Int, pageCount: Int)? {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty, let row = recent(path) else { return nil }
        return (row.lastPageIndex, row.pageCount)
    }

    /// 翻页时调用。记录不存在会补一条（例如从最近阅读直接恢复进度）。
    public func updateProgress(fileURL: URL, pageIndex: Int, pageCount: Int) {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty else { return }

        let row = recentOrCreate(path: path, displayName: fileURL.lastPathComponent)
        row.lastPageIndex = max(0, pageIndex)
        row.pageCount = max(0, pageCount)
        row.lastOpenedAt = Date()
        save()
    }

    // MARK: - 待同步标记

    public func recordEdit(fileURL: URL, added: Int = 0, updated: Int = 0, deleted: Int = 0) {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty else { return }
        let row = pendingOrCreate(path: path)
        row.recordEdit(added: added, updated: updated, deleted: deleted)
        save()
    }

    /// 写回成功后清标记。
    public func markSaved(fileURL: URL) {
        guard let row = pending(relativePath(of: fileURL)) else { return }
        row.markSaved()
        save()
    }

    /// 用户明确丢弃。
    public func markDiscarded(fileURL: URL) {
        guard let row = pending(relativePath(of: fileURL)), row.hasUnsavedChanges else { return }
        row.markDiscarded()
        save()
    }

    /// 退出弹窗文案：标题带 N，正文带分类明细（文档 §6.3）。
    public func pendingSummary(for fileURL: URL) -> PendingSummary? {
        guard let row = pending(relativePath(of: fileURL)), row.pendingCount > 0 else { return nil }
        return PendingSummary(
            title: row.exitDialogTitle,
            detail: row.summary,
            count: row.pendingCount
        )
    }

    /// 打开文件时调用一次：上次没保存就退出，只提示「已丢弃」，不提供恢复入口（文档 §6.3）。
    public func consumeCrashNotice(for fileURL: URL) -> String? {
        guard let row = pending(relativePath(of: fileURL)), row.hasUnsavedChanges else { return nil }
        let count = row.pendingCount
        row.markDiscarded()
        save()
        return "上次有 \(count) 处批注修改未保存，已丢弃"
    }

    // MARK: - 内部

    private func recentOrCreate(path: String, displayName: String) -> RecentFile {
        if let existing = recent(path) { return existing }
        let created = RecentFile(relativePath: path, displayName: displayName)
        context.insert(created)
        return created
    }

    private func pendingOrCreate(path: String) -> PendingAnnotationSync {
        if let existing = pending(path) { return existing }
        let created = PendingAnnotationSync(relativePath: path)
        context.insert(created)
        return created
    }

    private func recent(_ path: String) -> RecentFile? {
        var descriptor = FetchDescriptor<RecentFile>(predicate: #Predicate { $0.relativePath == path })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private func recents() -> [RecentFile] {
        (try? context.fetch(FetchDescriptor<RecentFile>())) ?? []
    }

    private func pending(_ path: String) -> PendingAnnotationSync? {
        var descriptor = FetchDescriptor<PendingAnnotationSync>(predicate: #Predicate { $0.relativePath == path })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// 超出上限时删最旧的几条。
    private func trimRecents() {
        let rows = recents().sorted { $0.lastOpenedAt > $1.lastOpenedAt }
        guard rows.count > Self.maxRecentRows else { return }
        for row in rows.dropFirst(Self.maxRecentRows) { context.delete(row) }
    }

    private func byteSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    private func save() {
        try? context.save()
    }
}

#endif