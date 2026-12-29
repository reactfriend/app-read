import Foundation
import SwiftUI
import ReadiumShared
import ReadiumNavigator
import FileReaderCore
import FileReaderPure
import FileReaderUI

/// EPUB 阅读器的状态机：打开 → 渲染 → 汇报位置。
///
/// 视图层只管摆 UI（进度、错误、顶栏），解析与续读都在这儿，
/// 这样「位置写回」只有一条路径，不会出现两个地方各存一份进度。
@MainActor
final class EpubReaderModel: ObservableObject {

    enum Phase: Equatable {
        case loading
        /// 目录已可读、正文还在初始化（T6：先出目录，慢书不用干等转圈）
        case outline
        case ready
        case failed(String)
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var title = ""
    /// 整本书进度 0…1，顶栏显示用；来源是引擎回调，不是本地推算
    @Published private(set) var progression: Double = 0
    /// 本书书签（按进度升序），工具条与书签面板共用这一份
    @Published private(set) var bookmarks: [EpubBookmark] = []
    /// 当前位置是否已加书签，决定工具条图标是实心还是空心
    @Published private(set) var isCurrentBookmarked = false

    private(set) var navigator: EPUBNavigatorViewController?
    private(set) var publication: Publication?

    private var fileURL: URL?
    private var session: ReaderSessionStore?
    /// 书签存旁挂 JSON，键是库内相对路径（与设置、页级书签同口径）
    private var bookmarkStore: EpubBookmarkStore?
    private var bookmarkKey = ""
    /// 最新位置：引擎每翻一页会回调多次，落库防抖，退出时强制写一次
    /// 打开阶段的章节跳转请求：正文还没建好时先记着，就绪后立刻执行
    private var pendingLink: ReadiumShared.Link?
    private var latestLocation: EpubLocation?
    /// 当前章节名，加书签时一起存，书签列表才有可读的标题
    private var latestChapterTitle: String?
    private var persistTask: Task<Void, Never>?
    private static let persistDelay: Duration = .milliseconds(600)

    // MARK: - 打开

    func open(fileURL: URL, session: ReaderSessionStore, settings: ReaderSettings) async {
        self.fileURL = fileURL
        self.session = session
        phase = .loading
        prepareBookmarks(fileURL: fileURL)

        do {
            let publication = try await EpubDocument.open(url: fileURL)
            self.publication = publication
            title = publication.metadata.title ?? fileURL.deletingPathExtension().lastPathComponent

            // T6：目录来自 OPF manifest，不需要排版就能读。
            // 先把它摆出来，让慢书在正文初始化期间也能挑章，而不是只盯着转圈。
            if !toc.isEmpty {
                phase = .outline
                await Task.yield()
            }

            // CI 走查用：把「打开慢」这档做得可控，才拍得到目录先出那一屏（DEBUG 专用，Release 无此路径）
            if let delay = ScreenshotLaunch.openDelayMilliseconds {
                try? await Task.sleep(for: .milliseconds(delay))
            }

            // 续读：精确位置优先，坏了退回比例，两边都没有就从头开始
            let saved = session.epubLocation(for: fileURL)
            var initialLocator: Locator?
            if let saved {
                initialLocator = await EpubDocument.locator(for: saved, in: publication)
            }

            let navigator = try makeNavigator(
                publication: publication,
                initialLocation: initialLocator,
                settings: settings
            )
            self.navigator = navigator
            progression = saved?.totalProgression ?? 0

            // 只刷「读过」这一笔；位置由回调写，避免刚打开就把上次的位置覆盖成 0
            session.markOpened(fileURL: fileURL, epubLocation: saved ?? EpubLocation(totalProgression: 0))
            phase = .ready

            // 用户在目录里先点的那一章：正文刚就绪，这里补上那次跳转
            if let pending = pendingLink {
                pendingLink = nil
                _ = await navigator.go(to: pending, options: NavigatorGoOptions(animated: false))
            }
        } catch {
            phase = .failed((error as? LocalizedError)?.errorDescription ?? "EPUB 打开失败：\(error.localizedDescription)")
        }
    }

    private func makeNavigator(
        publication: Publication,
        initialLocation: Locator?,
        settings: ReaderSettings
    ) throws -> EPUBNavigatorViewController {
        guard !publication.isRestricted else { throw EpubDocument.Failure.restricted }
        let config = EPUBNavigatorViewController.Configuration(
            preferences: EpubPreferencesBuilder.make(from: settings)
        )
        do {
            return try EPUBNavigatorViewController(
                publication: publication,
                initialLocation: initialLocation,
                config: config
            )
        } catch {
            throw EpubDocument.Failure.navigator(error)
        }
    }

    // MARK: - 设置

    /// 设置改动即时生效：Readium 会重排正文，位置由引擎自己保持。
    func apply(settings: ReaderSettings) {
        navigator?.submitPreferences(EpubPreferencesBuilder.make(from: settings))
    }

    // MARK: - 位置

    /// 引擎回调：先更新内存，再防抖写回。
    func note(location: EpubLocation, chapterTitle: String? = nil) {
        latestLocation = location
        if let chapterTitle, !chapterTitle.isEmpty {
            latestChapterTitle = chapterTitle
        }
        progression = location.totalProgression
        isCurrentBookmarked = bookmarkStore?.isBookmarked(location: location, for: bookmarkKey) ?? false
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: Self.persistDelay)
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }

    /// 退出阅读器时强制落库，别把最后几页丢掉。
    func flush() {
        persistTask?.cancel()
        persist()
    }

