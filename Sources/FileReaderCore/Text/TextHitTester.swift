import Foundation
import CoreGraphics
import CoreText

/// 把页面上的一个点换成「整篇富文本里的字符位置」。
///
/// 为什么要和 `TXTPageUIView.draw` 用同一条建 frame 的调用：
/// 点按命中必须落在画出来的那一行上。绘制侧是「整篇富文本 + `CFRange(location: pageStart)`」
/// 建 frame 后 `CTFrameDraw`，这里用完全相同的 framesetter / path / CFRange，
/// 行高与行起点才和屏幕上一致；另起一套（例如只拿本页子串）会和绘制差出行首缩进与行距。
public enum TextHitTester {

    /// - Parameters:
    ///   - point: 以页面积左上角为原点的 UIKit 坐标（y 向下）。
    ///   - attributed: 整篇正文，与传给 `TXTPageUIView` 的必须是同一个富文本。
    ///   - pageStart: 本页起始字符（`pageRange.location`）。
    ///   - pageSize: 页面积尺寸，与分页 / 绘制时一致。
    /// - Returns: 命中字符的 UTF-16 位置；页面为空或拿不到行时返回 nil。
    public static func charIndex(
        at point: CGPoint,
        in attributed: NSAttributedString,
        pageStart: Int,
        pageSize: CGSize
    ) -> Int? {
        let length = attributed.length
        guard length > 0, pageSize.width > 1, pageSize.height > 1 else { return nil }

        let start = min(max(pageStart, 0), length - 1)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(origin: .zero, size: pageSize), transform: nil)
        let frame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: start, length: 0),
            path,
            nil
        )

        guard let rawLines = CTFrameGetLines(frame) as? [CTLine], rawLines.isEmpty == false else {
            return nil
        }
        var origins = [CGPoint](repeating: .zero, count: rawLines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        // 找最贴近的那一行：行与行之间有空隙，指尖落在缝隙上也要命中最近的一行；
        // 点在右侧留白时横向会超出该行宽度，此时按「行尾」处理，仍归这一行。
        var bestLine: CTLine?
        var bestOrigin: CGPoint = .zero
        var bestCost = CGFloat.greatestFiniteMagnitude

        for (offset, line) in rawLines.enumerated() {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            let origin = origins[offset]

            // CoreText 原点在左下，UIKit 在左上：换回屏幕坐标再比
            let top = pageSize.height - origin.y - ascent
            let bottom = pageSize.height - origin.y + descent

            var vertical: CGFloat = 0
            if point.y < top {
                vertical = top - point.y
            } else if point.y > bottom {
                vertical = point.y - bottom
            }

            var horizontal: CGFloat = 0
            let left = origin.x
            let right = origin.x + max(width, 1)
            if point.x < left {
                horizontal = left - point.x
            } else if point.x > right {
                horizontal = point.x - right
            }

            // 竖向偏差优先（权重更大）：宁可归到上下最近的一行，也不因横向差一点跳到别的行
            let cost = vertical * 1000 + horizontal
            if cost < bestCost {
                bestCost = cost
                bestLine = line
                bestOrigin = origin
            }
        }

        guard let line = bestLine else { return nil }
        let local = CGPoint(x: point.x - bestOrigin.x, y: 0)
        let index = CTLineGetStringIndexForPosition(line, local)
        guard index != kCFNotFound else { return nil }
        return min(max(index, 0), length - 1)
    }
}
