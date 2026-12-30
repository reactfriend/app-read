#if !os(macOS)
import SwiftUI
import FileReaderCore

/// 阅读页顶部**固定**栏（2026-12-30 布局调整）。
///
/// 布局与用户点名的一致，从左到右：
/// 左「返回 + 目录」、正中「文件名」、右「搜索 + 书签」。
/// 它不再跟着底部工具条一起收起——返回、目录、搜索、书签是阅读里随时要用的定位动作，
/// 藏起来就得先点一下页面才找得到（以前就是这样）。
///
/// 文件名放在正中而不是靠右：靠右会被右侧两个 44pt 按钮挤成省略号尾巴，
/// 而且和「书签」图标视觉上挤在一起。写法上用 ZStack 让标题真正居中，
/// 左右两簇各自贴边，标题只吃中间剩下的宽度。
public struct FRReaderTopBar<Extra: View>: View {

    public let title: String
    /// 顶部区（`ReaderToolbar.topItems`）。约定 `outline` 落在左簇，其余落在右簇。
    public let items: [ReaderToolbarItem]
    public let labelColor: Color
    /// 强调态（书签已加 / 朗读中）的胶囊底色，同时用作图标反色。
    public let surfaceColor: Color
    public let onBack: () -> Void
    public let onTap: (ReaderToolbarItem.Kind) -> Void

    private let extra: Extra

    public init(
        title: String,
        items: [ReaderToolbarItem],
        labelColor: Color,
        surfaceColor: Color,
        onBack: @escaping () -> Void,
        onTap: @escaping (ReaderToolbarItem.Kind) -> Void,
        @ViewBuilder extra: () -> Extra
    ) {
        self.title = title
        self.items = items
        self.labelColor = labelColor
        self.surfaceColor = surfaceColor
        self.onBack = onBack
        self.onTap = onTap
        self.extra = extra()
    }

    /// 右侧没有额外按钮（TXT / EPUB）时用它。
    public init(
        title: String,
        items: [ReaderToolbarItem],
        labelColor: Color,
        surfaceColor: Color,
        onBack: @escaping () -> Void,
        onTap: @escaping (ReaderToolbarItem.Kind) -> Void
    ) where Extra == EmptyView {
        self.init(
            title: title,
            items: items,
            labelColor: labelColor,
            surfaceColor: surfaceColor,
            onBack: onBack,
            onTap: onTap,
            extra: { EmptyView() }
        )
    }

    public var body: some View {
        ZStack {
            Text(title)
                .font(Tokens.textStyle(.footnote))
                .foregroundStyle(labelColor.opacity(0.75))
                .lineLimit(1)
                .truncationMode(.middle)
                // 左右各留两格按钮的宽度，标题只吃中间的余量，不压按钮也不被按钮压
                .padding(.horizontal, Tokens.minHitTarget * 2 + Tokens.Spacing.s)
                .accessibilityIdentifier("reader.fileName")

            HStack(spacing: Tokens.Spacing.xxs) {
                button(title: "返回", systemImage: "chevron.left", action: onBack)
                ForEach(leftItems) { item in
                    button(for: item)
                }
                Spacer(minLength: 0)
                ForEach(rightItems) { item in
                    button(for: item)
                }
                extra
            }
        }
        .padding(.horizontal, Tokens.Spacing.s)
        .frame(height: Tokens.toolbarHeight)
        .frame(maxWidth: .infinity)
        .foregroundStyle(labelColor)
        .background { Rectangle().fill(.regularMaterial) }
        .overlay(alignment: .bottom) { Divider() }
    }

    private var leftItems: [ReaderToolbarItem] {
        items.filter { $0.kind == .outline }
    }

    private var rightItems: [ReaderToolbarItem] {
        items.filter { $0.kind != .outline }
    }

    private func button(for item: ReaderToolbarItem) -> some View {
        Button {
            onTap(item.kind)
        } label: {
            icon(
                systemImage: item.systemImage,
                emphasized: item.isEmphasized,
                enabled: item.isEnabled
            )
        }
        .buttonStyle(.plain)
        .disabled(!item.isEnabled)
        .accessibilityLabel(item.title)
    }

    private func button(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon(systemImage: systemImage, emphasized: false, enabled: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// 命中区固定 44pt：图标本身可以细，可点区域不能小。
    private func icon(systemImage: String, emphasized: Bool, enabled: Bool) -> some View {
        Image(systemName: systemImage)
            .font(Tokens.textStyle(.body))
            .foregroundStyle(emphasized ? surfaceColor : labelColor.opacity(enabled ? 1 : 0.35))
            .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
            .background {
                if emphasized {
                    Capsule().fill(labelColor)
                }
            }
            .contentShape(Rectangle())
    }
}
#endif
