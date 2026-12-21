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
}
