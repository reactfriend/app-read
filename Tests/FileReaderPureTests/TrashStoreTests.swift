import Testing
import Foundation
@testable import FileReaderPure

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

    /// B33：回落到根目录这一条也要守 30 项上限，否则「删掉子文件夹里的文件 → 恢复」就能绕过限制
    @Test func restoreFallbackIsRejectedWhenRootIsFull() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let folder = root.appendingPathComponent("临时目录", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = try writeFile("b.txt", in: folder)
        let store = TrashStore(rootURL: root)
        _ = try store.moveToTrash(at: file, isDirectory: false, relativePath: "临时目录/b.txt")
        try FileManager.default.removeItem(at: folder)

        // 根目录补到 30 项
        for index in 0..<ImportLimits.rootMaxItems {
            try writeFile("f\(index).txt", in: root, text: "x")
        }

        let entry = try #require(store.load().first)
        #expect(throws: TrashError.self) {
            try store.restore(entry)
        }
        // 拦下后条目还在回收站里，没有被吞掉
        #expect(store.load().count == 1)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("b.txt").path) == false)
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

    // MARK: - 边界与自愈

    @Test func remainingDaysUsesCeilingAndZeroAtDeadline() {
        let now = Date()
        let store = TrashStore(rootURL: URL(fileURLWithPath: "/tmp/unused"))

        func entry(deletedSecondsAgo seconds: TimeInterval) -> TrashEntry {
            TrashEntry(
                id: UUID(),
                originalRelativePath: "x.txt",
                name: "x.txt",
                isDirectory: false,
                deletedAt: now.addingTimeInterval(-seconds),
                byteSize: 1,
                storedName: "x"
            )
        }

        // 不足一天按一天算
        #expect(store.remainingDays(for: entry(deletedSecondsAgo: 1), now: now) == 30)
        #expect(store.remainingDays(for: entry(deletedSecondsAgo: 29.5 * 86_400), now: now) == 1)
        #expect(store.remainingDays(for: entry(deletedSecondsAgo: 30 * 86_400 - 1), now: now) == 1)
        // 恰好到点、已过点都是 0（UI 文案「今天到期」）
        #expect(store.remainingDays(for: entry(deletedSecondsAgo: 30 * 86_400), now: now) == 0)
        #expect(store.remainingDays(for: entry(deletedSecondsAgo: 30 * 86_400 + 5), now: now) == 0)
    }

    @Test func restoreKeepsIncrementingWhenSeveralCandidatesTaken() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("a.txt", in: root, text: "trashed")
        let store = TrashStore(rootURL: root)
        _ = try store.moveToTrash(at: file, isDirectory: false)

        try writeFile("a.txt", in: root, text: "one")
        try writeFile("a 1.txt", in: root, text: "two")

        let entry = try #require(store.load().first)
        let outcome = try store.restore(entry)

        // 不能一次失败就放弃，要递增到 a 2.txt
        #expect(outcome == .renamed(url: root.appendingPathComponent("a 2.txt"), newName: "a 2.txt"))
        let restored = try String(contentsOf: root.appendingPathComponent("a 2.txt"), encoding: .utf8)
        #expect(restored == "trashed")
        // 两个占位文件都没被动
        let first = try String(contentsOf: root.appendingPathComponent("a.txt"), encoding: .utf8)
        let second = try String(contentsOf: root.appendingPathComponent("a 1.txt"), encoding: .utf8)
        #expect(first == "one")
        #expect(second == "two")
    }

    @Test func moveToTrashSurvivesOrphanSweep() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("solo.txt", in: root)
        let store = TrashStore(rootURL: root)
        let entry = try store.moveToTrash(at: file, isDirectory: false)

        // 刚移进来的文件不能在写入后立刻被当成孤儿清扫掉
        #expect(store.load().map(\.id) == [entry.id])
        #expect(FileManager.default.fileExists(atPath: store.trashURL.appendingPathComponent(entry.storedName).path))
    }

    @Test func loadSweepsFilesMissingFromManifest() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("kept.txt", in: root)
        let store = TrashStore(rootURL: root)
        let entry = try store.moveToTrash(at: file, isDirectory: false)

        // 清单外的孤儿（模拟旧版本「先搬文件后写清单」留下的残局），时间早已超过宽限期
        let stray = store.trashURL.appendingPathComponent("stray.txt")
        try Data("orphan".utf8).write(to: stray)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-3600)],
            ofItemAtPath: stray.path
        )

        let loaded = store.load()

        #expect(loaded.map(\.id) == [entry.id])
        #expect(FileManager.default.fileExists(atPath: stray.path) == false)
    }

    /// 刚出现的无主文件在宽限期内先留着，不能被立刻清掉（B01 的回滚窗口）。
    @Test func freshOrphanSurvivesGracePeriod() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("kept.txt", in: root)
        let store = TrashStore(rootURL: root)
        _ = try store.moveToTrash(at: file, isDirectory: false)

        let stray = store.trashURL.appendingPathComponent("fresh.txt")
        try Data("just-written".utf8).write(to: stray)

        _ = store.load()

        #expect(FileManager.default.fileExists(atPath: stray.path))
    }

    @Test func corruptManifestIsBackedUpInsteadOfSweepingFiles() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("keep.txt", in: root)
        let store = TrashStore(rootURL: root)
        let entry = try store.moveToTrash(at: file, isDirectory: false)

        // 把清单写坏
        try Data("{ not json".utf8).write(to: store.trashURL.appendingPathComponent("manifest.json"))
        let stored = store.trashURL.appendingPathComponent(entry.storedName)

        let loaded = store.load()

        // 文件还在，并且按磁盘重建出了一条可恢复的记录（显示名从 `UUID_原名` 反推）
        #expect(FileManager.default.fileExists(atPath: stored.path))
        #expect(loaded.map(\.name) == ["keep.txt"])
        // 坏清单改名留存
        let names = try FileManager.default.contentsOfDirectory(atPath: store.trashURL.path)
        #expect(names.contains { $0.hasPrefix("manifest.corrupt-") })
        // 重建后的清单已经能正常读
        #expect(store.load().count == 1)
    }

    /// B02：清单丢失时不能清空回收站，要按文件名反推出可恢复的条目。
    @Test func missingManifestRebuildsEntriesInsteadOfDeletingFiles() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("report.pdf", in: root)
        let folder = root.appendingPathComponent("资料", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let inside = try writeFile("note.txt", in: folder)

        let store = TrashStore(rootURL: root)
        _ = try store.moveToTrash(at: file, isDirectory: false, relativePath: "report.pdf")
        _ = try store.moveToTrash(at: inside, isDirectory: false, relativePath: "资料/note.txt")

        // 清单被人为删掉（备份恢复只回来一半、或写清单前崩溃）
        let manifest = store.trashURL.appendingPathComponent("manifest.json")
        try FileManager.default.removeItem(at: manifest)

        let loaded = store.load()

        #expect(Set(loaded.map(\.name)) == ["report.pdf", "note.txt"])
        #expect(FileManager.default.fileExists(atPath: manifest.path))
        // 原目录未知 → 恢复落到根目录
        #expect(loaded.first { $0.name == "note.txt" }?.originalRelativePath == "note.txt")
    }

    /// B01：搬文件失败时清单要回滚，文件必须原地不动。
    @Test func moveFailureRollsBackManifestAndKeepsFile() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("important.txt", in: root)
        let store = TrashStore(rootURL: root, fileManager: MoveFailingFileManager())

        #expect(throws: TrashError.self) {
            try store.moveToTrash(at: file, isDirectory: false)
        }
        #expect(FileManager.default.fileExists(atPath: file.path))

        let reader = TrashStore(rootURL: root)
        #expect(reader.load().isEmpty)
        let trashNames = try FileManager.default.contentsOfDirectory(atPath: reader.trashURL.path)
        #expect(!trashNames.contains { $0.hasSuffix("important.txt") })
    }

    @Test func storedNameParsesBackToDisplayName() {
        let id = UUID()
        let parsed = TrashStore.parseStoredName("\(id.uuidString)_年度 报告_v2.pdf")
        #expect(parsed.id == id)
        #expect(parsed.displayName == "年度 报告_v2.pdf")

        let fallback = TrashStore.parseStoredName("not-a-uuid.txt")
        #expect(fallback.id == nil)
        #expect(fallback.displayName == "not-a-uuid.txt")
    }

    @Test func manifestStoresISO8601Dates() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("time.txt", in: root)
        let store = TrashStore(rootURL: root)
        _ = try store.moveToTrash(at: file, isDirectory: false)

        let text = try String(
            contentsOf: store.trashURL.appendingPathComponent("manifest.json"),
            encoding: .utf8
        )
        // ISO 8601：形如 2026-10-13T08:00:00Z，而不是 2001 起算的浮点数
        #expect(text.contains("deletedAt"))
        let isoPattern = try Regex(#""deletedAt"\s*:\s*"\d{4}-\d{2}-\d{2}T"#)
        #expect(text.firstMatch(of: isoPattern) != nil)
    }

    @Test func trashDirectoryIsExcludedFromICloudBackup() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("backup.txt", in: root)
        let store = TrashStore(rootURL: root)
        _ = try store.moveToTrash(at: file, isDirectory: false)

        let values = try store.trashURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #if os(iOS) || os(macOS)
        #expect(values.isExcludedFromBackup == true)
        #else
        // Windows / Linux 的 Foundation 不落盘这个标志，读回来恒为 nil，
        // 因此只验证目录确实建出来了；这一项只在 Apple 平台上可观测。
        #expect(FileManager.default.fileExists(atPath: store.trashURL.path))
        #endif
    }

    /// B30：清单重建时不能拿文件修改时间当删除时间，否则「半年没改动」的文件
    /// 会当场判过期、启动即被真删。
    @Test func rebuiltEntriesStartRetentionTodayInsteadOfModificationDate() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = TrashStore(rootURL: root)
        try FileManager.default.createDirectory(at: store.trashURL, withIntermediateDirectories: true)

        // 手搓一个「清单已丢」的局面：目录里有文件、没有 manifest，且修改时间是 200 天前
        let stored = store.trashURL.appendingPathComponent("\(UUID().uuidString)_旧笔记.txt")
        try Data("旧内容".utf8).write(to: stored)
        let longAgo = Date().addingTimeInterval(-200 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: stored.path)

        let loaded = store.loadDetailed()

        #expect(loaded.didRebuildIndex)
        let entry = try #require(loaded.entries.first)
        #expect(entry.name == "旧笔记.txt")
        // 删除时间取「现在」，不是 200 天前
        #expect(abs(entry.deletedAt.timeIntervalSinceNow) < 120)
        #expect(store.remainingDays(for: entry) == ImportLimits.trashRetentionDays)

        // 关键后果：重建后第一次惰性清理不能把这文件真删掉
        let purged = store.purgeExpired()
        #expect(purged.isEmpty)
        #expect(FileManager.default.fileExists(atPath: stored.path))
    }

    /// B30 的对照面：清单完好时，磁盘上的修改时间完全不参与过期判定。
    @Test func intactManifestIgnoresModificationDate() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }

        let file = try writeFile("keep.txt", in: root)
        let store = TrashStore(rootURL: root)
        let entry = try store.moveToTrash(at: file, isDirectory: false, relativePath: "keep.txt")

        // 把回收站里的副本改成「一年前动过」，再重新读清单
        let stored = store.trashURL.appendingPathComponent(entry.storedName)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-365 * 86_400)],
            ofItemAtPath: stored.path
        )

        let loaded = store.loadDetailed()
        #expect(!loaded.didRebuildIndex)
        let again = try #require(loaded.entries.first)
        #expect(abs(again.deletedAt.timeIntervalSince(entry.deletedAt)) < 2)
        #expect(store.purgeExpired().isEmpty)
    }
}

/// 只让 `moveItem` 失败，其余文件操作照常——用来验证清单回滚路径。
private final class MoveFailingFileManager: FileManager {

    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        throw CocoaError(.fileWriteUnknown)
    }
}