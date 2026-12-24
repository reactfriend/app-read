import Foundation
import Testing
@testable import FileReaderPure

/// EPUB 书签：旁挂 JSON 的读写、跟随改名、坏数据拦在内存之外。
struct EpubBookmarkStoreTests {

    private func temporaryStore() throws -> (EpubBookmarkStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("epub-bookmark-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("epub-bookmarks.json")
        return (EpubBookmarkStore(indexURL: url), url)
    }

    private func locator(_ href: String, _ progression: Double) -> String {
        """
        {"href":"\(href)","type":"application/xhtml+xml","locations":{"progression":\(progression),"totalProgression":\(progression)}}
        """
    }

    private func location(_ href: String, _ progression: Double) -> EpubLocation {
        EpubLocation(locatorJSON: locator(href, progression), totalProgression: progression)
            ?? EpubLocation(totalProgression: progression)
    }

    @Test("加书签后能读回，并按进度升序")
    func addKeepsProgressOrder() throws {
        let (store, _) = try temporaryStore()
        let late = location("chapter3.xhtml", 0.8)
        let early = location("chapter1.xhtml", 0.1)

        #expect(store.toggle(location: late, title: "第三章", for: "book.epub"))
        #expect(store.toggle(location: early, title: "第一章", for: "book.epub"))

        let list = store.bookmarks(for: "book.epub")
        #expect(list.count == 2)
        #expect(list.first?.title == "第一章")
        #expect(list.last?.title == "第三章")
    }

    @Test("同一位置再点一次是取消，不是加第二条")
    func toggleIsIdempotentPerLocation() throws {
        let (store, _) = try temporaryStore()
        let spot = location("chapter1.xhtml", 0.25)

        #expect(store.toggle(location: spot, title: nil, for: "book.epub"))
        #expect(store.isBookmarked(location: spot, for: "book.epub"))
        #expect(!store.toggle(location: spot, title: nil, for: "book.epub"))
        #expect(store.bookmarks(for: "book.epub").isEmpty)
    }

    @Test("落到磁盘能重新读回，写文件坏了就当没有")
    func persistsAcrossInstances() throws {
        let (store, url) = try temporaryStore()
        #expect(store.toggle(location: location("c1.xhtml", 0.3), title: "一章", for: "a.epub"))

        let reopened = EpubBookmarkStore(indexURL: url)
        #expect(reopened.bookmarks(for: "a.epub").count == 1)
        #expect(reopened.bookmarks(for: "a.epub").first?.percentText == "30%")

        try Data("not json".utf8).write(to: url)
        let broken = EpubBookmarkStore(indexURL: url)
        #expect(broken.bookmarks(for: "a.epub").isEmpty)
    }

    @Test("改名跟随、移动跟着搬键、删除连子树一起清")
    func rekeyAndRemoveUnder() throws {
        let (store, _) = try temporaryStore()
        #expect(store.toggle(location: location("c1.xhtml", 0.2), title: nil, for: "小说/第一部.epub"))

        store.rekey(from: "小说/第一部.epub", to: "小说/第一卷.epub")
        #expect(store.bookmarks(for: "小说/第一部.epub").isEmpty)
        #expect(store.bookmarks(for: "小说/第一卷.epub").count == 1)

        store.remove(under: "小说")
        #expect(store.bookmarks(for: "小说/第一卷.epub").isEmpty)
    }

    @Test("坏 locator 不进内存，也不写回磁盘")
    func rejectsInvalidLocator() throws {
        let (store, url) = try temporaryStore()
        let bad = EpubLocation(totalProgression: 0.5)

        #expect(!store.toggle(location: bad, title: "无位置", for: "b.epub"))
        #expect(store.bookmarks(for: "b.epub").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("单本上限 200 条，超出返回 false 让界面提示")
    func enforcesLimit() throws {
        let (store, _) = try temporaryStore()
        for index in 0..<EpubBookmarkStore.maxBookmarksPerBook {
            let spot = location("c\(index).xhtml", Double(index) / 400)
            #expect(store.add(EpubBookmark(location: spot)!, for: "big.epub"))
        }
        let overflow = EpubBookmark(location: location("overflow.xhtml", 0.99))!
        #expect(!store.add(overflow, for: "big.epub"))
        #expect(store.bookmarks(for: "big.epub").count == EpubBookmarkStore.maxBookmarksPerBook)
    }
}
