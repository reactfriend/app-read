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
        let onPage = page.annotations.contains(where: { $0 === annotation })
        // B26：隐藏态下注释不在页面上，而在隐藏暂存里。只摘页面等于什么都没做，
        // 保存前 `restoreHiddenAnnotations` 会把它原样加回来 —— 用户以为删了，重开又出现。
        let wasStaged = forget(annotation)
        guard onPage || wasStaged else { return false }
        if onPage { page.removeAnnotation(annotation) }
        hasUnsavedChanges = true
        return true
    }

    /// 把某个注释从「隐藏暂存」里抹掉。三条删除路径共用，避免再漏一条。
    /// - Returns: 是否真的在暂存里找到了它（只有隐藏态才可能为 true）。
    @discardableResult
    private func forget(_ annotation: PDFAnnotation) -> Bool {
        let id = ObjectIdentifier(annotation)
        var found = false
        for (index, list) in hiddenAnnotations where list.contains(where: { ObjectIdentifier($0) == id }) {
            found = true
            hiddenAnnotations[index] = list.filter { ObjectIdentifier($0) != id }
        }
        return found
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
        // 隐藏态下整组都在暂存里，页面上一处都摘不到 —— 不按暂存计数就会漏标「有改动」
        var stagedRemoved = 0
        hiddenAnnotations = hiddenAnnotations.mapValues { list in
            let kept = list.filter { $0.userName != key }
            stagedRemoved += list.count - kept.count
            return kept
        }
        if removed > 0 || stagedRemoved > 0 { hasUnsavedChanges = true }
        return removed + stagedRemoved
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
        var stagedRemoved = 0
        hiddenAnnotations = hiddenAnnotations.mapValues { list in
            let kept = list.filter { !targets.contains(ObjectIdentifier($0)) }
            stagedRemoved += list.count - kept.count
            return kept
        }
        if removed > 0 || stagedRemoved > 0 { hasUnsavedChanges = true }
        return removed + stagedRemoved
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

    /// 写回流程：强制恢复显隐 → 自绘注释转外观流 → 导出 → 重新加载校验 → 同目录副本 → 原子替换。
    /// 校验不一致时抛错且**不覆盖原文件**。
    ///
    /// 两条硬约束：
    /// - 加密文档不写回（B25）：`dataRepresentation()` 输出已解密内容，写回等于把打开密码去掉；
    /// - 手绘 / 签名必须先转成带外观流的图片注释（B24）：PDFKit 只序列化注释字典，不写自定义 `draw`，
    ///   不转的话文件里留下两个空注释，重开就是「保存成功但笔迹全没了」。
    @discardableResult
    public func save(to url: URL) throws -> SaveReceipt {
        // 先拦加密文档再动任何状态：这一步注定失败，不该留下「显隐被强制打开」的副作用
        guard !document.isEncrypted else {
            throw PDFAnnotationError.writeBackUnsupportedEncrypted
        }

        restoreHiddenAnnotations()
        isAnnotationDisplayEnabled = true

        // 自绘注释换了身份再序列化，写完必须换回来：屏幕上的绘制仍靠子类的 `draw`，
        // 文件里留下的才是带外观流的图片注释。
        let flattened = try flattenSelfDrawnAnnotations()
        defer { revertFlatten(flattened) }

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
        // 数量对不代表画得出来：逐个确认转出来的图片注释带上了外观流
        try Self.verifyAppearances(flattened.map(\.expectation), in: reloaded)

        try Self.atomicWrite(data, to: url)
        hasUnsavedChanges = false
        return SaveReceipt(annotationCount: actual, byteCount: data.count)
    }

    // MARK: - 自绘注释 → 外观流（B24）

    /// 一条自绘注释的转换记录，失败时用它把内存文档换回去。
    private struct FlattenRecord {
        let page: PDFPage
        let source: PDFAnnotation
        let stamp: PDFAnnotation
        /// 校验用：写回后应能在这一页、这个矩形上找到带外观流的图片注释
        let expectation: AppearanceExpectation
    }

    struct AppearanceExpectation: Equatable {
        let pageIndex: Int
        let bounds: CGRect
    }

    /// 手绘 / 签名是自绘子类（`InkPDFAnnotation` / `SignaturePDFAnnotation`），
    /// 画面来自 `draw(with:in:)`，PDFKit 序列化时不写这部分 —— 写回前必须换成图片注释。
    ///
    /// - Note: 渲染走纯 CoreGraphics，两个平台同一份代码。**不要**在这里加 `#if canImport(UIKit)`：
    ///   加了以后 macOS 上整段被编译掉，`swift test` 会「通过」一个根本没压平的写回（B24 就是这样漏掉的）。
    /// - Throws: 渲染不出位图时直接失败（并把已换掉的部分还原）。跳过等于让那条笔迹在文件里蒸发。
    private func flattenSelfDrawnAnnotations() throws -> [FlattenRecord] {
        var records: [FlattenRecord] = []
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            let candidates = page.annotations.filter { $0 is InkPDFAnnotation || $0 is SignaturePDFAnnotation }
            for source in candidates {
                guard let bitmap = Self.renderBitmap(for: source),
                      let image = Self.platformImage(from: bitmap) else {
                    revertFlatten(records)
                    throw PDFAnnotationError.writeBackLostSelfDrawnContent(pageIndex: pageIndex)
                }
                let stamp = PDFAnnotation(bounds: source.bounds, forType: .stamp, withProperties: nil)
                stamp.userName = source.userName
                if let contents = source.contents { stamp.contents = contents }
                // 外观流是 PDF 里真正被渲染的东西；`setValue` 的返回值在部分系统上不可靠，
                // 是否真的写进去了由 `verifyAppearances` 从导出的字节里回读判定。
                _ = stamp.setValue(image, forAnnotationKey: Self.appearanceKey)

                page.removeAnnotation(source)
                page.addAnnotation(stamp)
                records.append(
                    FlattenRecord(
                        page: page,
                        source: source,
                        stamp: stamp,
                        expectation: AppearanceExpectation(pageIndex: pageIndex, bounds: source.bounds)
                    )
                )
            }
        }
        return records
    }

    private func revertFlatten(_ records: [FlattenRecord]) {
        for record in records.reversed() {
            record.page.removeAnnotation(record.stamp)
            record.page.addAnnotation(record.source)
        }
    }

    /// 外观流键名。用计算属性而不是静态常量：Swift 6 语言模式下静态存储属性要求 Sendable。
    static var appearanceKey: PDFAnnotationKey { PDFAnnotationKey(rawValue: "AP") }

    /// 逐条核对：导出的文档里，该页该位置必须存在一个带外观流的 Stamp 注释。
    /// 找不到就说明外观流没被写进去 —— 宁可报错留原文件，也不能让用户以为存上了。
    static func verifyAppearances(_ expectations: [AppearanceExpectation], in document: PDFDocument) throws {
        guard !expectations.isEmpty else { return }
        for expectation in expectations {
            guard let page = document.page(at: expectation.pageIndex) else {
                throw PDFAnnotationError.writeBackLostSelfDrawnContent(pageIndex: expectation.pageIndex)
            }
            let found = page.annotations.contains { annotation in
                guard annotation.type?.lowercased() == "stamp" else { return false }
                guard Self.covers(annotation.bounds, expectation.bounds) else { return false }
                return annotation.value(forAnnotationKey: Self.appearanceKey) != nil
            }
            guard found else {
                throw PDFAnnotationError.writeBackLostSelfDrawnContent(pageIndex: expectation.pageIndex)
            }
        }
    }

    /// PDF 往返会带 float32 误差，部分系统还会按图片比例微调注释矩形：
    /// 不要求逐边相等，只要交叠面积盖住预期区域的 50% 就算同一处。
    static func covers(_ actual: CGRect, _ expected: CGRect) -> Bool {
        let expectedArea = expected.width * expected.height
        guard expectedArea > 0 else { return actual.width >= 0 && actual.height >= 0 }
        let overlap = actual.intersection(expected)
        guard !overlap.isNull, !overlap.isEmpty else { return false }
        return overlap.width * overlap.height >= expectedArea * 0.5
    }

    // MARK: - 位图渲染（纯 CoreGraphics，跨平台同一份）

    /// 自绘注释 → 位图。手绘按 4 倍采样渲染（矢量已经保不住，至少别糊）。
    ///
    /// 故意不用 `UIGraphicsImageRenderer`：只有纯 CoreGraphics 才能让 macOS 跑同一条渲染链路，
    /// 而 macOS 是唯一能在 CI 里把「保存 → 重开 → 外观流还在」真跑一遍的地方。
    static func renderBitmap(for annotation: PDFAnnotation) -> CGImage? {
        if let ink = annotation as? InkPDFAnnotation {
            return renderInkBitmap(ink)
        }
        if let signature = annotation as? SignaturePDFAnnotation {
            return signature.cgImage
        }
        return nil
    }

    private static func renderInkBitmap(_ annotation: InkPDFAnnotation) -> CGImage? {
        let bounds = annotation.bounds
        guard bounds.width >= 1, bounds.height >= 1 else { return nil }

        let scale: CGFloat = 4
        let width = Int((bounds.width * scale).rounded(.up))
        let height = Int((bounds.height * scale).rounded(.up))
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
        else { return nil }

        // 位图上下文默认 y 轴向上；先翻成「左上角原点、y 轴向下」，再做缩放与页坐标映射。
        // 笔迹点位是 PDF 页坐标（y 轴向上）：(x, y) → ((x - minX) * s, (maxY - y) * s)。
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.minX, y: bounds.maxY)
        context.scaleBy(x: 1, y: -1)

        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(annotation.strokeColor.cgColor)
        for stroke in annotation.strokes where stroke.points.count > 1 {
            context.setLineWidth(stroke.lineWidth)
            context.beginPath()
            context.move(to: stroke.points[0])
            for point in stroke.points.dropFirst() {
                context.addLine(to: point)
            }
            context.strokePath()
        }
        return context.makeImage()
    }

    /// CGImage → 平台图片，供 PDFKit 的外观流使用。
    static func platformImage(from cgImage: CGImage) -> PlatformImage? {
        #if canImport(UIKit)
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
        #elseif canImport(AppKit)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #else
        return nil
        #endif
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
    /// B24：手绘 / 签名的外观流没写进文件
    case writeBackLostSelfDrawnContent(pageIndex: Int)
    /// B25：加密文档写回会丢掉打开密码
    case writeBackUnsupportedEncrypted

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
        case .writeBackLostSelfDrawnContent(let pageIndex):
            return "保存失败：第 \(pageIndex + 1) 页的手绘 / 签名无法写入文件，已保留原文件。请先把这一页的手绘删掉再保存"
        case .writeBackUnsupportedEncrypted:
            return "保存失败：这份 PDF 有打开密码，写回会去掉密码保护，所以暂不支持保存批注。已保留原文件"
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
///
/// 坐标约定：`InkStroke.points` 存的是**PDF 页坐标**（`PDFView.convert(_:to:)` 的结果），
/// `bounds` 也由这些点算出。`draw` 的图形上下文原点同样在页坐标原点，
/// 所以这里直接按页坐标描边，**不能再 translate 到 `bounds` 原点**（B29：平移一次就整体偏移）。
public final class InkPDFAnnotation: PDFAnnotation {

    public let strokes: [InkStroke]
    let strokeColor: PlatformColor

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
///
/// 同样是自绘子类：屏幕上靠这个 `draw` 显示，写回前由 `flattenSelfDrawnAnnotations` 换成图片注释。
public final class SignaturePDFAnnotation: PDFAnnotation {

    let image: PlatformImage

    public init(bounds: CGRect, image: PlatformImage) {
        self.image = image
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
    }

    required public init?(coder: NSCoder) {
        self.image = PlatformImage()
        super.init(coder: coder)
    }

    /// 供写回生成外观流用；与 `draw` 共用同一份取图逻辑，避免两处各写一遍。
    var cgImage: CGImage? { Self.cgImage(from: image) }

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

    private static func cgImage(from image: PlatformImage) -> CGImage? {        #if canImport(UIKit)
        return image.cgImage
        #elseif canImport(AppKit)
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        return nil
        #endif
    }
}

#endif