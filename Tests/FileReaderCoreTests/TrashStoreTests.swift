import Testing
import Foundation
@testable import FileReaderCore

/// 文档 §4.3：回收站行为。用临时目录跑，可在 Windows 上执行（只依赖 Foundation）。
struct TrashStoreTests {

    private func makeRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("trash-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func writeFile(_ name: String, in root: URL, text: String = "hello") throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func moveToTrashRemovesOriginalAndRecordsEntry() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("报告.txt", in: root)
        let store = TrashStore(rootURL: root)

        let entry = try store.moveToTrash(at: file, isDirectory: false)

        #expect(entry.name == "报告.txt")
        #expect(entry.originalRelativePath == "报告.txt")
        #expect(FileManager.default.fileExists(atPath: file.path) == false)
        #expect(store.load().count == 1)
        #expect(store.load().first?.id == entry.id)
    }

    @Test func restorePutsFileBackUnderOriginalName() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("a.txt", in: root)
        let store = TrashStore(rootURL: root)
        _ = try store.moveToTrash(at: file, isDirectory: false)

        let entry = try #require(store.load().first)
        let outcome = try store.restore(entry)

        #expect(outcome == .restored(url: root.appendingPathComponent("a.txt")))
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(store.load().isEmpty)
    }

    @Test func restoreRenamesWhenNameTaken() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("a.txt", in: root, text: "old")
        let store = TrashStore(rootURL: root)
        _ = try store.moveToTrash(at: file, isDirectory: false)
        // 同名新文件占位
        try writeFile("a.txt", in: root, text: "new")

        let entry = try #require(store.load().first)
        let outcome = try store.restore(entry)

        #expect(outcome == .renamed(url: root.appendingPathComponent("a 1.txt"), newName: "a 1.txt"))
        // 原占位文件没被覆盖
        let kept = try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8)
        #expect(kept == "new")
    }

    @Test func restoreFallsBackToRootWhenParentMissing() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = root.appendingPathComponent("临时目录", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = try writeFile("b.txt", in: folder)
        let store = TrashStore(rootURL: root)
        _ = try store.moveToTrash(at: file, isDirectory: false, relativePath: "临时目录/b.txt")

        // 模拟原父目录已被删除
        try FileManager.default.removeItem(at: folder)

        let entry = try #require(store.load().first)
        let outcome = try store.restore(entry)

        #expect(outcome == .fellBackToRoot(url: root.appendingPathComponent("b.txt")))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("b.txt").path))
    }

    @Test func purgeRemovesOnlyTrashCopy() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("c.txt", in: root)
        let store = TrashStore(rootURL: root)
        _ = try store.moveToTrash(at: file, isDirectory: false)

        let entry = try #require(store.load().first)
        try store.purge(entry)

        #expect(store.load().isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path) == false)
    }

    @Test func emptyClearsEverythingAndReportsCount() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = TrashStore(rootURL: root)
        for name in ["1.txt", "2.txt", "3.txt"] {
            let file = try writeFile(name, in: root)
            _ = try store.moveToTrash(at: file, isDirectory: false)
        }

        let removed = try store.empty()

        #expect(removed == 3)
        #expect(store.load().isEmpty)
    }

    @Test func purgeExpiredOnlyRemovesOldEntries() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = TrashStore(rootURL: root)
        let oldFile = try writeFile("old.txt", in: root)
        let newFile = try writeFile("new.txt", in: root)
        let oldEntry = try store.moveToTrash(
            at: oldFile,
            isDirectory: false,
            now: Date().addingTimeInterval(-31 * 86_400)
        )
        let newEntry = try store.moveToTrash(at: newFile, isDirectory: false)

        let purged = store.purgeExpired()

        #expect(purged.count == 1)
        #expect(purged.first?.id == oldEntry.id)
        #expect(store.load().map(\.id) == [newEntry.id])
    }

    @Test func remainingDaysReflectsRetention() {
        let entry = TrashEntry(
            id: UUID(),
            originalRelativePath: "x.txt",
            name: "x.txt",
            isDirectory: false,
            deletedAt: Date(),
            byteSize: 1,
            storedName: "x"
        )
        let store = TrashStore(rootURL: URL(fileURLWithPath: "/tmp/unused"))

        #expect(store.remainingDays(for: entry) == ImportLimits.trashRetentionDays)
        #expect(store.remainingDays(for: entry, now: Date().addingTimeInterval(31 * 86_400)) == 0)
    }
}