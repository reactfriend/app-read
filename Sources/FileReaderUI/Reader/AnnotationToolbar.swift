#if !os(macOS)
import SwiftUI
import UIKit

/// 划选后浮在选区上方的批注工具条（文档 §6.2）。
///
/// 固定尺寸（`width` / `height`）是为了让父视图能用 `.position` 精确落位并做边界钳制；
/// 每个按钮 44pt 命中区，颜色走系统语义色，不写裸 RGB。
struct AnnotationToolbar: View {

    static let width: CGFloat = 244
    static let height: CGFloat = 48

    let onHighlight: (UIColor) -> Void
    let onUnderline: () -> Void
    let onStrikeOut: () -> Void
    let onComment: () -> Void
    let onDismiss: () -> Void

    private static let highlightColors: [(title: String, color: UIColor)] = [
        ("黄色", UIColor.systemYellow.withAlphaComponent(0.45)),
        ("绿色", UIColor.systemGreen.withAlphaComponent(0.45)),
        ("蓝色", UIColor.systemBlue.withAlphaComponent(0.40)),
        ("粉色", UIColor.systemPink.withAlphaComponent(0.40))
    ]

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(Self.highlightColors.indices, id: \.self) { index in
                    let item = Self.highlightColors[index]
                    Button(item.title) { onHighlight(item.color) }
                }
            } label: {
                icon("highlighter")
            }
            .accessibilityLabel("高亮")

            button("下划线", systemImage: "underline", action: onUnderline)
            button("删除线", systemImage: "strikethrough", action: onStrikeOut)
            button("评论", systemImage: "text.bubble", action: onComment)
            button("取消", systemImage: "xmark", action: onDismiss)
        }
        .padding(.horizontal, 6)
        .frame(width: Self.width, height: Self.height)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .shadow(radius: 8, y: 2)
    }

    private func button(_ label: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon(systemImage)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func icon(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            .font(Tokens.textStyle(.body))
            .foregroundStyle(Color.primary)
            .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
            .contentShape(Rectangle())
    }
}

#endif