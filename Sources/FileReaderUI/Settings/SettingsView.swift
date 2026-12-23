#if !os(macOS)
import SwiftUI
import SwiftData
import FileReaderCore

/// 设置：全局默认显示参数 + 回收站入口 + 关于（文档 §10）。
/// 行距、段距按 v3.1.1 已移除，本页不出现这两项。
public struct SettingsView: View {

    /// 全局默认设置的唯一实例由 `RootTabView` 经 environment 下发（BUG 清单 B28）
    @Environment(SettingsStore.self) private var store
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

/// 回收站：读取沙盒 `.trash`，支持恢复、单条彻底删除、清空（文档 §4.3）。
struct RecycleBinView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var entries: [TrashEntry] = []
    @State private var pendingPurge: TrashEntry?
    @State private var confirmEmpty = false
    /// 彻底删除后顺手清掉文件级阅读设置，别留死键（BUG 清单 B08）；
    /// 与其它页共用同一实例（B28），恢复时才能把设置带到新路径（B27）
    @Environment(SettingsStore.self) private var settingsStore
    /// 失败才弹 alert；恢复、清空这类成功反馈走提示条
    @State private var message: String?
    @State private var notice: String?

    private var rootURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    private var store: TrashStore { TrashStore(rootURL: rootURL) }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    FREmptyState(
                        title: "回收站是空的",
                        systemImage: "trash",
                        message: "删除的文件会在这里保留 30 天，到期自动清理"
                    )
                } else {
                    List {
                        ForEach(entries) { entry in
                            row(entry)
                                .swipeActions(edge: .trailing) {
                                    Button("删除", role: .destructive) { pendingPurge = entry }
                                }
                                .swipeActions(edge: .leading) {
                                    Button("恢复", systemImage: "arrow.uturn.backward") { restore(entry) }
                                        .tint(.accentColor)
                                }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("回收站")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("清空", role: .destructive) { confirmEmpty = true }
                        .disabled(entries.isEmpty)
                }
            }
            .task { reload() }
            .notice($notice)
            .confirmationDialog(
                "彻底删除「\(pendingPurge?.name ?? "")」？",
                isPresented: Binding(
                    get: { pendingPurge != nil },
                    set: { if !$0 { pendingPurge = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("彻底删除", role: .destructive) { purgePending() }
                Button("取消", role: .cancel) { pendingPurge = nil }
            } message: {
                Text("删除后无法恢复")
            }
            .confirmationDialog(
                "清空回收站？",
                isPresented: $confirmEmpty,
                titleVisibility: .visible
            ) {
                Button("清空 \(entries.count) 项", role: .destructive) { emptyTrash() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("共 \(entries.count) 项，删除后无法恢复")
            }
            .alert("提示", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("好", role: .cancel) { message = nil }
            } message: {
                Text(message ?? "")
            }
        }
    }

    private func row(_ entry: TrashEntry) -> some View {
        FRListRow(
            icon: entry.isDirectory ? "folder" : "doc",
            title: entry.name,
            subtitle: subtitle(for: entry)
        )
    }

    private func subtitle(for entry: TrashEntry) -> String {
        let days = store.remainingDays(for: entry)
        let dayText = days > 0 ? "剩余 \(days) 天" : "今天到期"
        return "\(dayText) · 删除于 \(DisplayFormat.dateTime(entry.deletedAt))"
    }

    private func reload() {
        // 打开回收站时先按 30 天规则清一遍，过期项不该再出现在列表里
        _ = store.purgeExpired()
        let loaded = store.loadDetailed()
        entries = loaded.entries
        // 索引重建过：真实删除时间已丢失，保留期从今天重算（BUG 清单 B30），得让用户知道
        if loaded.didRebuildIndex, !entries.isEmpty {
            notice = "回收站索引已重建，保留期从今天重新计算"
        }
    }

    private func restore(_ entry: TrashEntry) {
        do {
            let outcome = try store.restore(entry)
            let url: URL
            switch outcome {
            case .restored(let restored):
                url = restored
                notice = "已恢复：「\(url.lastPathComponent)」"
            case .renamed(let renamed, let newName):
                url = renamed
                notice = "原位置已有同名文件，已恢复为「\(newName)」"
            case .fellBackToRoot(let fellBack):
                url = fellBack
                notice = "原文件夹已不存在，已恢复到根目录：「\(url.lastPathComponent)」"
            }
            followRestore(entry: entry, to: url)
            reload()
        } catch let error as TrashError {
            message = error.message
        } catch {
            message = "恢复失败：\(error.localizedDescription)"
        }
    }

    /// 恢复不是「原样回来」：改名、回根目录都会换路径，读到第几页与文件级设置得跟过去
    /// （BUG 清单 B27）。不迁移的话，下一次启动对账会把旧记录当孤儿删掉。
    private func followRestore(entry: TrashEntry, to url: URL) {
        // 只处理落在库内的落位；库外（理论上不会发生）宁可不迁，也不写坏键
        guard PathRelation.isSameOrDescendant(url, of: rootURL) else { return }
        let newPath = PathRelation.relativePath(of: url, in: rootURL)
        guard !newPath.isEmpty, newPath != entry.originalRelativePath else { return }

        PersistenceCascade.rekey(
            from: entry.originalRelativePath,
            to: newPath,
            isDirectory: entry.isDirectory,
            context: modelContext
        )
        settingsStore.rekey(relativePath: entry.originalRelativePath, to: newPath)
    }

    private func purgePending() {
        guard let entry = pendingPurge else { return }
        pendingPurge = nil
        let name = entry.name
        do {
            try store.purge(entry)
            // 彻底删除 = 文件真的没了，连带清掉它的最近阅读与待同步记录
            PersistenceCascade.remove(
                relativePath: entry.originalRelativePath,
                isDirectory: entry.isDirectory,
                context: modelContext
            )
            settingsStore.removeOverrides(relativePath: entry.originalRelativePath)
            reload()
            notice = "已彻底删除「\(name)」"
        } catch let error as TrashError {
            message = error.message
        } catch {
            message = "删除失败：\(error.localizedDescription)"
        }
    }

    private func emptyTrash() {
        let paths = entries.map { (relativePath: $0.originalRelativePath, isDirectory: $0.isDirectory) }
        do {
            let count = try store.empty()
            for item in paths {
                PersistenceCascade.remove(
                    relativePath: item.relativePath,
                    isDirectory: item.isDirectory,
                    context: modelContext
                )
                settingsStore.removeOverrides(relativePath: item.relativePath)
            }
            notice = "已清空 \(count) 项"
            reload()
        } catch let error as TrashError {
            message = error.message
        } catch {
            message = "清空失败：\(error.localizedDescription)"
        }
    }
}
#endif
