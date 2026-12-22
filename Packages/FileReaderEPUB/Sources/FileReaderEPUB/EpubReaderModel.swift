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
        case ready
        case failed(String)
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var title = ""
    /// 整本书进度 0…1，顶栏显示用；来源是引擎回调，不是本地推算
    @Published private(set) var progression: Double = 0

    private(set) var navigator: EPUBNavigatorViewController?
    private(set) var publication: Publication?

    private var fileURL: URL?
    private var session: ReaderSessionStore?
    /// 最新位置：引擎每翻一页会回调多次，落库防抖，退出时强制写一次
    private var latestLocation: EpubLocation?
    private var persistTask: Task<Void, Never>?
    private static let persistDelay: Duration = .milliseconds(600)

    // MARK: - 打开

    func open(fileURL: URL, session: ReaderSessionStore, settings: ReaderSettings) async {
        self.fileURL = fileURL
        self.session = session
        phase = .loading

        do {
            let publication = try await EpubDocument.open(url: fileURL)
            self.publication = publication
            title = publication.metadata.title ?? fileURL.deletingPathExtension().lastPathComponent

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
    func note(location: EpubLocation) {
        latestLocation = location
        progression = location.totalProgression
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
        guard let navigator else { return }
        Task { @MainActor in
            _ = await navigator.go(to: entry.link, options: NavigatorGoOptions(animated: true))
        }
    }
}
