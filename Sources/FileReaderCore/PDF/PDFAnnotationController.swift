#if canImport(PDFKit)
import Foundation
import Observation
import PDFKit
import CoreGraphics

/// 文档 §6：PDF 批注的唯一入口。UI 只与它交互，不直接操作 `PDFAnnotation`。
///
/// 已实现：高亮 / 下划线 / 删除线（逐行四边形）、文本旁注、手绘、签名、显隐暂存、写回校验。
/// 未验证：全部方法均未在真机运行；`quadrilateralPoints` 对齐见文档 §13.4 V1–V3。
@MainActor
@Observable
public final class PDFAnnotationController {

    public private(set) var document: PDFDocument

    /// 文档 §6.4：显隐是视图层状态，不写 PDF、不影响 `PendingAnnotationSync`。
    public private(set) var isAnnotationDisplayEnabled = true

    /// 是否还有未写回文件的修改。写回成功或放弃修改后归零。
    public private(set) var hasUnsavedChanges = false

    private var hiddenAnnotations: [Int: [PDFAnnotation]] = [:]

    public init(document: PDFDocument) {
        self.document = document
    }

    // MARK: - 统计

    public var annotationCount: Int {
        Self.annotationCount(in: document)
    }

    public static func annotationCount(in document: PDFDocument) -> Int {
        var total = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            total += countUserAnnotations(in: page.annotations)
        }
        return total
    }

    /// 只数用户意义上的标注：弹窗容器（`Popup`）是文本旁注的附属物，PDFKit 会随旁注一起挂在页上。
    /// 把它算成独立一条，用户会看到「加了 1 个旁注，批注数却是 2」。
    ///
    /// 两条判据任一命中即排除：被别的标注用 `popup` 引用的对象、类型名为 `Popup` 的标注。
    /// 只按类型字符串判断在部分系统版本上会漏（大小写与 rawValue 不一致），所以先走引用关系。
    /// 隐藏 / 恢复仍按 `page.annotations` 原样搬运，弹窗不丢。
    static func countUserAnnotations(in annotations: [PDFAnnotation]) -> Int {
        var containerIDs = Set<ObjectIdentifier>()
        for annotation in annotations where annotation.popup != nil {
            containerIDs.insert(ObjectIdentifier(annotation.popup!))
        }
        return annotations.filter { annotation in
            if containerIDs.contains(ObjectIdentifier(annotation)) { return false }
            if let type = annotation.type, type.lowercased() == "popup" { return false }
            return true
        }.count
    }

    // MARK: - 高亮 / 下划线 / 删除线

    /// 逐行创建标注：每行一条 annotation，`userName` 存 groupId 用于整组删除。
    /// - Note: 跨页选区按 `selection.pages` 逐页处理。
    @discardableResult
    public func addLineMarkup(
        selection: PDFSelection,
        type: PDFAnnotationSubtype = .highlight,
        color: PlatformColor,
        groupId: UUID = UUID(),
        contents: String? = nil
    ) -> [PDFAnnotation] {
        guard !selection.pages.isEmpty else { return [] }
        var created: [PDFAnnotation] = []

        for page in selection.pages {
            for line in selection.selectionsByLine() where line.pages.first === page {
                let bounds = line.bounds(for: page)
                guard bounds.width > 0.5, bounds.height > 0.5 else { continue }

                let annotation = PDFAnnotation(bounds: bounds, forType: type, withProperties: nil)
                annotation.color = color
                annotation.userName = groupId.uuidString
                if let contents, !contents.isEmpty { annotation.contents = contents }
                // ISO 32000 QuadPoints 顺序：左上、右上、左下、右下（默认用户空间，y 轴向上）
                annotation.quadrilateralPoints = Self.quadPoints(for: bounds)

                attach(annotation, to: page)
                created.append(annotation)
            }
        }
        if !created.isEmpty { hasUnsavedChanges = true }
        return created
    }

    static func quadPoints(for bounds: CGRect) -> [NSValue] {
        [
            pointValue(CGPoint(x: bounds.minX, y: bounds.maxY)),
            pointValue(CGPoint(x: bounds.maxX, y: bounds.maxY)),
            pointValue(CGPoint(x: bounds.minX, y: bounds.minY)),
            pointValue(CGPoint(x: bounds.maxX, y: bounds.minY))
        ]
    }

    /// `NSValue` 打包 CGPoint 的初始化器在两端标签不同：UIKit 是 `cgPoint:`，
    /// AppKit 是 `point:`。Core 会被 macOS 上的 `swift test` 一起编译，必须分流。
    private static func pointValue(_ point: CGPoint) -> NSValue {
        #if canImport(UIKit)
        return NSValue(cgPoint: point)
        #else
        return NSValue(point: point)
        #endif
    }

    // MARK: - 文本旁注

    @discardableResult
    public func addTextNote(
        at point: CGPoint,
        on page: PDFPage,
        text: String,
        color: PlatformColor,
        groupId: UUID = UUID()
    ) -> PDFAnnotation {
        let bounds = CGRect(x: point.x, y: point.y, width: 24, height: 24)
        let annotation = PDFAnnotation(bounds: bounds, forType: .text, withProperties: nil)
        annotation.contents = text
        annotation.color = color
        annotation.iconType = .comment
        annotation.userName = groupId.uuidString
        attach(annotation, to: page)
        hasUnsavedChanges = true
        return annotation
    }

    // MARK: - 手绘

    /// 文档 §6.2：手绘用矢量路径。写回后第三方阅读器是否识别需按 §13.4 V7 验证，
    /// 未通过时降级为图片注释（见 `SignaturePDFAnnotation` 的做法）。
    @discardableResult
    public func addInk(
        strokes: [InkStroke],
        on page: PDFPage,
        color: PlatformColor,
        groupId: UUID = UUID()
    ) -> PDFAnnotation? {
        let allPoints = strokes.flatMap(\.points)
        guard !allPoints.isEmpty else { return nil }

        let minX = allPoints.map(\.x).min() ?? 0
        let maxX = allPoints.map(\.x).max() ?? 0
        let minY = allPoints.map(\.y).min() ?? 0
        let maxY = allPoints.map(\.y).max() ?? 0
        let padding: CGFloat = 4
        let bounds = CGRect(
            x: minX - padding,
            y: minY - padding,
            width: max(1, maxX - minX + padding * 2),
            height: max(1, maxY - minY + padding * 2)
        )

        let annotation = InkPDFAnnotation(bounds: bounds, strokes: strokes, strokeColor: color)
        annotation.userName = groupId.uuidString
        attach(annotation, to: page)
        hasUnsavedChanges = true
        return annotation
    }

    // MARK: - 签名

    /// 签名图以注释形式叠加，`bounds` 由用户拖拽决定。
    @discardableResult
    public func addSignature(
        image: PlatformImage,
        at bounds: CGRect,
        on page: PDFPage,
        groupId: UUID = UUID()
    ) -> PDFAnnotation {
        let annotation = SignaturePDFAnnotation(bounds: bounds, image: image)
        annotation.userName = groupId.uuidString
        attach(annotation, to: page)
        hasUnsavedChanges = true
        return annotation
    }

    // MARK: - 修改

    public func updateColor(of annotation: PDFAnnotation, to color: PlatformColor) {
        annotation.color = color
        hasUnsavedChanges = true
    }

    public func updateContents(of annotation: PDFAnnotation, to text: String) {
        annotation.contents = text
        hasUnsavedChanges = true
    }

    // MARK: - 删除

    @discardableResult
    public func remove(_ annotation: PDFAnnotation, from page: PDFPage) -> Bool {
        guard page.annotations.contains(where: { $0 === annotation }) else { return false }
        page.removeAnnotation(annotation)
        hasUnsavedChanges = true
        return true
    }

    /// 按 groupId 删除整组（一行一条 annotation 的高亮靠它整体删除）。
    @discardableResult
    public func removeGroup(_ groupId: UUID) -> Int {
        let key = groupId.uuidString
        var removed = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations where annotation.userName == key {
                page.removeAnnotation(annotation)
                removed += 1
            }
        }
        hiddenAnnotations = hiddenAnnotations.mapValues { list in
            list.filter { $0.userName != key }
        }
        if removed > 0 { hasUnsavedChanges = true }
        return removed
    }

    /// 批量删除（批注列表的「全部删除」用）。按对象标识匹配，不受类型判断影响。
    @discardableResult
    public func remove(_ annotations: [PDFAnnotation]) -> Int {
        let targets = Set(annotations.map(ObjectIdentifier.init))
        guard !targets.isEmpty else { return 0 }

        var removed = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations where targets.contains(ObjectIdentifier(annotation)) {
                page.removeAnnotation(annotation)
                removed += 1
            }
        }
        hiddenAnnotations = hiddenAnnotations.mapValues { list in
            list.filter { !targets.contains(ObjectIdentifier($0)) }
        }
        if removed > 0 { hasUnsavedChanges = true }
        return removed
    }

    /// 列出某组的所有标注（用于整组改色、整组高亮态展示）。
    public func annotations(inGroup groupId: UUID) -> [PDFAnnotation] {
        let key = groupId.uuidString
        var result: [PDFAnnotation] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            result.append(contentsOf: page.annotations.filter { $0.userName == key })
        }
        return result
    }

    // MARK: - 显隐（文档 §6.4）

    /// 隐藏：把每页 `annotations` 暂存到内存并按页移除。
    public func setAnnotationsHidden(_ hidden: Bool) {
        guard hidden != !isAnnotationDisplayEnabled else { return }

        if hidden {
            hiddenAnnotations.removeAll()
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else { continue }
                hiddenAnnotations[index] = page.annotations
                page.annotations.forEach { page.removeAnnotation($0) }
            }
            isAnnotationDisplayEnabled = false
        } else {
            restoreHiddenAnnotations()
            isAnnotationDisplayEnabled = true
        }
    }

    /// 隐藏期间新建的标注：直接进暂存，不要加到 page 上，否则显示时会重复加回。
    public func stageWhileHidden(_ annotation: PDFAnnotation, on page: PDFPage) {
        attach(annotation, to: page)
    }

    /// 所有 `add*` 方法的唯一挂载入口：可见时挂到页上，隐藏时进暂存。
    private func attach(_ annotation: PDFAnnotation, to page: PDFPage) {
        guard !isAnnotationDisplayEnabled else {
            page.addAnnotation(annotation)
            return
        }
        let index = document.index(for: page)
        guard index != NSNotFound, index >= 0, index < document.pageCount else { return }
        hiddenAnnotations[index, default: []].append(annotation)
    }

    /// 保存前必须调用：把暂存的标注加回页面，否则导出的 PDF 会缺标注。
    public func restoreHiddenAnnotations() {
        for (index, list) in hiddenAnnotations {
            guard let page = document.page(at: index) else { continue }
            let existing = Set(page.annotations.map { ObjectIdentifier($0) })
            for annotation in list where !existing.contains(ObjectIdentifier(annotation)) {
                page.addAnnotation(annotation)
            }
        }
        hiddenAnnotations.removeAll()
    }

    // MARK: - 写回（文档 §6.3 阶段二）

    public struct SaveReceipt: Equatable, Sendable {
        public let annotationCount: Int
        public let byteCount: Int
    }

    /// 写回流程：强制恢复显隐 → 导出 → 重新加载校验批注数 → 同目录副本 → 原子替换。
    /// 校验不一致时抛错且**不覆盖原文件**。
    @discardableResult
    public func save(to url: URL) throws -> SaveReceipt {
        restoreHiddenAnnotations()
        isAnnotationDisplayEnabled = true

        let expected = annotationCount
        guard let data = document.dataRepresentation() else {
            throw PDFAnnotationError.writeBackFailed(reason: "PDFDocument.dataRepresentation() 返回空")
        }
        guard let reloaded = PDFDocument(data: data) else {
            throw PDFAnnotationError.writeBackFailed(reason: "导出数据无法被 PDFDocument 重新加载")
        }
        let actual = Self.annotationCount(in: reloaded)
        guard actual == expected else {
            throw PDFAnnotationError.writeBackVerificationFailed(expected: expected, actual: actual)
        }

        try Self.atomicWrite(data, to: url)
        hasUnsavedChanges = false
        return SaveReceipt(annotationCount: actual, byteCount: data.count)
    }

    static func atomicWrite(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let temp = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            try data.write(to: temp, options: .atomic)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw PDFAnnotationError.writeBackFailed(reason: error.localizedDescription)
        }
    }
}

