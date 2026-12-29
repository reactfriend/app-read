import Foundation

/// 分页缓存的 key（`docs/技术选型与竞品对照.md` T3）。
///
/// TXT 每次改字号、行距、页边距、字体都要整篇重排走一遍 CoreText。
/// 几 MB 的书连续调字号会明显卡，而微信读书那类产品的做法是**把排版结果落盘**，
/// 下次同参数直接读索引。
///
/// 这里只缓存 `TextPaginator` 量出来的**每页字符数**（`[Int]`），
/// 不缓存 `NSRange` 或视图状态：绘制仍然从页首字符自己排，
/// 缓存只负责省掉「量一遍」这一步。
///
/// key 必须包含**所有影响断行的输入**，宁可多失效也不能读到错的分页：
/// 内容身份、字号、行距、段距、字体、可用画布宽高。
public struct LayoutKey: Hashable, Sendable {

    /// 原始参数串，出问题时便于日志排查。
    public let rawValue: String
    /// 文件名用的短摘要（16 位十六进制）。
    public let digest: String

    /// 版本前缀：以后改分页算法就改它，老缓存自动失效。
    public static let version = "layout-v1"

    public init(contentID: String, fontSize: Double, lineSpacing: Double,
                paragraphSpacing: Double, fontFamily: String,
                width: Double, height: Double) {
        let family = fontFamily.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let raw = [
            Self.version,
            contentID,
            Self.round(fontSize, scale: 10),      // 0.1pt
            Self.round(lineSpacing, scale: 10),   // 0.1pt
            Self.round(paragraphSpacing, scale: 10),
            family.replacingOccurrences(of: "|", with: "_"),
            Self.round(width, scale: 1),          // 1pt
            Self.round(height, scale: 1)
        ].joined(separator: "|")
        self.rawValue = raw
        self.digest = Self.hexDigest(raw)
    }

    /// 0.1 / 1 这种精度归一：避免 17.0000001 与 17 被当成两档，把缓存打散。
    static func round(_ value: Double, scale: Double) -> String {
        guard value.isFinite else { return "nan" }
        let scaled = (value * scale).rounded() / scale
        return String(format: "%.1f", scaled)
    }

    /// FNV-1a 64 位。不用于安全场景，只要稳定、短、文件名安全。
    static func hexDigest(_ value: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }
}

/// 分页结果缓存：`Documents/.reader/layout/<key>.json`。
///
/// 用文件而不是 SwiftData：缓存是可丢的派生物，清了最多重排一次；
/// 也不进回收站——删书时由调用方 `removeAll()` 或让 LRU 自己淘汰。
/// 目录清理由 `trim()` 按修改时间做，上限默认 20 MB。
public final class LayoutCache {

    /// 磁盘上限。
    public static let defaultMaxBytes = 20 * 1024 * 1024

    private struct Snapshot: Codable {
        var version: Int
        var lengths: [Int]

        static let currentVersion = 1
    }

    private let directory: URL
    private let fileManager: FileManager
    private let maxBytes: Int

    public init(
        directory: URL,
        fileManager: FileManager = .default,
        maxBytes: Int = LayoutCache.defaultMaxBytes
    ) {
        self.directory = directory
        self.fileManager = fileManager
        self.maxBytes = max(0, maxBytes)
    }

    /// 沙盒默认位置：`Documents/.reader/layout`。
    public static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return documents
            .appendingPathComponent(".reader", isDirectory: true)
            .appendingPathComponent("layout", isDirectory: true)
    }

    public func url(for key: LayoutKey) -> URL {
        directory.appendingPathComponent("\(key.digest).json", isDirectory: false)
    }

    // MARK: - 读写

    /// 命中返回每页字符数；文件缺失、版本不符、数据不合规都返回 nil（调用方重排）。
    public func pageLengths(for key: LayoutKey) -> [Int]? {
        let fileURL = url(for: key)
        guard fileManager.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.version == Snapshot.currentVersion,
              Self.isValid(snapshot.lengths) else {
            return nil
        }
        return snapshot.lengths
    }

    /// 写入；失败静默（缓存写不进去不影响阅读，下次重排即可）。
    public func store(pageLengths: [Int], for key: LayoutKey) {
        guard Self.isValid(pageLengths) else { return }
        let snapshot = Snapshot(version: Snapshot.currentVersion, lengths: pageLengths)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(snapshot).write(to: url(for: key), options: .atomic)
        } catch {
            return
        }
    }

    /// 清掉整本缓存（删书时调用）。
    public func removeAll() {
        try? fileManager.removeItem(at: directory)
    }

    /// 超上限时按修改时间从旧到新删。
    public func trim() {
        guard let items = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var entries: [(url: URL, date: Date, size: Int)] = []
        var total = 0
        for item in items {
            let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let size = values?.fileSize ?? 0
            entries.append((item, values?.contentModificationDate ?? .distantPast, size))
            total += size
        }
        guard total > maxBytes else { return }

        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard total > maxBytes else { break }
            try? fileManager.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    // MARK: - 校验

    /// 每页至少 1 个字符、总长为正：空数组或 0 长度都视为坏数据。
    static func isValid(_ lengths: [Int]) -> Bool {
        guard !lengths.isEmpty else { return false }
        guard lengths.allSatisfy({ $0 > 0 }) else { return false }
        return lengths.reduce(0, +) > 0
    }
}
