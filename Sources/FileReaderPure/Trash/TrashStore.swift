import Foundation

/// 文档 §4.3：回收站。
///
/// - 删除 = 移进 `Trash/`（默认 `Documents/.trash`）+ 元数据，不做物理删除
/// - 保留 30 天，App 启动时惰性清理
/// - 恢复回原位置；原父目录不存在时回根目录并提示
/// - 恢复遇同名自动改名（文件名用 `名称 1.ext` 递增，文件夹同理）
///
/// 元数据存 `.trash/manifest.json`：本期还没有 SwiftData 容器（文档 §12 的持久化层在 P0-5 接），
/// 用旁挂 JSON 先落地行为，接口是 `load / moveToTrash / restore / purge / empty`，
/// 之后换成 SwiftData 只替换存储实现，不改调用方。
///
/// 时间字段固定用 ISO 8601 字符串（`dateEncodingStrategy = .iso8601`），
/// 避免默认的「2001 起算秒数」这种隐式口径；P0-5 迁移时按同一格式解析。
public struct TrashEntry: Codable, Identifiable, Equatable, Sendable {

    public let id: UUID
    /// 相对文件库根目录的原路径，如 `报告/年报.pdf`；根目录下的文件就是文件名。
    public var originalRelativePath: String
    /// 原显示名（不含路径）。
    public var name: String
    public var isDirectory: Bool
    public var deletedAt: Date
    public var byteSize: Int64
    /// 回收站目录里的实际文件名，避免同名互相覆盖。
    var storedName: String

    public var originalDirectoryPath: String {
        (originalRelativePath as NSString).deletingLastPathComponent
    }
}

public enum TrashError: Error, Equatable, Sendable {
    case itemNotFound
    case moveFailed(String)
    case restoreFailed(String)
    case purgeFailed(String)

    public var message: String {
        switch self {
        case .itemNotFound:
            return "文件已不在回收站"
        case .moveFailed(let reason):
            return "移入回收站失败：\(reason)"
        case .restoreFailed(let reason):
            return "恢复失败：\(reason)"
        case .purgeFailed(let reason):
            return "删除失败：\(reason)"
        }
    }
}

/// 恢复结果，供 UI 决定提示文案。
public enum RestoreOutcome: Equatable, Sendable {
    /// 原名恢复。
    case restored(url: URL)
    /// 同名冲突后自动改名。
    case renamed(url: URL, newName: String)
    /// 原父目录已不存在，放回根目录。
    case fellBackToRoot(url: URL)
}

public struct TrashStore {

    /// 孤儿清扫的宽限期：无主文件先留 60 秒，给写入中断留回滚窗口。
    static let orphanGracePeriod: TimeInterval = 60

    public let rootURL: URL
    public let retentionDays: Int

    private let fileManager: FileManager

    public init(
        rootURL: URL,
        retentionDays: Int = ImportLimits.trashRetentionDays,
        fileManager: FileManager = .default
    ) {
        self.rootURL = rootURL
        self.retentionDays = retentionDays
        self.fileManager = fileManager
    }

    public var trashURL: URL {
        rootURL.appendingPathComponent(".trash", isDirectory: true)
    }

    private var manifestURL: URL {
        trashURL.appendingPathComponent("manifest.json")
    }

    // MARK: - 读取

    /// `load()` 的展开结果：除了条目，还告诉调用方「这次是不是重建了清单」。
    ///
    /// 重建意味着真实删除时间已经无从得知，保留期只能从今天重新开始算（`docs/BUG清单.md` B30），
    /// UI 要据此提示用户，否则用户会以为「刚删的东西怎么只剩 30 天」却不知道计时被重置过。
    public struct LoadResult: Equatable, Sendable {
        public let entries: [TrashEntry]
        /// 清单缺失或损坏、按磁盘内容重建过
        public let didRebuildIndex: Bool

        public init(entries: [TrashEntry], didRebuildIndex: Bool) {
            self.entries = entries
            self.didRebuildIndex = didRebuildIndex
        }
    }

    /// 读取回收站。
    ///
    /// 对账口径（`docs/BUG清单.md` B01 / B02）：
    /// - 清单有、文件不在 → 剔除条目；
    /// - 清单缺失或损坏 → **不删任何文件**，按目录里的文件名重建清单
    ///   （`UUID_原名` 能反推回显示名，原目录未知就落到根目录，恢复时由 UI 提示）；
    /// - 只有清单完好时才清扫「文件在、清单没有」的孤儿，且只清创建超过
    ///   `orphanGracePeriod` 的，给写入中断留一个可回滚窗口。
    public func load() -> [TrashEntry] {
        loadDetailed().entries
    }