// MARK: - 错误

public enum PDFAnnotationError: Error, Equatable, Sendable {
    case documentUnavailable
    case emptySelection
    case groupNotFound
    case writeBackVerificationFailed(expected: Int, actual: Int)
    case writeBackFailed(reason: String)

    public var message: String {
        switch self {
        case .documentUnavailable:
            return "文档不可用"
        case .emptySelection:
            return "没有选中文字"
        case .groupNotFound:
            return "找不到这组批注"
        case .writeBackVerificationFailed(let expected, let actual):
            return "保存失败：批注可能不完整（预期 \(expected) 处，实际 \(actual) 处），已保留原文件"
        case .writeBackFailed(let reason):
            return "保存失败：\(reason)"
        }
    }
}

// MARK: - 自绘标注

public struct InkStroke: Sendable, Equatable {
    public var points: [CGPoint]
    public var lineWidth: CGFloat

    public init(points: [CGPoint], lineWidth: CGFloat = 2) {
        self.points = points
        self.lineWidth = lineWidth
    }
}

/// 手绘标注：路径绘制在注释层。是否被第三方阅读器识别见 §13.4 V7。
public final class InkPDFAnnotation: PDFAnnotation {

    public let strokes: [InkStroke]
    private let strokeColor: PlatformColor

    public init(bounds: CGRect, strokes: [InkStroke], strokeColor: PlatformColor) {
        self.strokes = strokes
        self.strokeColor = strokeColor
        super.init(bounds: bounds, forType: .ink, withProperties: nil)
        self.color = strokeColor
    }

