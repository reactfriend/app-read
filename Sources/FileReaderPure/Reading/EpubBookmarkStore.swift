import Foundation

/// EPUB 书签（需求：阅读器工具栏「书签」）。
///
/// EPUB 是流式排版，没有稳定页码，所以书签存的是 Readium `Locator` 的 JSON
/// （章节 href + resource 内进度 + 整本书比例）。和页级书签分开存：
/// 页码数组那把键装不下 locator JSON，混在一份文件里会让两边都难读。
///
/// 存储口径与 `BookmarkStore` 完全一致：旁挂 JSON、键是库内相对路径、
/// 改名/移动跟着搬键、写失败不影响阅读（只丢本次会话的书签）。
public struct EpubBookmark: Codable, Hashable, Sendable, Identifiable {

    /// Readium `Locator` 的 JSON 串。同一位置多次加书签得到同一个值，因此用作 id。
    public let locatorJSON: String
    /// 整本书进度，0…1；列表按它排序、显示百分比。
    public let progression: Double
    /// 章节标题（Locator 自带），没有就 nil。
    public let title: String?

    public var id: String { locatorJSON }

    /// 校验与收敛都在这里做：脏数据不进内存，也就不会写回磁盘。
    public init?(locatorJSON: String?, progression: Double?, title: String?) {
        guard let cleaned = EpubLocation.sanitizedJSON(locatorJSON) else { return nil }
        self.locatorJSON = cleaned
        self.progression = EpubLocation.clampedProgression(progression) ?? 0
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.title = name.isEmpty ? nil : name
    }

    /// 从「当前位置」建书签：位置本身就是 `EpubLocation`，转换只做校验。
    public init?(location: EpubLocation, title: String? = nil) {
        self.init(
            locatorJSON: location.locatorJSON,
            progression: location.totalProgression,
            title: title
        )
    }

    /// 「42%」——与「最近阅读」「回收站剩余天数」的整数百分比口径一致。
    public var percentText: String {
        "\(Int((progression * 100).rounded()))%"
    }

    /// 列表标题：优先章节名，没有就显示百分比，绝不留空行。
    public var displayTitle: String {
        title ?? "位置 \(percentText)"
    }
}

public final class EpubBookmarkStore {

    private struct Snapshot: Codable {
        var version: Int
        var books: [String: [EpubBookmark]]

        static let empty = Snapshot(version: 1, books: [:])
    }

    /// 沿用的合法书签上限：单本书 200 条。再多说明用户需要的是「上次读到哪」而不是书签。
    public static let maxBookmarksPerBook = 200

    private let indexURL: URL
    private let fileManager: FileManager
    private var books: [String: [EpubBookmark]]

    public init(indexURL: URL, fileManager: FileManager = .default) {
        self.indexURL = indexURL
        self.fileManager = fileManager
        self.books = Self.load(from: indexURL, fileManager: fileManager)
    }

    /// 沙盒默认位置：`Documents/.reader/epub-bookmarks.json`（和页级书签同目录）。
    public static func defaultIndexURL(fileManager: FileManager = .default) -> URL {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return documents
            .appendingPathComponent(".reader", isDirectory: true)
            .appendingPathComponent("epub-bookmarks.json", isDirectory: false)
    }

    // MARK: - 读取

    /// 按进度升序，界面上就是从前往后翻的顺序。
    public func bookmarks(for key: String) -> [EpubBookmark] {
        guard !key.isEmpty else { return [] }
        return (books[key] ?? []).sorted { $0.progression < $1.progression }
    }

    public func hasBookmarks(for key: String) -> Bool {
        !(books[key]?.isEmpty ?? true)
    }

    public func isBookmarked(_ bookmark: EpubBookmark, for key: String) -> Bool {
        guard !key.isEmpty else { return false }
        return books[key]?.contains(where: { $0.locatorJSON == bookmark.locatorJSON }) ?? false
    }

    /// 当前位置是否已有书签（工具条图标的选中态）。
    public func isBookmarked(location: EpubLocation, for key: String) -> Bool {
        guard let bookmark = EpubBookmark(location: location) else { return false }
        return isBookmarked(bookmark, for: key)
    }

    // MARK: - 修改

    /// 返回操作后是否处于「已加书签」状态，界面据此写提示文案。
    @discardableResult
    public func toggle(location: EpubLocation, title: String?, for key: String) -> Bool {
        guard let bookmark = EpubBookmark(location: location, title: title) else { return false }
        if isBookmarked(bookmark, for: key) {
            remove(bookmark, for: key)
            return false
        }
        add(bookmark, for: key)
        return isBookmarked(bookmark, for: key)
    }

    /// 加满上限后返回 false，让界面能提示，而不是静默丢掉。
    @discardableResult
    public func add(_ bookmark: EpubBookmark, for key: String) -> Bool {
        guard !key.isEmpty else { return false }
        var list = books[key] ?? []
        guard !list.contains(where: { $0.locatorJSON == bookmark.locatorJSON }) else { return true }
        guard list.count < Self.maxBookmarksPerBook else { return false }
        list.append(bookmark)
        books[key] = list
        persist()
        return true
    }

    public func remove(_ bookmark: EpubBookmark, for key: String) {
        remove(locatorJSON: bookmark.locatorJSON, for: key)
    }

    public func remove(locatorJSON: String, for key: String) {
        guard !key.isEmpty, var list = books[key] else { return }
        list.removeAll { $0.locatorJSON == locatorJSON }
        if list.isEmpty {
            books.removeValue(forKey: key)
        } else {
            books[key] = list
        }
        persist()
    }

    public func removeAll(for key: String) {
        guard books.removeValue(forKey: key) != nil else { return }
        persist()
    }

    // MARK: - 跟随改名 / 移动 / 删除（与 `SettingsStore` 同口径）

    public func rekey(from oldKey: String, to newKey: String) {
        let mapping = SettingsScope.rekeyed(books.keys, from: oldKey, to: newKey)
        guard !mapping.isEmpty else { return }
        var next: [String: [EpubBookmark]] = [:]
        for (key, list) in books {
            next[mapping[key] ?? key] = list
        }
        books = next
        persist()
    }

    public func remove(under key: String) {
        let doomed = SettingsScope.keysToRemove(under: key, in: books.keys)
        guard !doomed.isEmpty else { return }
        for item in doomed { books.removeValue(forKey: item) }
        persist()
    }

    // MARK: - 存储

    private func persist() {
        let snapshot = Snapshot(version: 1, books: books.filter { !$0.value.isEmpty })
        do {
            try fileManager.createDirectory(
                at: indexURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(snapshot).write(to: indexURL, options: .atomic)
        } catch {
            // 写失败不影响阅读：本次会话内仍可用内存态，下次启动回到上次成功落盘的版本
        }
    }

    private static func load(from url: URL, fileManager: FileManager) -> [String: [EpubBookmark]] {
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return [:]
        }
        // 解码通过不等于数据可信：逐条再过一遍校验，坏 locator 直接丢，
        // 否则点它会把引擎带进未定义状态。
        var result: [String: [EpubBookmark]] = [:]
        for (key, list) in snapshot.books where !key.isEmpty {
            let valid = list.compactMap {
                EpubBookmark(locatorJSON: $0.locatorJSON, progression: $0.progression, title: $0.title)
            }
            if !valid.isEmpty { result[key] = valid }
        }
        return result
    }
}
