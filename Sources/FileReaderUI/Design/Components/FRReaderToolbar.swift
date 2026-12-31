#if !os(macOS)
import SwiftUI
import FileReaderCore

/// 三个阅读器共用的底部工具条（`docs/技术选型与竞品对照.md` T5）。
///
/// 外壳（高度 / 材质 / 分隔线 / 位移转场）与按钮命中区只写一遍；
/// 显示哪些项由 `ReaderToolbar.items(能力表, 引擎, 状态)` 决定，
/// 视图不再自己判断「PDF 才有注释」这类格式差异。
///
/// 命中区固定 `Tokens.minHitTarget`（≥44pt）：视觉可以小，可点区域不能小。
public struct FRReaderToolbar<Leading: View, Trailing: View>: View {

    public let items: [ReaderToolbarItem]
    /// 前景色（图标 / 文字）。TXT / PDF 传阅读主题色，EPUB 传外壳语义色。
    public let labelColor: Color
    /// 强调态（已开启）的胶囊底色，同时用作图标反色。
    public let surfaceColor: Color
    /// 是否自带上半透明底与顶部分隔线。外面已经包了同款外壳时传 false，
    /// 避免叠两层材质、多出一条夹在进度条与图标之间的分隔线。
    public let drawsChrome: Bool
    public let onTap: (ReaderToolbarItem.Kind) -> Void

    private let leading: Leading
    private let trailing: Trailing

    public init(
        items: [ReaderToolbarItem],
        labelColor: Color,
        surfaceColor: Color,
        drawsChrome: Bool = true,
        onTap: @escaping (ReaderToolbarItem.Kind) -> Void,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.items = items
        self.labelColor = labelColor
        self.surfaceColor = surfaceColor
        self.drawsChrome = drawsChrome
        self.onTap = onTap
        self.leading = leading()
        self.trailing = trailing()
    }

    /// 左边没有额外按钮时用它（TXT / PDF）。
    public init(
        items: [ReaderToolbarItem],
        labelColor: Color,
        surfaceColor: Color,
        drawsChrome: Bool = true,
        onTap: @escaping (ReaderToolbarItem.Kind) -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) where Leading == EmptyView {
        self.init(
            items: items,
            labelColor: labelColor,
            surfaceColor: surfaceColor,
            drawsChrome: drawsChrome,
            onTap: onTap,
            leading: { EmptyView() },
            trailing: trailing
        )
    }

    /// 左右都没有额外内容时用它（EPUB 底栏：只有能力项，进度条在上方自己一层）。
    public init(
        items: [ReaderToolbarItem],
        labelColor: Color,
        surfaceColor: Color,
        drawsChrome: Bool = true,
        onTap: @escaping (ReaderToolbarItem.Kind) -> Void
    ) where Leading == EmptyView, Trailing == EmptyView {
        self.init(
            items: items,
            labelColor: labelColor,
            surfaceColor: surfaceColor,
            drawsChrome: drawsChrome,
            onTap: onTap,
            leading: { EmptyView() },
            trailing: { EmptyView() }
        )
    }

    public var body: some View {
        HStack(spacing: Tokens.Spacing.xxs) {
            leading
            ForEach(items) { item in
                button(item)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, Tokens.Spacing.s)
        .frame(height: Tokens.toolbarHeight)
        .frame(maxWidth: .infinity)
        .foregroundStyle(labelColor)
        .background { if drawsChrome { Rectangle().fill(.regularMaterial) } }
        .overlay(alignment: .top) {
            if drawsChrome { Divider() }
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func button(_ item: ReaderToolbarItem) -> some View {
        Button {
            onTap(item.kind)
        } label: {
            Image(systemName: item.systemImage)
                .font(Tokens.textStyle(.body))
                .foregroundStyle(item.isEmphasized ? surfaceColor : labelColor.opacity(item.isEnabled ? 1 : 0.35))
                .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                .background {
                    if item.isEmphasized {
                        Capsule().fill(labelColor)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.isEnabled)
        .accessibilityLabel(item.title)
    }
}
#endif
