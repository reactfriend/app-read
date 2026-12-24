import XCTest
import CoreGraphics
@testable import FileReaderCore

#if canImport(PDFKit)
import PDFKit

/// 批注写回的往返用例（macOS 跑 `swift test`，iOS 侧由模拟器编译兜底）。
///
/// 覆盖 2026-12-22 修的三条：
/// - B24 手绘 / 签名写回后必须还看得见 —— 验收方式是把重开的页面**真的画一遍**再数像素，
///   不信「注释对象还在」这种间接证据（自绘 `draw` 不可序列化就是这么漏的）；
/// - B29 位图的坐标映射必须把笔迹落在位图内（映射错了就是一张全透明图，等于没存）；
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
        let stamp = try XCTUnwrap(
            savedPage.annotations.first { $0.type?.lowercased() == "stamp" },
            "写回后应留下一条图片注释，实际：\(types)"
        )
        XCTAssertTrue(
            PDFAnnotationController.covers(stamp.bounds, ink.bounds),
            "图片注释应落在原笔迹的位置，实际 \(stamp.bounds) vs \(ink.bounds)"
        )

        let painted = Self.nonWhitePixelCount(page: savedPage)
        print("[B24] ink 重开后绘制像素=\(painted) 注释类型=\(types) 字节含 AP=\(Self.markerCount(of: url, "/AP"))")
        XCTAssertGreaterThan(painted, 50, "重开的页面里画不出笔迹 —— 文件里那条注释没有可渲染的外观")
    }

    /// 签名走另一条取图路径（直接用 UIImage / NSImage），单独守一条。
    func testSignatureSurvivesSaveAndReopen() throws {
        let url = try Self.makeBlankPDF()
        defer { try? FileManager.default.removeItem(at: url) }

        let document = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(document.page(at: 0))
        let controller = PDFAnnotationController(document: document)

        let bitmap = try XCTUnwrap(Self.makeSignatureBitmap(), "构造签名位图失败")
        let image = try XCTUnwrap(PDFAnnotationController.platformImage(from: bitmap), "位图转平台图片失败")
        let bound = CGRect(x: 300, y: 200, width: 160, height: 60)
        _ = controller.addSignature(image: image, at: bound, on: page)

        _ = try controller.save(to: url)

        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let savedPage = try XCTUnwrap(reopened.page(at: 0))
        let stamp = try XCTUnwrap(
            savedPage.annotations.first { $0.type?.lowercased() == "stamp" },
            "签名没写回文件，实际：\(savedPage.annotations.map { $0.type ?? "nil" })"
        )
        XCTAssertTrue(PDFAnnotationController.covers(stamp.bounds, bound))

        let painted = Self.nonWhitePixelCount(page: savedPage)
        print("[B24] signature 重开后绘制像素=\(painted) 字节含 AP=\(Self.markerCount(of: url, "/AP"))")
        XCTAssertGreaterThan(painted, 20, "重开的页面里画不出签名")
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

    // MARK: - B21：保存后保持原来的隐藏态

    func testSaveKeepsAnnotationsHiddenWhenUserHadHiddenThem() throws {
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
        controller.stageWhileHidden(highlight, on: page)

        controller.setAnnotationsHidden(true)
        XCTAssertFalse(controller.isAnnotationDisplayEnabled)

        _ = try controller.save(to: url)

        XCTAssertFalse(
            controller.isAnnotationDisplayEnabled,
            "保存只是写文件的必要步骤，不该把用户手动设的「隐藏批注」改成显示"
        )
        XCTAssertEqual(controller.annotationCount, 0, "隐藏态下页面上不该有注释")

        // 文件里必须真的写进去了：隐藏是显示层的事，不是不保存
        let reopened = try XCTUnwrap(PDFDocument(url: url))
        let savedPage = try XCTUnwrap(reopened.page(at: 0))
        XCTAssertEqual(savedPage.annotations.count, 1)

        // 用户再点一次「显示注释」，那条高亮要能回来
        controller.setAnnotationsHidden(false)
        XCTAssertEqual(controller.annotationCount, 1)
    }

    /// 可见态保存后不能被顺手切成隐藏（回归方向相反的那一半）
    func testSaveKeepsAnnotationsVisibleWhenUserHadThemVisible() throws {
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
        controller.stageWhileHidden(highlight, on: page)

        _ = try controller.save(to: url)

        XCTAssertTrue(controller.isAnnotationDisplayEnabled)
        XCTAssertEqual(controller.annotationCount, 1)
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

    /// 把页面（含注释）画进位图，数非白像素 —— 判的是用户重开后**看得见**什么。
    static func nonWhitePixelCount(page: PDFPage) -> Int {
        page.displaysAnnotations = true
        let box: PDFDisplayBox = .mediaBox
        let bounds = page.bounds(for: box)
        let width = Int(bounds.width)
        let height = Int(bounds.height)
        guard width > 0, height > 0,
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return 0 }

        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        page.draw(with: box, to: context)

        guard let image = context.makeImage(),
              let data = image.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data)
        else { return 0 }

        let length = CFDataGetLength(data)
        var count = 0
        var index = 0
        while index + 4 <= length {
            // 任一通道明显暗于白色就算画到了东西（笔迹是深色）
            if bytes[index] < 160 || bytes[index + 1] < 160 || bytes[index + 2] < 160 {
                count += 1
            }
            index += 4
        }
        return count
    }

    static func markerCount(of url: URL, _ marker: String) -> Int {
        guard let data = try? Data(contentsOf: url) else { return 0 }
        let needle = Array(marker.utf8)
        let hay = [UInt8](data)
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var index = 0
        while index + needle.count <= hay.count {
            if hay[index] == needle[0], Array(hay[index..<(index + needle.count)]) == needle {
                count += 1
                index += needle.count
            } else {
                index += 1
            }
        }
        return count
    }

    /// 统计非全透明像素。位图上下文是 premultipliedLast，最后一个字节即 alpha。
    static func opaquePixelCount(_ image: CGImage) -> Int {
        guard let data = image.dataProvider?.data else { return 0 }
        let length = CFDataGetLength(data)
        guard let bytes = CFDataGetBytePtr(data) else { return 0 }
        var count = 0
        var index = 0
        while index + 4 <= length {
            if bytes[index + 3] > 0 { count += 1 }
            index += 4
        }
        return count
    }
}

#endif