    /// 同 `load()`，额外回报是否重建过清单。
    public func loadDetailed(now: Date = Date()) -> LoadResult {
        switch decodeManifest() {
        case .missing:
            return rebuildAndPersist(now: now)

        case .corrupt:
            // 先留存坏清单，再按文件名重建：文件是用户的东西，不能因为索引坏了就删
            backUpCorruptManifest()
            return rebuildAndPersist(now: now)

        case .ok(let entries):
            let alive = entries.filter { entry in
                fileManager.fileExists(atPath: storedURL(for: entry).path)
            }
            sweepOrphans(known: alive.map(\.storedName))
            if alive.count != entries.count {
                try? persist(alive)
            }
            return LoadResult(
                entries: alive.sorted { $0.deletedAt > $1.deletedAt },
                didRebuildIndex: false
            )
        }
    }

    private func rebuildAndPersist(now: Date) -> LoadResult {
        let rebuilt = rebuildEntriesFromDirectory(now: now)
        if !rebuilt.isEmpty {
            try? persist(rebuilt)
        }
        return LoadResult(entries: rebuilt, didRebuildIndex: true)
    }

    /// 距离自动清理还剩几天。
    ///
    /// 口径写死：`ceil`（不足一天按一天算），删除当刻是 `retentionDays`（30）；
    /// 恰好到点或已过点为 `0`，UI 文案为「今天到期」。边界值见 `TrashStoreTests`。
    public func remainingDays(for entry: TrashEntry, now: Date = Date()) -> Int {
        guard let deadline = Calendar(identifier: .gregorian).date(
            byAdding: .day,
            value: retentionDays,
            to: entry.deletedAt
        ) else { return 0 }
        let seconds = deadline.timeIntervalSince(now)
        guard seconds > 0 else { return 0 }
        return Int(ceil(seconds / 86_400))
    }

    // MARK: - 删除（移入回收站）

    /// 把文件库里的一项移进回收站。`relativePath` 由调用方按「相对根目录」给出。
    ///
    /// 顺序是 **先写清单、后搬文件**（`docs/BUG清单.md` B01）：
    /// 清单写失败时文件原地不动，用户重试即可；搬文件失败则回滚清单。
    /// 若反过来先搬后写，一旦写清单失败或进程被杀，文件就会变成「清单外的孤儿」，
    /// 下次 `load()` 清扫时被真删——说好的 30 天保留当场失效。
    @discardableResult
    public func moveToTrash(
        at url: URL,
        isDirectory: Bool,
        relativePath: String? = nil,
        now: Date = Date()
    ) throws -> TrashEntry {
        guard fileManager.fileExists(atPath: url.path) else { throw TrashError.itemNotFound }
        try ensureTrashExists()

        let name = url.lastPathComponent
        let id = UUID()
        let stored = "\(id.uuidString)_\(name)"
        let destination = trashURL.appendingPathComponent(stored, isDirectory: isDirectory)

        let entry = TrashEntry(
            id: id,
            originalRelativePath: relativePath ?? name,
            name: name,
            isDirectory: isDirectory,
            deletedAt: now,
            byteSize: byteSize(at: url, isDirectory: isDirectory),
            storedName: stored
        )

        // 1. 先落清单。清单坏了先备份并按磁盘重建，避免重建时把老文件当孤儿清掉
        if case .corrupt = decodeManifest() {
            backUpCorruptManifest()
        }
        var entries = readEntries()
        if entries.isEmpty, case .missing = decodeManifest() {
            entries = rebuildEntriesFromDirectory(now: now)
        }
        entries.insert(entry, at: 0)
        try persist(entries)

        // 2. 再搬文件；失败就把刚才那条回滚掉
        do {
            try fileManager.moveItem(at: url, to: destination)
        } catch {
            var rollback = entries
            rollback.removeAll { $0.id == entry.id }
            try? persist(rollback)
            throw TrashError.moveFailed(error.localizedDescription)
        }

        sweepOrphans(known: entries.map(\.storedName))
        return entry
    }

    // MARK: - 恢复

