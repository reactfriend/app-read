#if !os(macOS)
import SwiftUI

/// 列表行基元。
///
/// 文件库、最近阅读、回收站、移动目标原本各写一遍
/// 「图标列 + 标题 + 副标题 + 尾部 + 44pt 命中区」的 HStack，图标列宽、字号、
/// 副标题灰度也都是复制出来的。这里收成一个形状，改版式只改这一处。
///
/// 颜色全部走 `Tokens.UI`：系统切深浅色时不需要调用方做任何判断。
struct FRListRow: View {

    let icon: String
    let title: String
    /// 副标题，通常是「日期 · 大小」这类次要信息
    var subtitle: String? = nil
    /// 尾部一段次要文字（「当前位置」「3 天前」），没有就不占位
    var trailingText: String? = nil
    var iconTint: Color = Tokens.UI.tint
    var titleLineLimit: Int = 1
    var subtitleLineLimit: Int = 1
    /// 0…1 的细进度条，画在副标题下面（最近阅读用）
    var progress: Double? = nil
    /// 前置缩进，移动目标选择器按文件夹层级递进
    var leadingInset: CGFloat = 0
    /// 不传时用「标题，副标题」兜底，保证 VoiceOver 不会把整行读成空
    var accessibilityLabel: String? = nil

    var body: some View {
        HStack(spacing: Tokens.Spacing.m) {
            Image(systemName: icon)
                .font(Tokens.textStyle(.body))
                .foregroundStyle(iconTint)
                .frame(width: Tokens.iconColumn, alignment: .center)

            VStack(alignment: .leading, spacing: Tokens.Spacing.xxs) {
                Text(title)
                    .font(Tokens.textStyle(.body))
                    .lineLimit(titleLineLimit)

                if let subtitle {
                    Text(subtitle)
                        .font(Tokens.textStyle(.footnote))
                        .foregroundStyle(Tokens.UI.secondaryLabel)
                        .lineLimit(subtitleLineLimit)
                }

                if let progress {
                    ProgressView(value: min(max(progress, 0), 1))
                        .tint(Tokens.UI.tint)
                        .frame(height: 2)
                        .padding(.top, Tokens.Spacing.xxs)
                }
            }

            Spacer(minLength: 0)

            if let trailingText {
                Text(trailingText)
                    .font(Tokens.textStyle(.caption))
                    .foregroundStyle(Tokens.UI.tertiaryLabel)
                    .lineLimit(1)
            }
        }
        .padding(.leading, leadingInset)
        .frame(minHeight: Tokens.minHitTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(spokenLabel))
    }

    private var spokenLabel: String {
        if let accessibilityLabel { return accessibilityLabel }
        return [title, subtitle].compactMap { $0 }.joined(separator: "，")
    }
}
#endif
