#if !os(macOS)
import SwiftUI
import Foundation
import FileReaderCore

/// 阅读器内的文件级显示设置（文档 §10）。
///
/// PDF 只认主题、翻页、亮度；字号 / 字体 / 页边距是流式排版参数，
/// EPUB 复用同一份面板（`showsFontFamily: true` + 自己的说明文字），不另建一套控件。
/// 按 v3.1.1：行距、段距不出现在界面上。
public struct ReaderSettingsPanel: View {

    @Binding var settings: ReaderSettings

    /// 面板底部的格式说明。PDF 与 EPUB 的生效范围不同，由调用方给文案。
    private let formatNote: String
    /// 字体族只对流式排版有意义，PDF 不显示这一行。
    private let showsFontFamily: Bool
    /// 样张文字（U5）：传当前书的一段正文，改字号 / 字体 / 页边距时样张立刻重排。
    /// PDF 是固定版式、EPUB 正文在 Readium 里拿不到，两者传 nil 即不显示样张。
    private let sampleText: String?

    public init(
        settings: Binding<ReaderSettings>,
        showsFontFamily: Bool = false,
        formatNote: String = "PDF 为固定版式：主题与翻页即时生效，字号与页边距只影响文本类格式。",
        sampleText: String? = nil
    ) {
        self._settings = settings
        self.showsFontFamily = showsFontFamily
        self.formatNote = formatNote
        self.sampleText = sampleText
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let sampleText, showsFontFamily, !sampleText.isEmpty {
                samplePreview(sampleText)
            }

            if showsFontFamily {
                VStack(alignment: .leading, spacing: 6) {
                    Text("版式")
                        .font(Tokens.textStyle(.subheadline))
                        .foregroundStyle(.secondary)
                    HStack(spacing: Tokens.Spacing.xs) {
                        ForEach(ReaderLayoutPreset.allCases, id: \.self) { preset in
                            let selected = settings.layoutPreset == preset
                            Button {
                                settings = settings.applying(preset)
                            } label: {
                                VStack(spacing: 2) {
                                    Text(preset.title)
                                        .font(Tokens.textStyle(.footnote, weight: selected ? .semibold : .regular))
                                    Text("\(preset.fontSize) 磅")
                                        .font(Tokens.textStyle(.caption2))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, minHeight: Tokens.minHitTarget)
                                .padding(.vertical, 4)
                                .background(
                                    selected ? Color.accentColor.opacity(0.12) : Color(.secondarySystemBackground),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule().strokeBorder(
                                        selected ? Color.accentColor : Color(.separator),
                                        lineWidth: selected ? 1.5 : 0.5
                                    )
                                )
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(preset.title)版式")
                            .accessibilityValue(preset.detail)
                            .accessibilityAddTraits(selected ? [.isSelected] : [])
                        }
                    }
                    if settings.layoutPreset == nil {
                        Text("当前是逐项微调的自定义版式")
                            .font(Tokens.textStyle(.footnote))
                            .foregroundStyle(.secondary)
                    }
                }
            }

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

            if showsFontFamily {
                row("字体") {
                    Picker("字体", selection: Binding(
                        get: { settings.fontFamily },
                        set: { settings = settings.setting(fontFamily: $0) }
                    )) {
                        ForEach(ReaderFontFamily.allCases, id: \.self) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            row("主题") {                HStack(spacing: 6) {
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

            row("进度") {
                Picker("顶部进度", selection: Binding(
                    get: { settings.topProgress },
                    set: { settings = settings.setting(topProgress: $0) }
                )) {
                    ForEach(ReaderProgressStyle.allCases, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("进度显示方式")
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

            // 诚实标注：哪些设置在这个格式上真的生效
            Text(formatNote)
                .font(Tokens.textStyle(.footnote))
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
        .font(Tokens.textStyle(.body))
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    /// 样张预览（U5）：Kindle 的 Aa 面板改一项就能在背后正文看到效果，
    /// 我们面板是整页打开的，所以把「背后正文」缩成一块样张放在面板顶部。
    private func samplePreview(_ text: String) -> some View {
        let palette = Tokens.palette(for: settings.theme)
        let attributed = TXTTextStyle.attributed(
            text: text,
            settings: settings,
            color: UIColor(palette.ink)
        )
        return VStack(alignment: .leading, spacing: 6) {
            Text("样张（改动立刻生效）")
                .font(Tokens.textStyle(.footnote))
                .foregroundStyle(.secondary)
            TXTPageView(
                attributed: attributed,
                pageRange: NSRange(location: 0, length: attributed.length)
            )
            .frame(height: 132)
            .padding(.horizontal, CGFloat(settings.margin.horizontalInset))
            .padding(.vertical, 8)
            .background(palette.background)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(.separator), lineWidth: 0.5)
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("版式样张：字号 \(settings.fontSize) 磅")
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