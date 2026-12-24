import XCTest
@testable import FileReaderPure

final class ArchiveExtractionTests: XCTestCase {

    func testDestinationNameStripsZipExtension() {
        XCTAssertEqual(
            ArchiveExtraction.destinationFolderName(for: "照片.zip", existing: []),
            "照片"
        )
    }

    func testDestinationNameAvoidsExistingFolder() {
        XCTAssertEqual(
            ArchiveExtraction.destinationFolderName(for: "照片.zip", existing: ["照片"]),
            "照片 1"
        )
    }

    func testDestinationNameForNestedExtension() {
        XCTAssertEqual(
            ArchiveExtraction.destinationFolderName(for: "a.tar.zip", existing: []),
            "a.tar"
        )
    }

    func testSkipsMacOSXAndResourceFork() {
        XCTAssertTrue(ArchiveExtraction.isSkippable(entryPath: "__MACOSX/照片/._a.jpg"))
        XCTAssertTrue(ArchiveExtraction.isSkippable(entryPath: "照片/._a.jpg"))
        XCTAssertTrue(ArchiveExtraction.isSkippable(entryPath: "照片/.DS_Store"))
        XCTAssertFalse(ArchiveExtraction.isSkippable(entryPath: "照片/a.jpg"))
    }

    func testSafePathKeepsNormalEntries() {
        XCTAssertEqual(ArchiveExtraction.safeRelativePath("照片/a.jpg"), "照片/a.jpg")
        XCTAssertEqual(ArchiveExtraction.safeRelativePath("./照片//a.jpg"), "照片/a.jpg")
        XCTAssertEqual(ArchiveExtraction.safeRelativePath("照片\\a.jpg"), "照片/a.jpg")
    }

    func testRejectsZipSlip() {
        XCTAssertNil(ArchiveExtraction.safeRelativePath("../a.jpg"))
        XCTAssertNil(ArchiveExtraction.safeRelativePath("照片/../../a.jpg"))
        XCTAssertNil(ArchiveExtraction.safeRelativePath("/etc/passwd"))
        XCTAssertNil(ArchiveExtraction.safeRelativePath("C:/Windows/a.txt"))
        XCTAssertNil(ArchiveExtraction.safeRelativePath(""))
    }

    func testFailureMessage() {
        XCTAssertEqual(
            ArchiveExtraction.failureMessage(cancelled: true, reason: nil),
            "已取消解压，已解出的部分已清理"
        )
        XCTAssertEqual(
            ArchiveExtraction.failureMessage(cancelled: false, reason: "磁盘已满"),
            "解压失败：磁盘已满"
        )
        XCTAssertEqual(
            ArchiveExtraction.failureMessage(cancelled: false, reason: nil),
            "解压失败，压缩包可能已损坏"
        )
    }

    func testOnlyFreshDestinationIsRemovedOnFailure() {
        XCTAssertTrue(ArchiveExtraction.shouldRemoveOnFailure(createdDestination: true))
        XCTAssertFalse(ArchiveExtraction.shouldRemoveOnFailure(createdDestination: false))
    }

    // MARK: - 解包计划（B35）

    func testPlanDropsSystemJunkAndZipSlip() {
        let plan = ArchiveExtraction.plan(entryPaths: [
            .init(path: "__MACOSX/照片/._a.jpg"),
            .init(path: "照片/._a.jpg"),
            .init(path: "照片/.DS_Store"),
            .init(path: "../逃逸.txt"),
            .init(path: "照片/a.jpg")
        ])
        XCTAssertEqual(plan.entries.map(\.relativePath), ["a.jpg"])
        XCTAssertEqual(plan.flattenedPrefix, "照片")
        XCTAssertEqual(plan.dropped, 4)
    }

    func testPlanFlattensSingleTopLevelFolder() {
        let plan = ArchiveExtraction.plan(entryPaths: [
            .init(path: "资料/", isDirectory: true),
            .init(path: "资料/a.txt"),
            .init(path: "资料/子目录/", isDirectory: true),
            .init(path: "资料/子目录/b.txt")
        ])
        XCTAssertEqual(plan.flattenedPrefix, "资料")
        XCTAssertEqual(plan.entries.map(\.relativePath), ["a.txt", "子目录/b.txt"])
        // 顶层目录自身的条目不落盘（它就是目标目录），算作被吃掉的一条
        XCTAssertEqual(plan.dropped, 1)
        XCTAssertEqual(plan.fileCount, 2)
    }

    func testPlanKeepsLayoutWhenRootHasLooseFiles() {
        let plan = ArchiveExtraction.plan(entryPaths: [
            .init(path: "readme.txt"),
            .init(path: "照片/a.jpg")
        ])
        XCTAssertNil(plan.flattenedPrefix)
        XCTAssertEqual(plan.entries.map(\.relativePath), ["readme.txt", "照片/a.jpg"])
    }

    func testPlanKeepsLayoutForSingleTopLevelFile() {
        let plan = ArchiveExtraction.plan(entryPaths: [.init(path: "a.jpg")])
        XCTAssertNil(plan.flattenedPrefix)
        XCTAssertEqual(plan.entries.map(\.relativePath), ["a.jpg"])
    }

    func testPlanDropsSymlinksAndDuplicates() {
        let plan = ArchiveExtraction.plan(entryPaths: [
            .init(path: "a.txt"),
            .init(path: "a.txt"),
            .init(path: "link", isSymbolicLink: true)
        ])
        XCTAssertEqual(plan.entries.map(\.relativePath), ["a.txt"])
        XCTAssertEqual(plan.dropped, 2)
    }

    func testPlanOnEmptyArchiveIsEmpty() {
        let plan = ArchiveExtraction.plan(entryPaths: [.init(path: "__MACOSX/")])
        XCTAssertTrue(plan.isEmpty)
    }
}
