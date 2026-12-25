#if !os(macOS)
import SwiftUI
import UIKit
import CoreText
import FileReaderCore

/// 纯文本正文的排版口径（文档 §10）：字号 12–32、字体三选、行距与段距来自设置。
///
/// 只在这里生成 `NSAttributedString`，分页（`TextPaginator`）与绘制（`TXTPageView`）
/// 用的是同一份，避免「量的时候一套字体、画的时候另一套」导致跳字。
enum TXTTextStyle {

    /// 正文字体。衬线 / 圆体走 `UIFontDescriptor` 的设计族，取不到就退回系统字，
    /// 不让字体缺失把正文变成空白。
    static func font(for settings: ReaderSettings) -> UIFont {
        let size = CGFloat(settings.fontSize)
        let base = UIFont.systemFont(ofSize: size)
        let design: UIFontDescriptor.SystemDesign
        switch settings.fontFamily {
        case .system:
            return base
        case .serif:
            design = .serif
        case .rounded:
            design = .rounded
        }
        guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }

    /// 段距：设置里是「一行字高的倍数」，换回 pt 交给 CoreText。
    static func paragraphStyle(for settings: ReaderSettings) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        let fontSize = CGFloat(settings.fontSize)
        // 行距是行高倍数的「额外部分」：1.6 倍行高 ≈ 额外 0.6 行
        style.lineSpacing = max(fontSize * (settings.lineHeight - 1), 0)
        style.paragraphSpacing = max(fontSize * settings.paragraphSpacing, 0)
        // 段落不首行缩进：TXT 原文的空格/制表符保留，界面不额外造缩进
        style.alignment = .natural
        style.lineBreakMode = .byWordWrapping
        return style
    }

    /// 正文富文本。`color` 由阅读主题给（浅色黑字 / 深色浅字 / 羊皮纸棕字）。
    ///
    /// `highlights` 是已存画线的字符区间：直接写成 `.backgroundColor`，
    /// 让 CoreText 在绘制时把底色铺在行高范围内——不需要另画一层矩形，
    /// 也就不存在「底色和文字错位」的问题。
    static func attributed(
        text: String,
        settings: ReaderSettings,
        color: UIColor,
        highlights: [NSRange] = [],
        highlightColor: UIColor? = nil
    ) -> NSAttributedString {
        let result = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: font(for: settings),
                .foregroundColor: color,
                .paragraphStyle: paragraphStyle(for: settings),
                // CoreText 直接读 kCTKern；不设就是 0，写出来是为了让默认行为显式
                .kern: 0
            ]
        )
        if let highlightColor {
            let limit = result.length
            for range in highlights where range.length > 0 && range.location >= 0 {
                let safe = NSIntersectionRange(range, NSRange(location: 0, length: limit))
                guard safe.length > 0 else { continue }
                result.addAttribute(.backgroundColor, value: highlightColor, range: safe)
            }
        }
        return result
    }

    /// 顶部留给「返回 + 文件名」这条浮层的空间。
    ///
    /// 浮层是盖在正文上的：不预留的话第一行会钻到返回按钮和文件名底下（CI 截图里
    /// 就出现过首行被裁掉一半）。预留量固定，工具条显隐时正文不跳。
    static let topChromeInset: CGFloat = 52

    /// 底部留给工具条的固定空间：工具条同样盖在正文上，不预留时每页最后一行
    /// 的下半截会被压住（截图 `03b` 里「第 7 段」就被切了）。工具条收起时
    /// 这块就是正常的页脚留白，不随显隐跳动。
    static let bottomChromeInset: CGFloat = Tokens.toolbarHeight

    /// 单页可用区域：整块画布扣掉左右页边距、上下留白与顶 / 底浮层。
    static func pageSize(canvas: CGSize, settings: ReaderSettings) -> CGSize {
        let horizontal = CGFloat(settings.margin.horizontalInset) * 2
        let vertical = Tokens.Spacing.xl * 2 + topChromeInset + bottomChromeInset
        return CGSize(
            width: max(canvas.width - horizontal, 1),
            height: max(canvas.height - vertical, 1)
        )
    }
}
#endif
