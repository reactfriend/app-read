import XCTest
import CoreGraphics
@testable import FileReaderCore

#if canImport(PDFKit)
import PDFKit

@MainActor
final class PDFMarkupTests: XCTestCase {

    /// 文档 §6.2：quadPoints 顺序必须是左上、右上、左下、右下。
    func testQuadPointsOrder() {
        let bounds = CGRect(x: 10, y: 20, width: 100, height: 12)
        let points = PDFAnnotationController.quadPoints(for: bounds).map(point(_:))
        XCTAssertEqual(points.count, 4)
        XCTAssertEqual(points[0], CGPoint(x: 10, y: 32))   // 左上
        XCTAssertEqual(points[1], CGPoint(x: 110, y: 32))  // 右上
        XCTAssertEqual(points[2], CGPoint(x: 10, y: 20))   // 左下
        XCTAssertEqual(points[3], CGPoint(x: 110, y: 20))  // 右下
    }

    func testPDFDisplayModeMapping() {
        XCTAssertEqual(PageTurnMode.auto.pdfDisplayMode, .singlePageContinuous)
        XCTAssertEqual(PageTurnMode.scroll.pdfDisplayMode, .singlePageContinuous)
        XCTAssertEqual(PageTurnMode.page.pdfDisplayMode, .singlePage)
    }

    func testHiddenAnnotationsRestoreWithoutDuplicates() {
        guard let document = Self.makeDocument(), let page = document.page(at: 0) else {
            return XCTFail("构造测试文档失败")
        }
        let controller = PDFAnnotationController(document: document)
        let note = controller.addTextNote(
            at: CGPoint(x: 40, y: 40),
            on: page,
            text: "批注",
            color: .systemYellow
        )
        // 诊断用：失败时这行能看出 PDFKit 到底往页上挂了什么、我们是按哪条判据在数
        print("[PDFMarkupTests] pages=\(document.pageCount) popupRaw=\(PDFAnnotationSubtype.popup.rawValue) count=\(controller.annotationCount) types=\(page.annotations.map { $0.type ?? "nil" })")
        XCTAssertEqual(controller.annotationCount, 1)

        controller.setAnnotationsHidden(true)
        XCTAssertEqual(controller.annotationCount, 0)

        // 隐藏期间新建的标注进暂存，不进 page
        let staged = PDFAnnotation(bounds: CGRect(x: 60, y: 60, width: 20, height: 20), forType: .text, withProperties: nil)
        controller.stageWhileHidden(staged, on: page)
        XCTAssertEqual(controller.annotationCount, 0)

        controller.setAnnotationsHidden(false)
        XCTAssertEqual(controller.annotationCount, 2)
        XCTAssertTrue(page.annotations.contains { $0 === note })
        XCTAssertTrue(page.annotations.contains { $0 === staged })
    }

    func testRemoveGroupRemovesAllLines() {
        guard let document = Self.makeDocument(), let page = document.page(at: 0) else {
            return XCTFail("构造测试文档失败")
        }
        let controller = PDFAnnotationController(document: document)
        let group = UUID()

        for offset in 0..<3 {
            let annotation = PDFAnnotation(
                bounds: CGRect(x: 40, y: 100 + CGFloat(offset) * 16, width: 200, height: 12),
                forType: .highlight,
                withProperties: nil
            )
            annotation.userName = group.uuidString
            page.addAnnotation(annotation)
        }
        XCTAssertEqual(controller.annotations(inGroup: group).count, 3)
        XCTAssertEqual(controller.removeGroup(group), 3)
        XCTAssertEqual(controller.annotationCount, 0)
    }

    // MARK: - 夹具

    /// UIKit 侧叫 `cgPointValue`，AppKit 只有 `pointValue`；核心测试在 macOS 也跑，按平台分流。
    private func point(_ value: NSValue) -> CGPoint {
        #if canImport(UIKit)
        return value.cgPointValue
        #else
        return value.pointValue
        #endif
    }

    static func makeDocument() -> PDFDocument? {
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
        let document = PDFDocument()
        document.insert(page, at: 0)
        return document
    }
}

#endif