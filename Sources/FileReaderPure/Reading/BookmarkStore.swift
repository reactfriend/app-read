import Foundation

/// 页级书签（需求：工具栏加「书签」）。
///
/// 存一份旁挂 JSON（`相对路径 → 页码数组`），理由：
/// - 键是**库内相对路径**，容器 UUID 变化、改名、移动都不会丢（复用 `SettingsScope` 的搬键规则）；
/// - 书签很轻（一本几百页的书也就几十个整数），不值得开一张 SwiftData 表，也不该进回收站；
/// - 用文件而不是 UserDefaults：纯逻辑层在 Windows 上跑单测，`UserDefaults` 的可用性依赖平台，
///   而 `FileManager` 在这里是既有能力（回收站清单也是这么存的）。
///
/// 页码一律存 0 起的下标，界面上加 1 显示——与 `PDFDocument.page(at:)` 一致，
/// 避免「存 1 起、读 0 起」这类只在第一页才暴露的差一错。
public final class BookmarkStore {

    /// 磁盘上那份 JSON 的形状。带版本号，日后加字段不必猜老文件的含义。
    private struct Snapshot: Codable {
        var version: Int
        var pages: [String: [Int]]

        static let empty = Snapshot(version: 1, pages: [:])
    }

    private let indexURL: URL
    private let fileManager: FileManager
    private var pagesByKey: [String: [Int]]

    public init(indexURL: URL, fileManager: FileManager = .default) {
        self.indexURL = indexURL
        self.fileManager = fileManager
        self.pagesByKey = Self.load(from: indexURL, fileManager: fileManager)
    }

    /// 沙盒里的默认位置：`Documents/.reader/bookmarks.json`。
    /// 放在 `Documents` 下而不是 `Caches`：书签是用户资产，系统清缓存时不该被顺手删掉。
    public static func defaultIndexURL(fileManager: FileManager = .default) -> URL {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return documents
            .appendingPathComponent(".reader", isDirectory: true)
            .appendingPathComponent("bookmarks.json", isDirectory: false)
    }

    // MARK: - 读取

    /// 升序页码；没有书签时返回空数组。
    public func pages(for key: String) -> [Int] {
        guard !key.isEmpty else { return [] }
        return (pagesByKey[key] ?? []).sorted()
    }

    public func isBookmarked(page: Int, for key: String) -> Bool {
        guard !key.isEmpty else { return false }
        return pagesByKey[key]?.contains(page) ?? false
    }

    public func hasBookmarks(for key: String) -> Bool {
        !(pagesByKey[key]?.isEmpty ?? true)
    }

    // MARK: - 修改

    /// 返回操作后是否处于「已加书签」状态，界面据此写提示文案。
    @discardableResult
    public func toggle(page: Int, for key: String) -> Bool {
        if isBookmarked(page: page, for: key) {
            remove(page: page, for: key)
            return false
        }
        add(page: page, for: key)
        return true
    }

    public func add(page: Int, for key: String) {
        guard !key.isEmpty, page >= 0 else { return }
        var pages = pagesByKey[key] ?? []
        guard !pages.contains(page) else { return }
        pages.append(page)
        pagesByKey[key] = pages.sorted()
        persist()
    }

    public func remove(page: Int, for key: String) {
        guard !key.isEmpty, var pages = pagesByKey[key] else { return }
        pages.removeAll { $0 == page }
        if pages.isEmpty {
            pagesByKey.removeValue(forKey: key)
        } else {
            pagesByKey[key] = pages
        }
        persist()
    }

    public func removeAll(for key: String) {
        guard pagesByKey.removeValue(forKey: key) != nil else { return }
        persist()
    }

    // MARK: - 跟随改名 / 移动 / 删除（与 `SettingsStore` 同口径）

    public func rekey(from oldKey: String, to newKey: String) {
        let mapping = SettingsScope.rekeyed(pagesByKey.keys, from: oldKey, to: newKey)
        guard !mapping.isEmpty else { return }
        var next: [String: [Int]] = [:]
        for (key, pages) in pagesByKey {
            next[mapping[key] ?? key] = pages
        }
        pagesByKey = next
        persist()
    }

    public func remove(under key: String) {
        let doomed = SettingsScope.keysToRemove(under: key, in: pagesByKey.keys)
        guard !doomed.isEmpty else { return }
        for item in doomed { pagesByKey.removeValue(forKey: item) }
        persist()
    }

    // MARK: - 存储

    private func persist() {
        let snapshot = Snapshot(version: 1, pages: pagesByKey.filter { !$0.value.isEmpty })
        do {
            try fileManager.createDirectory(
                at: indexURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(snapshot).write(to: indexURL, options: .atomic)
        } catch {
            // 书签写失败不影响阅读：本次会话内仍可用内存态，下次启动回到上次成功落盘的版本
        }
    }

    private static func load(from url: URL, fileManager: FileManager) -> [String: [Int]] {
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return [:]
        }
        return snapshot.pages
    }
}
