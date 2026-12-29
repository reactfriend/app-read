import Foundation
import CoreGraphics
import CoreText
import FileReaderPure

/// 段落热区：某一段落在这一页上的矩形（UIKit 坐标，原点左上）。
///
/// 「画线」是按段落点的，所以要先知道每段在页面上占哪一块。
/// 这里用和绘制完全相同的建 frame 方式（整篇富文本 + 页首位置）量行，
/// 再按字符范围把行归到段——量出来的位置就是画出来的位置。
public struct ParagraphBox: Equatable {
    public let range: NSRange
    public let rect: CGRect
    /// 段落在整篇里的序号（0 起），提示文案用「第 N 段」
    public let index: Int

    public init(range: NSRange, rect: CGRect, index: Int) {
        self.range = range
        self.rect = rect
        self.index = index
    }
}

/// TXT 分页的真实测量（Apple 平台，靠 CoreText）。
///
/// 关键约定：**分页与绘制都用「同一份整篇富文本 + 起始位置」创建 frame**。
/// CoreText 支持从任意字符开始排一页（`CFRange(location:length:)` 里 location 非 0），
/// 所以两侧调用完全一致：
/// - 这里量出每页装了多少字符；
/// - `TXTPageView` 用同样的 location 从页首开始画。
///
/// 为什么不用「切出剩余子串再量」：那会在页边界把一行劈开，
/// 而渲染侧又是从页首独立排版，两边断行不同就会跳字或重字。
/// 一次建 framesetter 连续翻页也把复杂度压到线性，几 MB 的 TXT 不会把主线程拖住。
public enum TextPaginator {

    /// 把整篇文本切成每页的字符范围。
    ///
    /// - Parameters:
    ///   - attributed: 已带字体、字号、行距、段距的正文（颜色不影响排版）。
    ///   - pageSize: 单页可用区域（已扣掉页边距）。
    public static func pageRanges(attributed: NSAttributedString, pageSize: CGSize) -> [NSRange] {
        let length = attributed.length
        guard length > 0 else { return [NSRange(location: 0, length: 0)] }
        guard pageSize.width > 1, pageSize.height > 1 else {
            // 画布还没量出来：先当成一页，等 `onChange` 拿到真实尺寸再分
            return [NSRange(location: 0, length: length)]
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(origin: .zero, size: pageSize), transform: nil)

        var lengths: [Int] = []
        var location = 0
        while location < length {
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: location, length: 0),
                path,
                nil
            )
            let visible = CTFrameGetVisibleStringRange(frame)
            let fitted = visible.location + visible.length - location
            guard fitted > 0 else {
                // 页高连一行都放不下：剩下的全塞进这一页交给视图裁切，
                // 也好过在 while 里原地打转把主线程锁死
                lengths.append(length - location)
                break
            }
            lengths.append(fitted)
            location += fitted
        }

        return TXTPageMath.ranges(pageLengths: lengths)
    }

    /// 本页每一段的热区（按从上到下排序）。
    ///
    /// - Parameters:
    ///   - paragraphs: 整篇的段落范围（`TextParagraphs.ranges(in:)`），序号即数组下标。
    ///   - pageRange: 本页字符范围。
    ///   - pageSize: 与分页时同一个单页尺寸。
    public static func paragraphBoxes(
        attributed: NSAttributedString,
        paragraphs: [NSRange],
        pageRange: NSRange,
        pageSize: CGSize
    ) -> [ParagraphBox] {
        boxes(for: paragraphs, attributed: attributed, pageRange: pageRange, pageSize: pageSize)
    }

    /// 任意字符范围 → 本页矩形（朗读高亮 T8 用它圈「正在读的那一句」）。
    ///
    /// 与 `paragraphBoxes` 完全同一条测量路径，只是范围不再是整段：
    /// 一句可能跨两三行，取行的并集就是一个能罩住整句的矩形。
    public static func boxes(
        for ranges: [NSRange],
        attributed: NSAttributedString,
        pageRange: NSRange,
        pageSize: CGSize
    ) -> [ParagraphBox] {
        guard attributed.length > 0, pageRange.length > 0,
              pageSize.width > 1, pageSize.height > 1,
              ranges.isEmpty == false else {
            return []
        }

        let start = min(max(pageRange.location, 0), attributed.length)
        guard start < attributed.length else { return [] }

        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(origin: .zero, size: pageSize), transform: nil)
        let frame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: start, length: 0),
            path,
            nil
        )

        let lines = CTFrameGetLines(frame) as! [CTLine]
        guard lines.isEmpty == false else { return [] }

        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        var boxes: [ParagraphBox] = []
        for (offset, range) in ranges.enumerated() {
            let visible = NSIntersectionRange(range, pageRange)
            guard visible.length > 0 else { continue }

            var union: CGRect?
            for (index, line) in lines.enumerated() {
                let lineRange = CTLineGetStringRange(line)
                guard lineRange.location >= 0, lineRange.length > 0 else { continue }
                let absolute = NSRange(location: lineRange.location, length: lineRange.length)
                guard NSIntersectionRange(absolute, visible).length > 0 else { continue }

                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
                let origin = origins[index]
                // CoreText 原点在左下：换成 UIKit 的左上坐标
                let top = pageSize.height - origin.y - ascent
                let rect = CGRect(
                    x: origin.x,
                    y: top,
                    width: max(width, 1),
                    height: max(ascent + descent + leading, 1)
                )
                union = union.map { $0.union(rect) } ?? rect
            }

            if let rect = union {
                boxes.append(ParagraphBox(range: range, rect: rect, index: offset))
            }
        }

        return boxes.sorted { $0.rect.minY < $1.rect.minY }
    }
}
