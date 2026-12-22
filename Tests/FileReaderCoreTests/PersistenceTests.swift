import XCTest
import SwiftData
@testable import FileReaderCore

/// 文档 §4.4 / §5：旁挂记录跟着文件系统走，文件没了记录就必须消失。
final class PersistenceTests: XCTestCase {

    private var temporaryRoot: URL!

    override func setUpWithError() throws {
        temporaryRoot = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("FileReaderPersistenceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryRoot {
            try? FileManager.default.removeItem(at: temporaryRoot)
        }
        temporaryRoot = nil
    }

    // MARK: - 夹具

    private func makeContext() throws -> ModelContext {
        let container = try PersistenceSchema.makeContainer(inMemory: true)
        return ModelContext(container)
    }

    @discardableResult
    private func writeFile(_ relativePath: String) throws -> URL {
        let url = temporaryRoot.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("pdf".utf8).write(to: url)
        return url
    }

    // MARK: - 级联

    func testCascadeMatchesOnlyFolderDescendants() {
        XCTAssertTrue(PersistenceCascade.matches("报告/年报.pdf", key: "报告", isDirectory: true))
        XCTAssertTrue(PersistenceCascade.matches("报告", key: "报告", isDirectory: true))
        XCTAssertFalse(PersistenceCascade.matches("报告 2/年报.pdf", key: "报告", isDirectory: true))
        // 文件不能把「名字以它开头」的兄弟文件带走
        XCTAssertFalse(PersistenceCascade.matches("报告.pdf.bak", key: "报告.pdf", isDirectory: false))
        // 空 key = 整个文件库清空
        XCTAssertTrue(PersistenceCascade.matches("任意/路径.pdf", key: "", isDirectory: true))
    }

    func testRemovingFolderClearsRecentAndPendingForDescendants() throws {
        let context = try makeContext()
        context.insert(RecentFile(relativePath: "报告/年报.pdf", displayName: "年报.pdf"))
        context.insert(RecentFile(relativePath: "报告/季报.pdf", displayName: "季报.pdf"))
        context.insert(RecentFile(relativePath: "笔记.md", displayName: "笔记.md"))
        context.insert(PendingAnnotationSync(relativePath: "报告/年报.pdf"))
        try context.save()

        PersistenceCascade.remove(relativePath: "报告", isDirectory: true, context: context)

        let recents = try context.fetch(FetchDescriptor<RecentFile>())
        XCTAssertEqual(recents.map(\.relativePath), ["笔记.md"])
        let pendings = try context.fetch(FetchDescriptor<PendingAnnotationSync>())
        XCTAssertTrue(pendings.isEmpty)
    }

    // MARK: - 对账

