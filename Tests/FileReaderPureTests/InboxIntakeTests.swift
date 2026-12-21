import XCTest
@testable import FileReaderPure

/// 收件箱（文档 §5）纯逻辑用例：本机真实文件系统上跑，不依赖 iOS。
final class InboxIntakeTests: XCTestCase {

    private var root: URL!
    private var outside: URL!
    private var fileManager: FileManager!

    override func setUpWithError() throws {
        try super.setUpWithError()
        fileManager = .default
        let base = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("inbox-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("Documents", isDirectory: true)
        outside = base.appendingPathComponent("Incoming", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fileManager.removeItem(at: root.deletingLastPathComponent())
        try super.tearDownWithError()
    }

    private func makeFile(_ name: String, in directory: URL? = nil, contents: String = "hello") throws -> URL {
        let url = (directory ?? outside).appendingPathComponent(name)
        try contents.data(using: .utf8)!.write(to: url)
        return url
    }

    private func intake(sizeProvider: ((URL) -> Int64)? = nil) -> InboxIntake {
        InboxIntake(rootURL: root, sizeProvider: sizeProvider)
    }

    // MARK: - 确保存在

    func testEnsureInboxCreatesOnceAndIsIdempotent() throws {
        let store = intake()
        XCTAssertFalse(store.inboxExists())

        let first = try store.ensureInbox()
        let second = try store.ensureInbox()

        XCTAssertEqual(first, second)
        XCTAssertTrue(fileManager.fileExists(atPath: first.path))
        XCTAssertTrue(store.inboxExists())
        XCTAssertEqual(first.lastPathComponent, InboxIntake.inboxName)
    }

    func testEnsureInboxRefusesToClobberSameNamedFile() throws {
        let occupant = try makeFile(InboxIntake.inboxName, in: root)
        XCTAssertTrue(fileManager.fileExists(atPath: occupant.path))

        XCTAssertThrowsError(try intake().ensureInbox()) { error in
            XCTAssertEqual(error as? InboxError, .inboxOccupiedByFile(InboxIntake.inboxName))
        }
        // 用户文件必须原样还在
        XCTAssertTrue(fileManager.fileExists(atPath: occupant.path))
        XCTAssertFalse(intake().inboxExists())
    }

    // MARK: - 接收

    func testReceiveCopiesFileAndKeepsSource() throws {
        let source = try makeFile("报告.pdf", contents: "pdf")
        let report = try intake().receive([source])

        XCTAssertEqual(report.copiedCount, 1)
        XCTAssertEqual(report.receipts.first?.storedName, "报告.pdf")
        XCTAssertTrue(fileManager.fileExists(atPath: source.path))
        let copied = intake().inboxURL.appendingPathComponent("报告.pdf")
        XCTAssertEqual(try String(contentsOf: copied, encoding: .utf8), "pdf")
    }

    func testReceiveSameNameTwiceIncrements() throws {
        let first = try makeFile("笔记.txt")
        _ = try intake().receive([first])

        // 同名但来自另一个目录，模拟用户第二次从别处打开同名文件
        let otherDir = outside.appendingPathComponent("二次", isDirectory: true)
        try fileManager.createDirectory(at: otherDir, withIntermediateDirectories: true)
        let second = try makeFile("笔记.txt", in: otherDir, contents: "second")

        let report = try intake().receive([second])
        XCTAssertEqual(report.receipts.first?.storedName, "笔记 1.txt")
    }

    func testReceiveBatchWithDuplicateNamesIncrementsWithinBatch() throws {
        let a = try makeFile("相同.txt", in: outside, contents: "a")
        let dirB = outside.appendingPathComponent("B", isDirectory: true)
        try fileManager.createDirectory(at: dirB, withIntermediateDirectories: true)
        let b = try makeFile("相同.txt", in: dirB, contents: "b")

        let report = try intake().receive([a, b])
        XCTAssertEqual(report.copiedCount, 2)
        XCTAssertEqual(report.receipts[0].storedName, "相同.txt")
        XCTAssertEqual(report.receipts[1].storedName, "相同 1.txt")
    }

    func testReceiveRejectsOversizedFileWithoutWritingAnything() throws {
        let source = try makeFile("超大.pdf", contents: "small")
        let report = try intake(sizeProvider: { _ in ImportLimits.maxFileSizeBytes + 1 }).receive([source])

        XCTAssertEqual(report.rejectedCount, 1)
        XCTAssertEqual(report.copiedCount, 0)
        XCTAssertNotNil(report.firstRejection)
        let inboxItems = try fileManager.contentsOfDirectory(atPath: intake().inboxURL.path)
        XCTAssertTrue(inboxItems.isEmpty)
    }

    func testReceiveRejectsFolder() throws {
        let folder = outside.appendingPathComponent("资料集", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        let report = try intake().receive([folder])
        XCTAssertEqual(report.rejectedCount, 1)
        XCTAssertTrue(report.firstRejection?.contains("只收文件") == true)
    }

    func testReceiveSkipsFileAlreadyInInbox() throws {
        let source = try makeFile("已收.pdf")
        _ = try intake().receive([source])
        let inside = intake().inboxURL.appendingPathComponent("已收.pdf")

        // 从收件箱里再次「用 FileReader 打开」，不能越复制越多
        let report = try intake().receive([inside])
        XCTAssertEqual(report.skippedCount, 1)
        XCTAssertEqual(report.copiedCount, 0)
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: intake().inboxURL.path).count, 1)
    }

    func testReceivePartialFailureKeepsOtherFiles() throws {
        let good = try makeFile("好文件.txt")
        let folder = outside.appendingPathComponent("坏文件夹", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        let report = try intake().receive([good, folder])
        XCTAssertEqual(report.copiedCount, 1)
        XCTAssertEqual(report.rejectedCount, 1)
        XCTAssertTrue(fileManager.fileExists(atPath: intake().inboxURL.appendingPathComponent("好文件.txt").path))
    }

    func testReceiveSanitizesExternalName() throws {
        // 外部文件名不可信：连续空白会被压成一个（`|` `"` 这类字符在 Windows 上根本造不出文件，
        // 用跨平台都合法的「连续空格」覆盖同一段收敛逻辑）
        let source = try makeFile("会议  纪要.txt")
        let report = try intake().receive([source])
        XCTAssertEqual(report.receipts.first?.storedName, "会议 纪要.txt")
        XCTAssertTrue(fileManager.fileExists(atPath: intake().inboxURL.appendingPathComponent("会议 纪要.txt").path))
    }

    func testReceiveRejectsMissingSource() throws {
        let ghost = outside.appendingPathComponent("不存在.pdf")
        let report = try intake().receive([ghost])
        XCTAssertEqual(report.rejectedCount, 1)
        XCTAssertTrue(report.firstRejection?.contains("已不存在") == true)
    }

    func testReceiveEmptyBatchDoesNothing() throws {
        let report = try intake().receive([])
        XCTAssertTrue(report.isEmpty)
        XCTAssertFalse(intake().inboxExists(), "空批次不应顺手建收件箱")
    }

    func testReceiveRespectsBatchLimit() throws {
        let urls = (0..<(ImportLimits.maxBatchCount + 1)).map {
            outside.appendingPathComponent("f\($0).txt")
        }
        let report = try intake().receive(urls)
        XCTAssertEqual(report.rejectedCount, urls.count)
        XCTAssertEqual(report.copiedCount, 0)
        XCTAssertTrue(report.firstRejection?.contains("超过单次") == true)
    }

    func testInboxStaysOutOfRootItemLimit() throws {
        // 收件箱是系统建的容器，占根目录一格但要能建成功
        for index in 0..<ImportLimits.rootMaxItems {
            try makeFile("表\(index).txt", in: root)
        }
        XCTAssertNoThrow(try intake().ensureInbox())
        let rootItems = try fileManager.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(rootItems.count, ImportLimits.rootMaxItems + 1)
    }
}
