#if os(iOS)
import SwiftUI
import FileReaderCore

/// 阅读器内的文件级显示设置（文档 §10）。
///
/// PDF 只认主题、翻页、亮度；字号 / 字体 / 页边距是文本格式参数，接 TextKit 阅读器时复用本面板。
/// 按 v3.1.1：行距、段距不出现在界面上。
struct ReaderSettingsPanel: View {

    @Binding var settings: ReaderSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            row("字号") {
                Slider(
                    value: Binding(
                        get: { Double(settings.fontSize) },
                        set: { settings = settings.setting(fontSize: Int($0.rounded())) }
                    ),
                    in: Double(ReaderSettings.fontSizeRange.lowerBound)...Double(ReaderSettings.fontSizeRange.upperBound),
                    step: 1
                )
                .accessibilityLabel("正文字号")
                .accessibilityValue("\(settings.fontSize) 磅")

                Text("\(settings.fontSize)")
                    .font(Tokens.textStyle(.body))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 28, alignment: .trailing)
            }

            row("主题") {
                HStack(spacing: 6) {
                    ForEach(ReaderTheme.allCases, id: \.self) { item in
                        Button {
                            settings = settings.setting(theme: item)
                        } label: {
                            Circle()
                                .fill(Tokens.palette(for: item).background)
                                .frame(width: 28, height: 28)
                                .overlay(
                                    Circle().strokeBorder(
                                        settings.theme == item ? Color.accentColor : Color(.separator),
                                        lineWidth: settings.theme == item ? 2 : 0.5
                                    )
                                )
                                .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.title)
                        .accessibilityAddTraits(settings.theme == item ? [.isSelected] : [])
                    }
                }
            }

            row("页边距") {
                Picker("页边距", selection: Binding(
                    get: { settings.margin },
                    set: { settings = settings.setting(margin: $0) }
                )) {
                    ForEach(ReaderMargin.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            row("亮度") {
                Slider(value: Binding(
                    get: { settings.brightness },
                    set: { settings = settings.setting(brightness: $0) }
                ), in: ReaderSettings.brightnessRange, step: 0.01)
                .accessibilityLabel("屏幕亮度")
                .accessibilityValue("\(Int(settings.brightness * 100))%")

                Text("\(Int(settings.brightness * 100))%")
                    .font(Tokens.textStyle(.body))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, alignment: .trailing)
            }

            row("翻页") {
                Picker("翻页方式", selection: Binding(
                    get: { settings.pageTurnMode },
                    set: { settings = settings.setting(pageTurnMode: $0) }
                )) {
                    ForEach(PageTurnMode.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if let note = settings.pageTurnMode.pdfCapabilityNote {
                Text(note)
                    .font(Tokens.textStyle(.footnote))
                    .foregroundStyle(.secondary)
            }

            // 诚实标注：PDF 的页面内容是固定版式，字号/页边距改了也不会重排
            Text("PDF 为固定版式：主题与翻页即时生效，字号与页边距只影响文本类格式。")
                .font(Tokens.textStyle(.footnote))
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
        .font(Tokens.textStyle(.body))
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    /// 左标签 + 右控件，标签宽度固定，避免滑杆与数值来回跳。
    private func row<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(Tokens.textStyle(.subheadline))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            content()
        }
    }
}

#endif