    @discardableResult
    public func restore(_ entry: TrashEntry) throws -> RestoreOutcome {
        let source = storedURL(for: entry)
        guard fileManager.fileExists(atPath: source.path) else { throw TrashError.itemNotFound }

        let originalURL = rootURL.appendingPathComponent(entry.originalRelativePath)
        var directory = originalURL.deletingLastPathComponent()
        var fellBackToRoot = false

        var isDir: ObjCBool = false
        if !fileManager.fileExists(atPath: directory.path, isDirectory: &isDir) || !isDir.boolValue {
            // 原父级不存在：回根目录，由 UI 提示
            directory = rootURL
            fellBackToRoot = true
        }

        let siblings = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        // 回落到根目录这一条同样受根目录 30 项上限约束（B33）：越过上限会让文件铺满一屏。
        // 原父级还在时不校验——子文件夹没有项数上限。
        if fellBackToRoot,
           let violation = ImportLimits.validateRootItems(existing: siblings.count, adding: 1) {
            throw TrashError.restoreFailed("原文件夹已不存在，只能恢复到根目录；" + violation.message + "，归档后再恢复")
        }
        // 文件夹名可能含点（如「v1.2 资料」），不能按扩展名拆，否则名字会被截断
        let base: String
        let pathExtension: String?
        if entry.isDirectory {
            base = entry.name
            pathExtension = nil
        } else {
            let split = FileNaming.split(entry.name)
            base = split.base
            pathExtension = split.pathExtension
        }
        let candidate = FileNaming.uniqueName(
            base: base,
            pathExtension: pathExtension,
            existing: siblings
        )
        let destination = directory.appendingPathComponent(candidate, isDirectory: entry.isDirectory)
        let renamed = candidate != entry.name

        do {
            try fileManager.moveItem(at: source, to: destination)
        } catch {
            throw TrashError.restoreFailed(error.localizedDescription)
        }

        removeEntry(id: entry.id)

        if fellBackToRoot {
            return .fellBackToRoot(url: destination)
        }
        if renamed {
            return .renamed(url: destination, newName: candidate)
        }
        return .restored(url: destination)
    }

    // MARK: - 彻底删除

    /// 删除单条。只删回收站里的副本，不动文件库。
    public func purge(_ entry: TrashEntry) throws {
        let source = storedURL(for: entry)
        if fileManager.fileExists(atPath: source.path) {
            do {
                try fileManager.removeItem(at: source)
            } catch {
                throw TrashError.purgeFailed(error.localizedDescription)
            }
        }
        removeEntry(id: entry.id)
    }

    /// 清空回收站，返回删除的条目数。
    @discardableResult
    public func empty() throws -> Int {
        let entries = load()
        for entry in entries {
            let source = storedURL(for: entry)
            if fileManager.fileExists(atPath: source.path) {
                do {
                    try fileManager.removeItem(at: source)
                } catch {
                    throw TrashError.purgeFailed(error.localizedDescription)
                }
            }
        }
        try persist([])
        return entries.count
    }

    // MARK: - 惰性清理

    /// 文档 §4.3：App 启动时调用，删掉超过保留期的条目。
    @discardableResult
    public func purgeExpired(now: Date = Date()) -> [TrashEntry] {
        let entries = load()
        let expired = entries.filter {
            ImportLimits.isExpired(deletedAt: $0.deletedAt, now: now)
        }
        guard !expired.isEmpty else { return [] }

        for entry in expired {
            let source = storedURL(for: entry)
            if fileManager.fileExists(atPath: source.path) {
                try? fileManager.removeItem(at: source)
            }
        }
        let expiredIds = Set(expired.map(\.id))
        try? persist(entries.filter { !expiredIds.contains($0.id) })
        return expired
    }

    // MARK: - 内部

    private enum ManifestState {
        case missing
        case corrupt
        case ok([TrashEntry])
    }

    private func decodeManifest() -> ManifestState {
        guard fileManager.fileExists(atPath: manifestURL.path) else { return .missing }
        guard let data = try? Data(contentsOf: manifestURL),
              let entries = try? Self.makeDecoder().decode([TrashEntry].self, from: data) else {
            return .corrupt
        }
        return .ok(entries)
    }

    /// 只读清单并剔除死条目，不做孤儿清扫；供写入路径先落盘再清扫。
    private func readEntries() -> [TrashEntry] {
        guard case .ok(let entries) = decodeManifest() else { return [] }
        return entries.filter { fileManager.fileExists(atPath: storedURL(for: $0).path) }
    }

    /// 清单损坏时改名留存，便于事后人工抢救；不参与孤儿清扫（名字以 `manifest` 开头）。
    private func backUpCorruptManifest() {
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = trashURL.appendingPathComponent("manifest.corrupt-\(stamp).json")
        try? fileManager.moveItem(at: manifestURL, to: backup)
    }