    func testReconcileDropsRecordsForMissingFiles() throws {
        let context = try makeContext()
        try writeFile("保留.pdf")
        context.insert(RecentFile(relativePath: "保留.pdf", displayName: "保留.pdf"))
        context.insert(RecentFile(relativePath: "已删除.pdf", displayName: "已删除.pdf"))
        context.insert(PendingAnnotationSync(relativePath: "已删除.pdf"))
        try context.save()

        let result = PersistenceCascade.reconcile(rootURL: temporaryRoot, context: context)

        XCTAssertEqual(result.removedRecent, 1)
        XCTAssertEqual(result.removedPending, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<RecentFile>()).map(\.relativePath), ["保留.pdf"])
        XCTAssertTrue(try context.fetch(FetchDescriptor<PendingAnnotationSync>()).isEmpty)
    }

    func testReconcileKeepsRecordsWhoseFilesStillExist() throws {
        let context = try makeContext()
        try writeFile("深层/目录/文档.pdf")
        context.insert(RecentFile(relativePath: "深层/目录/文档.pdf", displayName: "文档.pdf"))
        try context.save()

        let result = PersistenceCascade.reconcile(rootURL: temporaryRoot, context: context)

        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(try context.fetch(FetchDescriptor<RecentFile>()).count, 1)
    }

    func testReconcileIgnoresTrashDirectory() throws {
        let context = try makeContext()
        // `.trash` 是隐藏目录：文件在回收站里不算「还在文件库」
        try writeFile(".trash/manifest.json")
        context.insert(RecentFile(relativePath: ".trash/manifest.json", displayName: "manifest.json"))
        try context.save()

        let result = PersistenceCascade.reconcile(rootURL: temporaryRoot, context: context)

        XCTAssertEqual(result.removedRecent, 1)
    }

    // MARK: - 最近阅读模型

    func testProgressUsesFirstPageAsNonZero() {
        let row = RecentFile(relativePath: "a.pdf", displayName: "a.pdf", lastPageIndex: 0, pageCount: 10)
        XCTAssertEqual(row.progress, 0.1, accuracy: 0.0001)
        XCTAssertEqual(row.progressDescription, "10%")
        XCTAssertEqual(row.pageDescription, "第 1 / 10 页")
    }

    func testProgressClampsAtLastPage() {
        let row = RecentFile(relativePath: "a.pdf", displayName: "a.pdf", lastPageIndex: 9, pageCount: 10)
        XCTAssertEqual(row.progress, 1.0, accuracy: 0.0001)
        XCTAssertEqual(row.progressDescription, "100%")
    }

    func testProgressIsEmptyForFormatsWithoutPages() {
        let row = RecentFile(relativePath: "a.docx", displayName: "a.docx")
        XCTAssertFalse(row.hasProgress)
        XCTAssertEqual(row.progress, 0)
        XCTAssertEqual(row.progressDescription, "")
        XCTAssertEqual(row.pageDescription, "")
    }

    // MARK: - 改键（改名 / 移动保留阅读记忆）

    func testRekeyKeepsProgressWhenFileRenamed() throws {
        let context = try makeContext()
        let row = RecentFile(relativePath: "报告.pdf", displayName: "报告.pdf", lastPageIndex: 36, pageCount: 100)
        context.insert(row)
        try context.save()

        let rewritten = PersistenceCascade.rekey(
            from: "报告.pdf",
            to: "季度报告.pdf",
            isDirectory: false,
            context: context
        )

        XCTAssertEqual(rewritten, 1)
        let recents = try context.fetch(FetchDescriptor<RecentFile>())
        XCTAssertEqual(recents.map(\.relativePath), ["季度报告.pdf"])
        // 进度必须原样保留，这是「改名后还记得读到哪」的关键
        XCTAssertEqual(recents.first?.lastPageIndex, 36)
        XCTAssertEqual(recents.first?.pageCount, 100)
    }

    func testRekeyRewritesDescendantsWhenFolderMoved() throws {
        let context = try makeContext()
        context.insert(RecentFile(relativePath: "报告/年报.pdf", displayName: "年报.pdf", lastPageIndex: 3, pageCount: 9))
        context.insert(RecentFile(relativePath: "报告/季报.pdf", displayName: "季报.pdf"))
        context.insert(RecentFile(relativePath: "笔记.md", displayName: "笔记.md"))
        context.insert(PendingAnnotationSync(relativePath: "报告/年报.pdf"))
        try context.save()

        let rewritten = PersistenceCascade.rekey(
            from: "报告",
            to: "归档/报告",
            isDirectory: true,
            context: context
        )

        XCTAssertEqual(rewritten, 2)
        // 这里只关心「哪些行被改了路径」，不关心返回顺序：
        // SwiftData 的取回顺序不保证，中文串排序又受 Unicode 归一化影响，
        // 按数组逐位比较会在不同平台/语言环境下假失败。
        let paths = try context.fetch(FetchDescriptor<RecentFile>()).map(\.relativePath)
        XCTAssertEqual(paths.count, 3)
        XCTAssertEqual(Set(paths), ["归档/报告/年报.pdf", "归档/报告/季报.pdf", "笔记.md"])

        let pendings = try context.fetch(FetchDescriptor<PendingAnnotationSync>())
        XCTAssertTrue(pendings.isEmpty, "改名后旧的崩溃兜底标记应当清掉")
    }

    func testRekeyDropsOldRowWhenTargetAlreadyRecorded() throws {
        let context = try makeContext()
        context.insert(RecentFile(relativePath: "a.pdf", displayName: "a.pdf"))
        context.insert(RecentFile(relativePath: "b.pdf", displayName: "b.pdf", lastPageIndex: 9, pageCount: 10))
        try context.save()

        let rewritten = PersistenceCascade.rekey(
            from: "a.pdf",
            to: "b.pdf",
            isDirectory: false,
            context: context
        )

        XCTAssertEqual(rewritten, 0)
        let recents = try context.fetch(FetchDescriptor<RecentFile>())
        XCTAssertEqual(recents.map(\.relativePath), ["b.pdf"])
        XCTAssertEqual(recents.first?.lastPageIndex, 9, "保留目标那条的进度")
    }

    // MARK: - 待同步标记

    func testPendingSyncUsesRelativePathAsUniqueKey() throws {
        let context = try makeContext()
        context.insert(PendingAnnotationSync(relativePath: "报告/a.pdf"))
        try context.save()

        let fetched = try context.fetch(FetchDescriptor<PendingAnnotationSync>())
        XCTAssertEqual(fetched.first?.relativePath, "报告/a.pdf")
    }
}