import XCTest
@testable import FileReaderPure

final class FileNamingTests: XCTestCase {

    func testValidateRejectsEmptyAndWhitespace() {
        XCTAssertThrowsError(try FileNaming.validateUserInput("")) { error in
            XCTAssertEqual(error as? FileNamingError, .emptyName)
        }
        XCTAssertThrowsError(try FileNaming.validateUserInput("   \n")) { error in
            XCTAssertEqual(error as? FileNamingError, .emptyName)
        }
    }

    func testValidateRejectsIllegalCharacters() {
        XCTAssertThrowsError(try FileNaming.validateUserInput("报告/终稿")) { error in
            guard case .illegalCharacters(let chars)? = error as? FileNamingError else {
                return XCTFail("应抛 illegalCharacters")
            }
            XCTAssertEqual(chars, ["/"])
        }
    }

    func testValidateRejectsTooLong() {
        let name = String(repeating: "字", count: 81)
        XCTAssertThrowsError(try FileNaming.validateUserInput(name)) { error in
            XCTAssertEqual(error as? FileNamingError, .tooLong(limit: 80))
        }
    }

    func testValidateTrimsAndAccepts() throws {
        XCTAssertEqual(try FileNaming.validateUserInput("  读书笔记  "), "读书笔记")
    }

    func testSplit() {
        XCTAssertEqual(FileNaming.split("a.tar.gz").base, "a.tar")
        XCTAssertEqual(FileNaming.split("a.tar.gz").pathExtension, "gz")
        XCTAssertEqual(FileNaming.split("README").base, "README")
        XCTAssertNil(FileNaming.split("README").pathExtension)
    }

    func testUniqueNameIncrements() {
        let name = FileNaming.uniqueName(base: "报告", pathExtension: "pdf", existing: ["报告.pdf"])
        XCTAssertEqual(name, "报告 1.pdf")
    }

    func testUniqueNameIsCaseInsensitive() {
        let name = FileNaming.uniqueName(base: "Report", pathExtension: "PDF", existing: ["report.pdf"])
        XCTAssertEqual(name, "Report 1.PDF")
    }

    func testUniqueNameFreeWhenNoConflict() {
        let name = FileNaming.uniqueName(base: "报告", pathExtension: "pdf", existing: ["别的.pdf"])
        XCTAssertEqual(name, "报告.pdf")
    }

    func testPasteCopyNaming() {
        let first = FileNaming.uniqueName(
            base: "报告", pathExtension: "pdf",
            existing: ["报告.pdf"], strategy: .pasteCopy
        )
        XCTAssertEqual(first, "报告 副本.pdf")

        let second = FileNaming.uniqueName(
            base: "报告", pathExtension: "pdf",
            existing: ["报告.pdf", "报告 副本.pdf"], strategy: .pasteCopy
        )
        XCTAssertEqual(second, "报告 副本 2.pdf")
    }

    func testFolderWithoutExtension() {
        let name = FileNaming.uniqueName(base: "收件箱", pathExtension: nil, existing: ["收件箱"])
        XCTAssertEqual(name, "收件箱 1")
    }

    func testSanitizeStripsIllegalCharacters() {
        XCTAssertEqual(FileNaming.sanitize("a/b:c*?.txt"), "abc.txt")
        XCTAssertEqual(FileNaming.sanitize("   "), "未命名")
    }

    func testFallbackName() {
        XCTAssertEqual(FileNaming.fallbackName(existing: []), "未命名.txt")
        XCTAssertEqual(FileNaming.fallbackName(existing: ["未命名.txt"]), "未命名 1.txt")
    }

    // MARK: - B34：字符数合法但字节数超限

    /// 70 个 emoji = 70 字符（≤80）但 280 字节（>255）：旧实现放过去，写盘时 `copyItem` 抛 ENAMETOOLONG
    func testValidateRejectsNameThatIsShortEnoughButTooManyBytes() {
        let name = String(repeating: "😀", count: 70)
        XCTAssertLessThanOrEqual(name.count, FileNaming.maxNameLength)
        XCTAssertGreaterThan(name.utf8.count, FileNaming.maxNameByteCount)

        XCTAssertThrowsError(try FileNaming.validateUserInput(name)) { error in
            XCTAssertEqual(error as? FileNamingError, .tooLongBytes(limit: 255))
        }
    }

    /// 截断后仍然保留扩展名，且字符、字节两条限制都满足
    func testSanitizeKeepsExtensionAndRespectsByteLimit() {
        let raw = String(repeating: "😀", count: 80) + ".txt"
        let name = FileNaming.sanitize(raw)

        XCTAssertTrue(name.hasSuffix(".txt"), "截断不该把扩展名丢掉，实际：\(name)")
        XCTAssertLessThanOrEqual(name.utf8.count, FileNaming.maxNameByteCount)
        XCTAssertLessThanOrEqual(name.count, FileNaming.maxNameLength)
    }

    /// 生成「 1」这类序号后，名字本身也得合法：旧实现只截原始名，追加序号后又超了
    func testUniqueNameStaysWithinLimitsAfterIncrementing() {
        let base = String(repeating: "字", count: 80)
        let taken = base + ".pdf"
        let name = FileNaming.uniqueName(base: base, pathExtension: "pdf", existing: [taken])

        XCTAssertNotEqual(name, taken)
        XCTAssertLessThanOrEqual(name.utf8.count, FileNaming.maxNameByteCount)
        XCTAssertLessThanOrEqual(name.count, FileNaming.maxNameLength)
        XCTAssertTrue(name.hasSuffix(".pdf"), "序号名也要保留扩展名，实际：\(name)")
    }

    /// 粘贴副本策略的序号更长（「 副本 2」），同样不能越界
    func testPasteCopyNameStaysWithinLimits() {
        let base = String(repeating: "😀", count: 60)
        let existing = [base + ".txt", base + FileNaming.pasteSuffix + ".txt"]
        let name = FileNaming.uniqueName(
            base: base, pathExtension: "txt", existing: existing, strategy: .pasteCopy
        )

        XCTAssertLessThanOrEqual(name.utf8.count, FileNaming.maxNameByteCount)
        XCTAssertLessThanOrEqual(name.count, FileNaming.maxNameLength)
        XCTAssertFalse(existing.contains(name))
    }
}