    /// 删除回收站目录里不在清单中的文件（`manifest*` 除外）。
    ///
    /// 只清创建超过 `orphanGracePeriod` 的：写入中断留在这里的文件还有机会被
    /// `load()` 的重建逻辑接管，不能刚落盘就判死刑。
    private func sweepOrphans(known: [String]) {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: trashURL.path, isDirectory: &isDir), isDir.boolValue else {
            return
        }
        let whitelist = Set(known)
        let names = (try? fileManager.contentsOfDirectory(atPath: trashURL.path)) ?? []
        let cutoff = Date().addingTimeInterval(-Self.orphanGracePeriod)
        for name in names {
            if name.hasPrefix("manifest") || whitelist.contains(name) { continue }
            let url = trashURL.appendingPathComponent(name)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            guard modified < cutoff else { continue }
            try? fileManager.removeItem(at: url)
        }
    }

    /// 按 `.trash` 里的实际文件名重建条目。
    ///
    /// 存储名格式是 `UUID_原名`，所以即使清单丢了也能还原显示名；
    /// 原目录无从得知时落到根目录，恢复结果由 UI 提示「原位置未知」。
    ///
    /// 删除时间**不取文件修改时间**（`docs/BUG清单.md` B30）：半年前就不再改动的文件
    /// 一旦按修改时间算，重建后当场判过期、启动即被真删。这里统一取当前时刻，
    /// 保留期从今天重新计时——宁可多留 30 天，也不能让索引损坏变成永久删除。
    private func rebuildEntriesFromDirectory(now: Date) -> [TrashEntry] {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: trashURL.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }
        let names = (try? fileManager.contentsOfDirectory(atPath: trashURL.path)) ?? []
        var rebuilt: [TrashEntry] = []
        for name in names where !name.hasPrefix("manifest") {
            let url = trashURL.appendingPathComponent(name)
            var itemIsDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &itemIsDirectory) else { continue }
            let parsed = Self.parseStoredName(name)
            rebuilt.append(TrashEntry(
                id: parsed.id ?? UUID(),
                originalRelativePath: parsed.displayName,
                name: parsed.displayName,
                isDirectory: itemIsDirectory.boolValue,
                deletedAt: now,
                byteSize: byteSize(at: url, isDirectory: itemIsDirectory.boolValue),
                storedName: name
            ))
        }
        return rebuilt.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// `UUID_原名` → `(UUID?, 原名)`；解析不出来就整串当名字，至少不丢文件。
    static func parseStoredName(_ storedName: String) -> (id: UUID?, displayName: String) {
        let parts = storedName.split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let id = UUID(uuidString: String(parts[0])), !parts[1].isEmpty else {
            return (nil, storedName)
        }
        return (id, String(parts[1]))
    }

    private func storedURL(for entry: TrashEntry) -> URL {
        trashURL.appendingPathComponent(entry.storedName)
    }

    private func removeEntry(id: UUID) {
        var entries = load()
        entries.removeAll { $0.id == id }
        try? persist(entries)
    }

    private func ensureTrashExists() throws {
        var isDir: ObjCBool = false
        if !(fileManager.fileExists(atPath: trashURL.path, isDirectory: &isDir) && isDir.boolValue) {
            do {
                try fileManager.createDirectory(at: trashURL, withIntermediateDirectories: true)
            } catch {
                throw TrashError.moveFailed(error.localizedDescription)
            }
        }
        excludeFromBackup()
    }

    /// `Documents/` 默认进 iCloud 备份：回收站里是被用户「删掉」的东西，
    /// 不该继续占用户的备份空间，也不该让「删除」名不副实。每次写入前重新断言一次，
    /// 覆盖早期版本已存在、却没有标记的目录。
    private func excludeFromBackup() {
        var url = trashURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private func persist(_ entries: [TrashEntry]) throws {
        try ensureTrashExists()
        let data: Data
        do {
            data = try Self.makeEncoder().encode(entries)
        } catch {
            throw TrashError.moveFailed("回收站清单编码失败")
        }
        do {
            try data.write(to: manifestURL, options: .atomic)
        } catch {
            throw TrashError.moveFailed(error.localizedDescription)
        }
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func byteSize(at url: URL, isDirectory: Bool) -> Int64 {
        guard !isDirectory else { return 0 }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return Int64(size)
    }
}