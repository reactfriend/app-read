#if !os(macOS)
import SwiftUI

/// 页面居中的操作弹窗（需求：文件库「＋」要居中显示「新增文件夹 / 新增文件 / 导入」）。
///
/// 为什么不用 `.confirmationDialog`：它是系统底部动作表，回来的是从下往上的一排按钮，
/// 和「居中弹窗」的形态不是一回事；`.alert` 又不支持图标 + 说明的两行结构。
/// 这里自己画一层：半透明遮罩 + 居中卡片，点遮罩或「取消」关闭。
///
/// 尺寸与配色全部走 `Tokens`，深浅色跟随系统，不写裸 RGB。
struct FRCenterDialog<Content: View>: View {

    let title: String
    let onDismiss: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            // 遮罩：点空白处等于取消。颜色带一点透明度即可，不做模糊，避免和卡片材质叠成灰雾
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onDismiss() }
                .accessibilityLabel("关闭弹窗")
                .accessibilityAddTraits(.isButton)

            VStack(spacing: 0) {
                Text(title)
                    .font(Tokens.textStyle(.headline))
                    .foregroundStyle(Tokens.UI.label)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Tokens.Spacing.l)
                    .padding(.top, Tokens.Spacing.l)
                    .padding(.bottom, Tokens.Spacing.s)

                VStack(spacing: 0) {
                    content
                }
                .padding(.vertical, Tokens.Spacing.s)

                Divider()

                Button {
                    onDismiss()
                } label: {
                    Text("取消")
                        .font(Tokens.textStyle(.body))
                        .foregroundStyle(Tokens.UI.tint)
                        .frame(maxWidth: .infinity)
                        .frame(height: Tokens.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 300)
            .background(
                .regularMaterial,
                in: RoundedRectangle(cornerRadius: Tokens.cornerRadius + 4, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.cornerRadius + 4, style: .continuous)
                    .strokeBorder(Tokens.UI.separator.opacity(0.6), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
            .padding(.horizontal, Tokens.Spacing.xl)
        }
    }
}

/// 居中弹窗里的一行动作（图标 + 标题 + 可选说明）。
struct FRCenterDialogRow: View {

    let icon: String
    let title: String
    var subtitle: String? = nil
    var tint: Color = Tokens.UI.tint
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.Spacing.m) {
                Image(systemName: icon)
                    .font(Tokens.textStyle(.body))
                    .foregroundStyle(tint)
                    .frame(width: Tokens.iconColumn, alignment: .center)

                VStack(alignment: .leading, spacing: Tokens.Spacing.xxs) {
                    Text(title)
                        .font(Tokens.textStyle(.body))
                        .foregroundStyle(Tokens.UI.label)
                    if let subtitle {
                        Text(subtitle)
                            .font(Tokens.textStyle(.caption))
                            .foregroundStyle(Tokens.UI.secondaryLabel)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Tokens.Spacing.l)
            .frame(minHeight: Tokens.minHitTarget + 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(subtitle.map { "\(title)，\($0)" } ?? title))
    }
}
#endif
