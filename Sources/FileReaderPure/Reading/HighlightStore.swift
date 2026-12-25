import Foundation

/// 按「字符区间」记的正文画线（需求：工具栏的「画线」）。
///
/// 为什么存字符区间而不是页码：
/// - 改字号 / 字体 / 页边距 / 旋转都会改变分页，页码会指错地方；字符区间永远指向同一段字；
/// - 与设备无关，`UTF-16` 偏移和 `NSAttributedString` 的 `NSRange` 同一坐标系。
///
/// 存法沿用书签那一套：旁挂 JSON，键是**库内相对路径**，改名 / 移动跟着搬键。
public final class HighlightStore {

    /// 一条画线：起点 + 长度（`UTF-16`）。
    public struct Span: Codable, Hashable, Sendable {
        public var location: Int
        public var length: Int

        public init(location: Int, length: Int) {
            self.location = location
            self.length = length
        }

        public init(_ range: NSRange) {
            self.location = range.location
            self.length = range.length
        }

        public var range: NSRange { NSRange(location: location, length: length) }
    }

    private struct Snapshot: Codable, Sendable {
        var version: Int
        var spans: [String: [Span]]
    }

    /// 单本上限：再多的画线也没人翻得过来，防止一份文件把 JSON 写成几兆。
    public static let maxSpansPerFile = 500

    private let indexURL: URL
    private let fileManager: FileManager
    private var spansByKey: [String: [Span]]

    public init(indexURL: URL, fileManager: FileManager = .default) {
        self.indexURL = indexURL
        self.fileManager = fileManager
        self.spansByKey = Self.load(from: indexURL, fileManager: fileManager)
    }

    /// 沙盒里的默认位置：`Documents/.reader/highlights.json`（和书签同目录，用户资产不进缓存）。
    public static func defaultIndexURL(fileManager: FileManager = .default) -> URL {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return documents
            .appendingPathComponent(".reader", isDirectory: true)
            .appendingPathComponent("highlights.json", isDirectory: false)
    }

    // MARK: - 读取

    /// 按起点升序返回；没有画线时返回空数组。
    public func spans(for key: String) -> [Span] {
        guard !key.isEmpty else { return [] }
        return (spansByKey[key] ?? []).sorted { $0.location < $1.location }
    }

    public func ranges(for key: String) -> [NSRange] {
        spans(for: key).map(\.range)
    }

    /// 该页（字符区间）里有没有画线，工具条按钮据此显示实心。
    public func hasSpan(intersecting page: NSRange, for key: String) -> Bool {
        guard page.length > 0 else { return false }
        return spans(for: key).contains { NSIntersectionRange($0.range, page).length > 0 }
    }

    // MARK: - 修改

    /// 点一段：已画过就取消，没画过就加上。返回操作后该段是否处于已画线状态。
    @discardableResult
    public func toggle(_ range: NSRange, for key: String) -> Bool {
        guard !key.isEmpty, range.length > 0 else { return false }
        let existing = spans(for: key)
        let hit = TextParagraphs.intersections(of: range, in: existing.map(\.range))
        if hit.isEmpty {
            add(range, for: key)
            return true
        }
        remove(ranges: hit, for: key)
        return false
    }

    public func add(_ range: NSRange, for key: String) {
        guard !key.isEmpty, range.length > 0, range.location >= 0 else { return }
        var spans = spans(for: key)
        guard spans.count < Self.maxSpansPerFile else { return }
        // 已经被完全覆盖就不重复写；部分重叠的只保留新区间（用户是在重画这一段）
        spans.removeAll { NSIntersectionRange($0.range, range).length > 0 }
        spans.append(Span(range))
        spans.sort { $0.location < $1.location }
        spansByKey[key] = spans
        persist()
    }

    public func remove(ranges: [NSRange], for key: String) {
        guard !key.isEmpty, var spans = spansByKey[key], !spans.isEmpty else { return }
        for range in ranges {
            spans.removeAll { NSIntersectionRange($0.range, range).length > 0 }
        }
        if spans.isEmpty {
            spansByKey.removeValue(forKey: key)
        } else {
            spans.sort { $0.location < $1.location }
            spansByKey[key] = spans
        }
        persist()
    }

    public func removeAll(for key: String) {
        guard spansByKey.removeValue(forKey: key) != nil else { return }
        persist()
    }

    // MARK: - 跟随改名 / 移动 / 删除（与 `SettingsStore` 同口径）

    public func rekey(from oldKey: String, to newKey: String) {
        let mapping = SettingsScope.rekeyed(spansByKey.keys, from: oldKey, to: newKey)
        guard !mapping.isEmpty else { return }
        var next: [String: [Span]] = [:]
        for (key, spans) in spansByKey {
            next[mapping[key] ?? key] = spans
        }
        spansByKey = next
        persist()
    }

    public func remove(under key: String) {
        let doomed = SettingsScope.keysToRemove(under: key, in: spansByKey.keys)
        guard !doomed.isEmpty else { return }
        for item in doomed { spansByKey.removeValue(forKey: item) }
        persist()
    }

    // MARK: - 存储

    private func persist() {
        let snapshot = Snapshot(version: 1, spans: spansByKey.filter { !$0.value.isEmpty })
        do {
            try fileManager.createDirectory(
                at: indexURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(snapshot).write(to: indexURL, options: .atomic)
        } catch {
            // 写失败不影响本次阅读：内存态继续可用，下次启动回到上次成功落盘的版本
        }
    }

    private static func load(from url: URL, fileManager: FileManager) -> [String: [Span]] {
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return [:]
        }
        return snapshot.spans
    }
}
