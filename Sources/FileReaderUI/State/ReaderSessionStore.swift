#if !os(macOS)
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

    /// 这本书的内容指纹（T2）：行里没有就现算并回写。
    ///
    /// 回写失败（读不到文件、算不出哈希）只返回这时的 nil，不影响打开书。
    public func bookID(for fileURL: URL) -> String? {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty else { return nil }
        if let row = recent(path), let stored = row.bookID { return stored }
        guard let computed = FileIdentityHasher.bookID(of: fileURL) else { return nil }
        let row = recentOrCreate(path: path, displayName: fileURL.lastPathComponent)
        row.bookID = computed
        save()
        return computed
    }

    // MARK: - 统一锚点（T1）

    /// 上次读到的位置。新记录读 `anchorJSON`，老记录按旧字段兜底。
    public func anchor(for fileURL: URL, engine: ReadingAnchor.Engine) -> ReadingAnchor? {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty, let row = recent(path) else { return nil }
        if let stored = ReadingAnchor.decode(row.anchorJSON), stored.engine == engine {
            return stored
        }
        switch engine {
        case .text, .pdf:
            return ReadingAnchor.legacy(
                engine: engine,
                pageIndex: row.pageCount > 0 ? row.lastPageIndex : nil,
                pageCount: row.pageCount
            )
        case .epub:
            return ReadingAnchor.epub(locatorJSON: row.epubLocatorJSON, totalProgression: row.totalProgression)
        }
    }

    /// 写锚点。旧字段同步维护，别让「第 x / y 页」和最近阅读的百分比显示退化。
    public func setAnchor(_ anchor: ReadingAnchor, for fileURL: URL) {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty else { return }
        let row = recentOrCreate(path: path, displayName: fileURL.lastPathComponent)
        row.anchorJSON = anchor.jsonString
        switch anchor.engine {
        case .text:
            // TXT 的页码与字符偏移一起写（见 `updateProgress`），这里只存锚点
            break
        case .pdf:
            if let page = anchor.page, let total = anchor.pageCount {
                row.lastPageIndex = page
                row.pageCount = total
            }
        case .epub:
            if let json = anchor.epubLocatorJSON { row.epubLocatorJSON = json }
            row.totalProgression = anchor.progression
        }
        row.lastOpenedAt = Date()
        save()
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
        // 第一次打开时补内容指纹：之后换路径也能靠它把阅读记忆接回去（T2）
        if row.bookID == nil { row.bookID = FileIdentityHasher.bookID(of: fileURL) }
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
    ///
    /// - Parameter charOffset: TXT 当前页**页首字符在整篇里的 UTF-16 偏移**（T1）。
    ///   有了它，改字号重排后能回到同一句话；页面类型传 nil，按页码记。
    public func updateProgress(fileURL: URL, pageIndex: Int, pageCount: Int, charOffset: Int? = nil) {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty else { return }

        let index = max(0, pageIndex)
        let total = max(0, pageCount)
        let row = recentOrCreate(path: path, displayName: fileURL.lastPathComponent)
        row.lastPageIndex = index
        row.pageCount = total
        row.lastOpenedAt = Date()

        let progression: Double? = total > 0
            ? Double(min(index, total - 1) + 1) / Double(total)
            : nil
        if let charOffset {
            row.anchorJSON = ReadingAnchor.text(charOffset: charOffset, progression: progression)?.jsonString
        } else if fileURL.pathExtension.lowercased() == "pdf" {
            row.anchorJSON = ReadingAnchor.pdf(page: index, pageCount: total)?.jsonString
        }
        save()
    }

    // MARK: - EPUB 续读

    /// 打开 EPUB 时调用：只刷「什么时候读的」，位置在 `updateProgress` 里写，
    /// 免得「刚打开就从头覆盖上次位置」。
    public func markOpened(fileURL: URL, epubLocation: EpubLocation) {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty else { return }

        let row = recentOrCreate(path: path, displayName: fileURL.lastPathComponent)
        row.displayName = fileURL.lastPathComponent
        row.byteSize = byteSize(of: fileURL)
        row.lastOpenedAt = Date()
        if row.bookID == nil { row.bookID = FileIdentityHasher.bookID(of: fileURL) }
        // 首次打开（还没有记录位置）时把起点写进去，让「最近阅读」立刻有进度可显示
        if row.totalProgression == nil {
            row.epubLocatorJSON = epubLocation.locatorJSON
            row.totalProgression = epubLocation.totalProgression
        }

        trimRecents()
        save()
    }

    /// 上次读到哪（文档 §5）：精确位置坏了也有比例，两份都不可用返回 nil。
    public func epubLocation(for fileURL: URL) -> EpubLocation? {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty, let row = recent(path) else { return nil }
        return EpubLocation(locatorJSON: row.epubLocatorJSON, totalProgression: row.totalProgression)
    }

    /// 翻章 / 滚动停顿后调用。
    ///
    /// 这里不拦「往回写」：用户主动翻回开头就是要把进度放到开头。
    /// 引擎渲染初期那几次「资源起点」回调由 EPUB 视图在恢复位置完成前忽略，不在这里猜。
    public func updateProgress(fileURL: URL, epubLocation: EpubLocation) {
        let path = relativePath(of: fileURL)
        guard !path.isEmpty else { return }

        let row = recentOrCreate(path: path, displayName: fileURL.lastPathComponent)
        row.epubLocatorJSON = epubLocation.locatorJSON
        row.totalProgression = epubLocation.totalProgression
        row.anchorJSON = ReadingAnchor.epub(
            locatorJSON: epubLocation.locatorJSON,
            totalProgression: epubLocation.totalProgression
        )?.jsonString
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
#endif
