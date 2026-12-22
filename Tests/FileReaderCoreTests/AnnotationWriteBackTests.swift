import XCTest
import CoreGraphics
@testable import FileReaderCore

#if canImport(PDFKit)
import PDFKit

/// 批注写回的真往返用例（macOS 可跑，iOS 侧走模拟器）。
///
/// 覆盖 2026-12-22 修的三条：
/// - B24 手绘写回后必须仍在文件里（靠外观流，而不是靠 PDFKit 不可序列化的自绘 `draw`）；
/// - B29 手绘位图的坐标映射必须把笔迹落在位图内（映射错了就是一张透明图，等于没存）；
/// - B26 隐藏态下删除的注释不许在保存后复活。
@MainActor
final class AnnotationWriteBackTests: XCTestCase {

    // MARK: - B24：保存 → 重开，笔迹还在

    func testInkSurvivesSaveAndReopen() throws {
        let url = try Self.makeBlankPDF()
        defer { try? FileManager.default.removeItem(at: url) }

        let document = try XCTUnwrap(PDFDocument(url: url), "打不开测试 PDF")
        let page = try XCTUnwrap(document.page(at: 0))
        let controller = PDFAnnotationController(document: document)

        let strokes = [
            InkStroke(
                points: [CGPoint(x: 120, y: 640), CGPoint(x: 180, y: 660), CGPoint(x: 240, y: 620)],
                lineWidth: 3
            )
        ]
        let ink = try XCTUnwrap(controller.addInk(strokes: strokes, on: page, color: .systemBlue))
        XCTAssertTrue(controller.hasUnsavedChanges)

        _ = try controller.save(to: url)
        XCTAssertFalse(controller.hasUnsavedChanges, "保存成功后应清掉未保存标记")

        // 屏幕上仍是自绘对象（PDFView 靠它的 draw 显示）；压平只发生在文件那一侧
        XCTAssertTrue(
            page.annotations.contains { $0 === ink },
            "内存文档不应被压平，否则保存后屏幕上的笔迹会立刻消失"
        )

        let reopened = try XCTUnwrap(PDFDocument(url: url), "写回后的文件打不开")
        let savedPage = try XCTUnwrap(reopened.page(at: 0))
        let types = savedPage.annotations.map { $0.type ?? "nil" }
        let stamps = savedPage.annotations.filter { $0.type?.lowercased() == "stamp" }
        XCTAssertEqual(stamps.count, 1, "写回后应留下一条图片注释，实际：\(types)")

        let stamp = try XCTUnwrap(stamps.first)
        XCTAssertNotNil(
            stamp.value(forAnnotationKey: PDFAnnotationKey(rawValue: "AP")),
            "图片注释没带外观流 —— 重开就是空白"
        )
        XCTAssertTrue(
            PDFAnnotationController.covers(stamp.bounds, ink.bounds),
            "图片注释应落在原笔迹的位置，实际 \(stamp.bounds) vs \(ink.bounds)"
        )
    }

    /// 签名走的是另一条取图路径（直接用 UIImage / NSImage），单独守一条。
    func testSignatureSurvivesSaveAndReopen() throws {
        let url = try Self.makeBlankPDF()
        defer { try? FileManager.default.removeItem(at: url) }

        let document = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(document.page(at: 0))
        let controller = PDFAnnotationController(document: document)

        let bitmap = try XCTUnwrap(Self.makeSignatureBitmap(), "构造签名位图失败")
        let image = try XCTUnwrap(PDFAnnotationController.platformImage(from: bitmap))
        let annotation = controller.addSignature(
            image: image,
            at: CGRect(x: 300, y: 200, width: 160, height: 60),
            on: page
        )

        _ = try controller.save(to: url)

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let savedPage = try XCTUnwrap(reopened.page(at: 0))
        let stamp = try XCTUnwrap(
            savedPage.annotations.first { $0.type?.lowercased() == "stamp" },
            "签名没写回文件，实际：\(savedPage.annotations.map { $0.type ?? "nil" })"
        )
        XCTAssertNotNil(stamp.value(forAnnotationKey: PDFAnnotationKey(rawValue: "AP")))
        XCTAssertTrue(PDFAnnotationController.covers(stamp.bounds, annotation.bounds))
    }

