import XCTest
@testable import FileReaderPure

final class DocxLiteralEditorTests: XCTestCase {

    private let singleRun = """
    <?xml version="1.0" encoding="UTF-8"?>
    <w:document><w:body><w:p><w:r><w:t>Hello world</w:t></w:r></w:p></w:body></w:document>
    """

    func testReplacesInsideSingleRun() throws {
        let result = try DocxXMLEditor.replaceLiteral(in: singleRun, target: "world", replacement: "Swift")
        XCTAssertEqual(result.replacedCount, 1)
        XCTAssertEqual(DocxXMLEditor.visibleText(in: result.xml), "Hello Swift")
    }

    func testRejectsCrossRunTarget() {
        let xml = """
        <w:document><w:body><w:p><w:r><w:t>Hel</w:t></w:r><w:r><w:t>lo</w:t></w:r></w:p></w:body></w:document>
        """
        XCTAssertThrowsError(try DocxXMLEditor.replaceLiteral(in: xml, target: "Hello", replacement: "Hi")) { error in
            XCTAssertEqual(error as? DocxLiteralError, .crossRunNotSupported)
        }
    }

    func testRejectsInstructionText() {
        let xml = """
        <w:document><w:body><w:p><w:r><w:instrText>PAGE</w:instrText></w:r></w:p></w:body></w:document>
        """
        XCTAssertThrowsError(try DocxXMLEditor.replaceLiteral(in: xml, target: "PAGE", replacement: "1")) { error in
            XCTAssertEqual(error as? DocxLiteralError, .unsupportedContext)
        }
    }

    func testRejectsDeletedText() {
        let xml = """
        <w:document><w:body><w:p><w:r><w:delText>old</w:delText></w:r></w:p></w:body></w:document>
        """
        XCTAssertThrowsError(try DocxXMLEditor.replaceLiteral(in: xml, target: "old", replacement: "new")) { error in
            XCTAssertEqual(error as? DocxLiteralError, .unsupportedContext)
        }
    }

    func testTargetNotFound() {
        XCTAssertThrowsError(try DocxXMLEditor.replaceLiteral(in: singleRun, target: "absent", replacement: "x")) { error in
            XCTAssertEqual(error as? DocxLiteralError, .targetNotFound)
        }
    }

    func testEmptyTargetRejected() {
        XCTAssertThrowsError(try DocxXMLEditor.replaceLiteral(in: singleRun, target: "", replacement: "x")) { error in
            XCTAssertEqual(error as? DocxLiteralError, .emptyTarget)
        }
    }

    func testEscapesReplacementAndKeepsOtherNodes() throws {
        let xml = """
        <w:document><w:body><w:p><w:r><w:t>金额</w:t></w:r><w:r><w:t>100</w:t></w:r></w:p></w:body></w:document>
        """
        let result = try DocxXMLEditor.replaceLiteral(in: xml, target: "100", replacement: "A&B")
        XCTAssertTrue(result.xml.contains("A&amp;B"))
        XCTAssertTrue(result.xml.contains("<w:t>金额</w:t>"))
        XCTAssertEqual(DocxXMLEditor.visibleText(in: result.xml), "金额A&B")
    }

    func testDecodesEntitiesInVisibleText() {
        let xml = """
        <w:document><w:body><w:p><w:r><w:t>A &amp; B</w:t></w:r></w:p></w:body></w:document>
        """
        XCTAssertEqual(DocxXMLEditor.visibleText(in: xml), "A & B")
    }

    func testIgnoresTabAndTableTags() {
        let xml = """
        <w:document><w:body><w:tbl><w:tr><w:tc><w:p><w:r><w:t>格</w:t></w:r><w:r><w:tab/><w:t>子</w:t></w:r></w:p></w:tc></w:tr></w:tbl></w:body></w:document>
        """
        XCTAssertEqual(DocxXMLEditor.visibleText(in: xml), "格子")
    }

    func testUnavailableArchiveThrows() async {
        let editor = DocxLiteralEditor(io: UnavailableDocxArchiveIO())
        do {
            _ = try await editor.replace(target: "a", with: "b")
            XCTFail("应抛 archiveBackendUnavailable")
        } catch {
            XCTAssertEqual(error as? DocxLiteralError, .archiveBackendUnavailable)
        }
    }
}