    private func persist() {
        guard let latestLocation, let fileURL, let session else { return }
        session.updateProgress(fileURL: fileURL, epubLocation: latestLocation)
    }

    // MARK: - 书签

    /// 打开时先认领本书的键：键是相对 `Documents` 的路径，改名/移动由文件库侧 rekey 跟随。
    private func prepareBookmarks(fileURL: URL) {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileURL.deletingLastPathComponent()
        let store = EpubBookmarkStore(indexURL: EpubBookmarkStore.defaultIndexURL())
        bookmarkStore = store
        bookmarkKey = SettingsScope.key(for: fileURL, in: root)
        reloadBookmarks()
    }

    private func reloadBookmarks() {
        guard let bookmarkStore else {
            bookmarks = []
            isCurrentBookmarked = false
            return
        }
        bookmarks = bookmarkStore.bookmarks(for: bookmarkKey)
        if let latestLocation {
            isCurrentBookmarked = bookmarkStore.isBookmarked(location: latestLocation, for: bookmarkKey)
        } else {
            isCurrentBookmarked = false
        }
    }

    /// 工具条按钮：加/取消当前位置的书签。返回操作后的状态，界面据此提示。
    @discardableResult
    func toggleBookmark() -> Bool {
        guard let bookmarkStore, let latestLocation else { return false }
        let on = bookmarkStore.toggle(
            location: latestLocation,
            title: latestChapterTitle,
            for: bookmarkKey
        )
        reloadBookmarks()
        return on
    }

    func removeBookmark(_ bookmark: EpubBookmark) {
        bookmarkStore?.remove(bookmark, for: bookmarkKey)
        reloadBookmarks()
    }

    func go(to bookmark: EpubBookmark) {
        guard let navigator, let locator = EpubDocument.locator(fromJSON: bookmark.locatorJSON) else { return }
        Task { @MainActor in
            _ = await navigator.go(to: locator, options: NavigatorGoOptions(animated: true))
        }
    }

    // MARK: - 搜索

    /// 一条搜索结果。`locator` 直接拿引擎给的那条去跳转，不自己拼位置。
    struct SearchHit: Identifiable {
        let id: String
        let title: String
        let snippet: String
        let locator: ReadiumShared.Locator
    }

    /// 结果上限：再多对用户没意义，还会把面板撑成一本索引。
    private static let maxSearchHits = 100

    /// 全文搜索。返回 `(命中, 错误文案)`，两边互斥：
    /// 没有搜索服务的书（纯图片 EPUB）不是错误，用空结果 + 说明区分。
    func search(_ query: String) async -> (hits: [SearchHit], failure: String?) {
        guard let publication else { return ([], "这本书还没打开成功，稍后再试。") }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ([], nil) }
        guard publication.isSearchable else { return ([], "这本书没有可检索的文字层。") }

        switch await publication.search(query: trimmed) {
        case let .failure(error):
            return ([], Self.message(for: error))
        case let .success(iterator):
            var hits: [SearchHit] = []
            await iterator.forEach { collection in
                for locator in collection.locators where hits.count < Self.maxSearchHits {
                    let text = locator.text.sanitized()
                    let snippet = [text.before, text.highlight, text.after]
                        .compactMap { $0 }
                        .joined()
                    hits.append(SearchHit(
                        id: (try? locator.jsonString()) ?? "\(hits.count)",
                        title: locator.title ?? "搜索结果",
                        snippet: snippet.isEmpty ? "（该位置没有可显示的文字）" : snippet,
                        locator: locator
                    ))
                }
            }
            return (hits, nil)
        }
    }

    private static func message(for error: SearchError) -> String {
        switch error {
        case .publicationNotSearchable:
            return "这本书没有可检索的文字层。"
        case .badQuery:
            return "这个搜索词引擎处理不了，换个词试试。"
        case .reading:
            return "搜索时读不到部分内容，结果可能不完整。"
        }
    }

    func go(to hit: SearchHit) {
        guard let navigator else { return }
        Task { @MainActor in
            _ = await navigator.go(to: hit.locator, options: NavigatorGoOptions(animated: true))
        }
    }

    // MARK: - 目录

    /// 章节树（文档 §9 目录）。`children` 递归，最多展开两层，够用且不刷屏。
    /// `Link` 必须写成 `ReadiumShared.Link`：这个文件同时 import SwiftUI，
    /// 而 SwiftUI 里也有个 `Link`（跳转控件），裸写会 ambiguous。
    struct TOCEntry: Identifiable {
        let id = UUID()
        let title: String
        let depth: Int
        let link: ReadiumShared.Link
    }

    var toc: [TOCEntry] {
        guard let publication else { return [] }
        var entries: [TOCEntry] = []
        func visit(_ links: [ReadiumShared.Link], depth: Int) {
            guard depth <= 1 else { return }
            for link in links {
                let name = link.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                entries.append(TOCEntry(
                    title: name.isEmpty ? "未命名章节" : name,
                    depth: depth,
                    link: link
                ))
                visit(link.children, depth: depth + 1)
            }
        }
        visit(publication.manifest.tableOfContents, depth: 0)
        return entries
    }

    func go(to entry: TOCEntry) {
        guard let navigator else {
            // 目录先出时正文还没建好：先记下这一章，就绪后补跳
            pendingLink = entry.link
            return
        }
        Task { @MainActor in
            _ = await navigator.go(to: entry.link, options: NavigatorGoOptions(animated: true))
        }
    }
}
