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

    /// 读取回收站。
    ///
    /// 双向对账：
    /// - 清单有、文件不在 → 剔除条目
    /// - 文件在、清单没有（原子写失败或崩溃导致）→ 删除该文件，因为它没有原路径，无法恢复
    ///
    /// 清单本身解不开时**不扫目录**，先把坏清单改名备份，避免把可抢救的文件当成孤儿删掉。
    public func load() -> [TrashEntry] {
        switch decodeManifest() {
        case .missing:
            sweepOrphans(known: [])
            return []

        case .corrupt:
            backUpCorruptManifest()
            return []

        case .ok(let entries):
            let alive = entries.filter { entry in
                fileManager.fileExists(atPath: storedURL(for: entry).path)
            }
            sweepOrphans(known: alive.map(\.storedName))
            if alive.count != entries.count {
                try? persist(alive)
            }
            return alive.sorted { $0.deletedAt > $1.deletedAt }
        }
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

        do {
            try fileManager.moveItem(at: url, to: destination)
        } catch {
            throw TrashError.moveFailed(error.localizedDescription)
        }

        let entry = TrashEntry(
            id: id,
            originalRelativePath: relativePath ?? name,
            name: name,
            isDirectory: isDirectory,
            deletedAt: now,
            byteSize: byteSize(at: destination, isDirectory: isDirectory),
            storedName: stored
        )

        // 先把新条目写进清单，再做孤儿清扫，否则刚移进来的文件会被当成孤儿删掉
        if case .corrupt = decodeManifest() {
            backUpCorruptManifest()
        }
        var entries = readEntries()
        entries.insert(entry, at: 0)
        try persist(entries)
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
    private func sweepOrphans(known: [String]) {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: trashURL.path, isDirectory: &isDir), isDir.boolValue else {
            return
        }
        let whitelist = Set(known)
        let names = (try? fileManager.contentsOfDirectory(atPath: trashURL.path)) ?? []
        for name in names {
            if name.hasPrefix("manifest") || whitelist.contains(name) { continue }
            try? fileManager.removeItem(at: trashURL.appendingPathComponent(name))
        }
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