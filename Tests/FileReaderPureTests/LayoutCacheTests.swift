import Testing
import Foundation
@testable import FileReaderPure

/// 分页缓存（`docs/技术选型与竞品对照.md` T3）。纯逻辑 + 真实文件系统，Windows 上实测。
struct LayoutCacheTests {

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("layout-cache-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func key(
        contentID: String = "4096-a-b",
        fontSize: Double = 17,
        lineSpacing: Double = 6,
        paragraphSpacing: Double = 10,
        family: String = "PingFang SC",
        width: Double = 320,
        height: Double = 620
    ) -> LayoutKey {
        LayoutKey(
            contentID: contentID,
            fontSize: fontSize,
            lineSpacing: lineSpacing,
            paragraphSpacing: paragraphSpacing,
            fontFamily: family,
            width: width,
            height: height
        )
    }

    // MARK: - key

    @Test func sameInputsProduceSameKey() {
        #expect(key() == key())
        #expect(key().digest == key().digest)
    }

    @Test func everyInputInvalidatesKey() {
        let base = key()
        #expect(key(fontSize: 18) != base)
        #expect(key(lineSpacing: 8) != base)
        #expect(key(paragraphSpacing: 12) != base)
        #expect(key(family: "Songti SC") != base)
        #expect(key(contentID: "other") != base)
        #expect(key(width: 375) != base)
        #expect(key(height: 700) != base)
    }

    @Test func subPrecisionJitterDoesNotInvalidate() {
        // 17.0001 与 17 是同一档，不能把缓存打散
        #expect(key(fontSize: 17.0001) == key(fontSize: 17))
        #expect(key(width: 320.4) == key(width: 320))
    }

    @Test func digestIsFilesystemSafe() {
        let digest = key().digest
        #expect(!digest.isEmpty)
        #expect(digest.allSatisfy { $0.isHexDigit })
    }

    // MARK: - 读写

    @Test func missThenHit() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = LayoutCache(directory: dir)
        let k = key()

        #expect(cache.pageLengths(for: k) == nil)
        cache.store(pageLengths: [100, 120, 80], for: k)
        #expect(cache.pageLengths(for: k) == [100, 120, 80])
    }

    @Test func rejectsInvalidLengthsOnWrite() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = LayoutCache(directory: dir)
        let k = key()

        cache.store(pageLengths: [], for: k)
        #expect(cache.pageLengths(for: k) == nil)
        cache.store(pageLengths: [100, 0], for: k)
        #expect(cache.pageLengths(for: k) == nil)
    }

    @Test func corruptFileIsMiss() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = LayoutCache(directory: dir)
        let k = key()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: cache.url(for: k))

        #expect(cache.pageLengths(for: k) == nil)
    }

    @Test func oldVersionIsMiss() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = LayoutCache(directory: dir)
        let k = key()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"version":0,"lengths":[10,20]}"#.utf8).write(to: cache.url(for: k))

        #expect(cache.pageLengths(for: k) == nil)
    }

    // MARK: - 清理

    @Test func trimRemovesOldestFirst() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default

        // 三个 2KB 文件，上限 3KB：按修改时间只留最新的
        var keys: [LayoutKey] = []
        for index in 0..<3 {
            let k = key(contentID: "book-\(index)")
            keys.append(k)
            let cache = LayoutCache(directory: dir)
            cache.store(pageLengths: Array(repeating: 10000, count: 200), for: k)
            let url = cache.url(for: k)
            let date = Date().addingTimeInterval(Double(index - 10) * 3600)  // 越靠前越旧
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        #expect(fm.fileExists(atPath: LayoutCache(directory: dir).url(for: keys[0]).path))

        LayoutCache(directory: dir, maxBytes: 3000).trim()

        let cache = LayoutCache(directory: dir)
        #expect(cache.pageLengths(for: keys[2]) != nil)   // 最新的一定在
        #expect(cache.pageLengths(for: keys[0]) == nil)   // 最旧的先删
    }

    @Test func removeAllClearsDirectory() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = LayoutCache(directory: dir)
        cache.store(pageLengths: [10, 20], for: key())
        cache.removeAll()

        #expect(cache.pageLengths(for: key()) == nil)
    }
}
