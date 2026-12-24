import Foundation
import CoreGraphics
import CoreText
import FileReaderPure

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
}
