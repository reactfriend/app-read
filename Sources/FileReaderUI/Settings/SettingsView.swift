import SwiftUI
import FileReaderCore

/// 设置：全局默认显示参数 + 回收站入口 + 关于（文档 §10）。
/// 行距、段距按 v3.1.1 已移除，本页不出现这两项。
public struct SettingsView: View {

    @State private var store = SettingsStore()
    @State private var showRecycleBin = false

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                Section("阅读显示") {
                    LabeledContent("字号") {
                        HStack(spacing: 10) {
                            Slider(
                                value: Binding(
                                    get: { Double(store.global.fontSize) },
                                    set: { store.updateGlobal(store.global.setting(fontSize: Int($0.rounded()))) }
                                ),
                                in: Double(ReaderSettings.fontSizeRange.lowerBound)...Double(ReaderSettings.fontSizeRange.upperBound),
                                step: 1
                            )
                            Text("\(store.global.fontSize)")
                                .monospacedDigit()
                                .frame(width: 28, alignment: .trailing)
                                .foregroundStyle(.secondary)
                        }
                    }

                    LabeledContent("字体") {
                        Picker("字体", selection: Binding(
                            get: { store.global.fontFamily },
                            set: { store.updateGlobal(store.global.setting(fontFamily: $0)) }
                        )) {
                            ForEach(ReaderFontFamily.allCases, id: \.self) { family in
                                Text(family.title).tag(family)
                            }
                        }
                        .labelsHidden()
                    }
                }

                Section("主题") {
                    HStack(spacing: 8) {
                        ForEach(ReaderTheme.allCases, id: \.self) { theme in
                            Button {
                                store.updateGlobal(store.global.setting(theme: theme))
                            } label: {
                                VStack(spacing: 6) {
                                    Circle()
                                        .fill(Tokens.palette(for: theme).background)
                                        .frame(width: 30, height: 30)
                                        .overlay(
                                            Circle().strokeBorder(
                                                store.global.theme == theme
                                                    ? Color.accentColor
                                                    : Color.secondary.opacity(0.3),
                                                lineWidth: store.global.theme == theme ? 2 : 1
                                            )
                                        )
                                    Text(theme.title)
                                        .font(Tokens.textStyle(.caption))
                                        .foregroundStyle(store.global.theme == theme ? Color.primary : Color.secondary)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: Tokens.minHitTarget + 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(theme.title)主题")
                            .accessibilityAddTraits(store.global.theme == theme ? [.isSelected] : [])
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("版式") {
                    Picker("页边距", selection: Binding(
                        get: { store.global.margin },
                        set: { store.updateGlobal(store.global.setting(margin: $0)) }
                    )) {
                        ForEach(ReaderMargin.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    Picker("翻页方式", selection: Binding(
                        get: { store.global.pageTurnMode },
                        set: { store.updateGlobal(store.global.setting(pageTurnMode: $0)) }
                    )) {
                        ForEach(PageTurnMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if let note = store.global.pageTurnMode.pdfCapabilityNote {
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("亮度") {
                    Slider(
                        value: Binding(
                            get: { store.global.brightness },
                            set: { store.updateGlobal(store.global.setting(brightness: $0)) }
                        ),
                        in: ReaderSettings.brightnessRange,
                        step: 0.01
                    )
                    Text("\(Int(store.global.brightness * 100))%")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("存储") {
                    Button {
                        showRecycleBin = true
                    } label: {
                        Label("回收站", systemImage: "trash")
                    }
                    Text("删除的文件保留 30 天，到期自动清理")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("关于") {
                    LabeledContent("版本", value: "1.0.0")
                    Text("零数据收集：不联网、不上传、无账号。全部文件与设置只保存在本机。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .sheet(isPresented: $showRecycleBin) {
                RecycleBinView()
                    .presentationDetents([.medium, .large])
            }
        }
    }
}

/// 回收站：占位实现，仅列出沙盒内 `.trash` 目录中的文件（删除流程尚未接入）。
struct RecycleBinView: View {
    @Environment(\.dismiss) private var dismiss

    private var trashURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return documents.appendingPathComponent(".trash", isDirectory: true)
    }

    var body: some View {
        NavigationStack {
            List {
                let items = (try? FileManager.default.contentsOfDirectory(
                    at: trashURL,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                )) ?? []

                if items.isEmpty {
                    ContentUnavailableView("回收站是空的", systemImage: "trash", description: Text("删除的文件会在这里保留 30 天"))
                } else {
                    ForEach(items, id: \.self) { url in
                        Text(url.lastPathComponent)
                    }
                }
            }
            .navigationTitle("回收站")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}