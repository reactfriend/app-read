#if !os(macOS)
import SwiftUI
import UIKit
import CoreText

/// 画一页正文的 UIView：CoreText 从本页起始字符开始排版。
///
/// 与 `TextPaginator` 用同一条调用（整篇富文本 + `CFRange(location:length: 0)`），
/// 所以「量出来放得下」和「画出来」是同一套断行，不会在页边界跳字。
///
/// 为什么不用 `UITextView`：它自己会滚动、自己决定排版起点，与测量层是两套排版。
final class TXTPageUIView: UIView {

    /// 整篇正文（带字体、颜色、段落样式）
    var attributed: NSAttributedString = NSAttributedString(string: "") {
        didSet { setNeedsDisplay() }
    }

    /// 本页对应的字符范围
    var pageRange: NSRange = NSRange(location: 0, length: 0) {
        didSet { setNeedsDisplay() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        // 正文只读展示，不参与点击：点击手势由外层 SwiftUI 画布接管（翻页 / 唤工具条）
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let total = attributed.length
        guard total > 0 else { return }

        let start = min(max(pageRange.location, 0), total)
        guard start < total else { return }

        // CoreText 的原点在左下，UIKit 在左上：翻转坐标系后再画
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)

        // 用整篇富文本 + 起始位置建 frame：与测量侧同一条路径
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(origin: .zero, size: bounds.size), transform: nil)
        let frame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: start, length: 0),
            path,
            nil
        )
        CTFrameDraw(frame, context)
    }
}

/// SwiftUI 包装：范围变化就重画，不做别的。
struct TXTPageView: UIViewRepresentable {

    let attributed: NSAttributedString
    let pageRange: NSRange

    func makeUIView(context: Context) -> TXTPageUIView {
        let view = TXTPageUIView()
        view.attributed = attributed
        view.pageRange = pageRange
        return view
    }

    func updateUIView(_ view: TXTPageUIView, context: Context) {
        if view.attributed !== attributed { view.attributed = attributed }
        if view.pageRange != pageRange { view.pageRange = pageRange }
    }
}
#endif
