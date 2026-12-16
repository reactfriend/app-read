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
}