    required public init?(coder: NSCoder) {
        self.strokes = []
        self.strokeColor = .black
        super.init(coder: coder)
    }

    public override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }

        context.translateBy(x: bounds.minX, y: bounds.minY)
        context.setStrokeColor(strokeColor.cgColor)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        for stroke in strokes where stroke.points.count > 1 {
            context.setLineWidth(stroke.lineWidth)
            context.beginPath()
            context.move(to: stroke.points[0])
            for point in stroke.points.dropFirst() {
                context.addLine(to: point)
            }
            context.strokePath()
        }
    }
}

/// 签名标注：图片缩放绘制进 bounds。
public final class SignaturePDFAnnotation: PDFAnnotation {

    private let image: PlatformImage

    public init(bounds: CGRect, image: PlatformImage) {
        self.image = image
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
    }

    required public init?(coder: NSCoder) {
        self.image = PlatformImage()
        super.init(coder: coder)
    }

    public override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }

        guard let cgImage = Self.cgImage(from: image) else { return }
        // PDF 坐标系 y 轴向上，CGImage 绘制按 y 轴向下，先就地翻转再画，否则签名是倒的
        context.translateBy(x: bounds.minX, y: bounds.minY)
        context.translateBy(x: 0, y: bounds.size.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(cgImage, in: CGRect(origin: .zero, size: bounds.size))
    }

    private static func cgImage(from image: PlatformImage) -> CGImage? {
        #if canImport(UIKit)
        return image.cgImage
        #elseif canImport(AppKit)
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        return nil
        #endif
    }
}

#endif