    // MARK: - B29：位图里真的画到了笔迹

    func testInkBitmapHasPixels() throws {
        let bounds = CGRect(x: 116, y: 616, width: 128, height: 48)
        let annotation = InkPDFAnnotation(
            bounds: bounds,
            strokes: [InkStroke(points: [CGPoint(x: 120, y: 640), CGPoint(x: 240, y: 620)], lineWidth: 3)],
            strokeColor: .systemBlue
        )
        let bitmap = try XCTUnwrap(PDFAnnotationController.renderBitmap(for: annotation))
        XCTAssertEqual(bitmap.width, 512, "4 倍采样：128pt → 512px")
        XCTAssertEqual(bitmap.height, 192)
        // 坐标映射写错（例如多做一次 translate）会把笔迹画到位图外，出来是一张全透明图
        XCTAssertGreaterThan(Self.opaquePixelCount(bitmap), 0, "位图里没有笔迹像素 —— 坐标映射错了")
    }

    // MARK: - B26：隐藏态删除不许复活

    func testDeletingWhileHiddenDoesNotComeBack() throws {
        let url = try Self.makeBlankPDF()
        defer { try? FileManager.default.removeItem(at: url) }

        let document = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(document.page(at: 0))
        let controller = PDFAnnotationController(document: document)

        let highlight = PDFAnnotation(
            bounds: CGRect(x: 60, y: 700, width: 200, height: 14),
            forType: .highlight,
            withProperties: nil
        )
        highlight.userName = UUID().uuidString
        // 可见态下 stageWhileHidden 等价于直接挂到页上
        controller.stageWhileHidden(highlight, on: page)
        XCTAssertEqual(controller.annotationCount, 1)
        XCTAssertFalse(controller.hasUnsavedChanges)

        controller.setAnnotationsHidden(true)
        XCTAssertEqual(controller.annotationCount, 0, "隐藏后页面上不该还有注释")

        XCTAssertTrue(controller.remove(highlight, from: page), "隐藏态删除也算删成功")
        XCTAssertTrue(
            controller.hasUnsavedChanges,
            "隐藏态删除也是一处改动，否则不会出现「保存批注」，退出也不提示"
        )

        controller.setAnnotationsHidden(false)
        XCTAssertEqual(controller.annotationCount, 0, "删掉的注释不能跟着 restore 复活")
    }

    // MARK: - 夹具

    /// 用 CGPDFContext 写一份真实的单页 PDF：`PDFPage()` 拼出来的空页在往返里不一定可靠。
    static func makeBlankPDF() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fr-annot-\(UUID().uuidString).pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            throw XCTSkip("无法创建 PDF 上下文，跳过")
        }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(mediaBox)
        context.endPDFPage()
        context.closePDF()
        return url
    }

    /// 一张带透明底的小位图，模拟签名板输出。
    static func makeSignatureBitmap() -> CGImage? {
        let width = 80
        let height = 30
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.setLineWidth(2)
        context.move(to: CGPoint(x: 6, y: 8))
        context.addCurve(
            to: CGPoint(x: 74, y: 22),
            control1: CGPoint(x: 30, y: 34),
            control2: CGPoint(x: 50, y: 0)
        )
        context.strokePath()
        return context.makeImage()
    }

    /// 统计非全透明像素。位图上下文是 premultipliedLast，最后一个字节即 alpha。
    static func opaquePixelCount(_ image: CGImage) -> Int {
        guard let data = image.dataProvider?.data else { return 0 }
        let length = CFDataGetLength(data)
        guard let bytes = CFDataGetBytePtr(data) else { return 0 }
        let bytesPerPixel = 4
        var count = 0
        var index = 0
        while index + bytesPerPixel <= length {
            if bytes[index + 3] > 0 { count += 1 }
            index += bytesPerPixel
        }
        return count
    }
}

#endif
