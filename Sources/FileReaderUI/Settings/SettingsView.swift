#if !os(macOS)
import SwiftUI
import SwiftData
import FileReaderCore

/// 设置（文档 §10）。需求：设置页做成「多列」，点哪一列就下钻到对应子页——
/// 回收站、文本设置、关于各自独立成页，根页只留三条入口。
///
/// 行距、段距按 v3.1.1 已移除，本页不出现这两项。
public struct SettingsView: View {

    /// 全局默认设置的唯一实例由 `RootTabView` 经 environment 下发（BUG 清单 B28）
    @Environment(SettingsStore.self) private var store

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        RecycleBinView()
                    } label: {
                        SettingsEntryRow(
                            icon: "trash",
                            title: "回收站",
                            subtitle: "删除的文件保留 30 天，可批量恢复或彻底删除"
                        )
                    }
                }

                Section {
                    NavigationLink {
                        ReaderSettingsDefaultsView()
                    } label: {
                        SettingsEntryRow(
                            icon: "textformat",
                            title: "文本设置",
                            subtitle: "字号、字体、主题、版式、亮度"
                        )
                    }
                }

                Section {
                    NavigationLink {
                        AIAssistantView()
                    } label: {
                        SettingsEntryRow(
                            icon: "sparkles",
                            title: "问 AI",
                            subtitle: store.aiConfig.isEnabled
                                ? (store.aiConfig.problem ?? "已开启：长按选中一句可提问")
                                : "默认关闭；开启前会先给你看要发什么"
                        )
                    }
                }

                Section {
                    NavigationLink {
                        AboutView()
                    } label: {
                        SettingsEntryRow(
                            icon: "info.circle",
                            title: "关于",
                            subtitle: "版本 1.0.0 · 本机存储，默认不联网"
                        )
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("设置")
        }
    }
}

/// 设置根页的一行入口：图标 + 标题 + 说明，整行可点（由 `NavigationLink` 提供命中区）。
private struct SettingsEntryRow: View {

    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: Tokens.Spacing.m) {
            Image(systemName: icon)
                .font(Tokens.textStyle(.body))
                .foregroundStyle(Tokens.UI.tint)
                .frame(width: Tokens.iconColumn, alignment: .center)

            VStack(alignment: .leading, spacing: Tokens.Spacing.xxs) {
                Text(title)
                    .font(Tokens.textStyle(.body))
                    .foregroundStyle(Tokens.UI.label)
                Text(subtitle)
                    .font(Tokens.textStyle(.caption))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
                    .lineLimit(2)
            }
        }
        .frame(minHeight: Tokens.minHitTarget)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(title)，\(subtitle)"))
    }
}

/// 文本设置子页：全局默认显示参数。改这里等于改「所有没单独调过的文件」。
struct ReaderSettingsDefaultsView: View {

    @Environment(SettingsStore.self) private var store

    var body: some View {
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
        }
        .navigationTitle("文本设置")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 关于子页。
struct AboutView: View {

    var body: some View {
        Form {
            Section {
                LabeledContent("版本", value: "1.0.0")
            }
            Section("隐私") {
                Text("默认不联网、不上传、无账号。全部文件、阅读记录与设置只保存在本机；删除的文件进回收站，30 天后自动清理。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("唯一例外是你主动开启的「问 AI」：开关默认关闭，开启前必须同意整页说明，每一次发送前都会显示这次要发的那段原文；关掉开关后不会再有任何请求。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 回收站：读取沙盒 `.trash`，支持恢复、单条彻底删除、批量操作、清空（文档 §4.3）。
///
/// 需求：只显示「剩余 dd 天」，不显示删除时刻；支持复选框批量删除/恢复。
struct RecycleBinView: View {

    @Environment(\.modelContext) private var modelContext

    @State private var entries: [TrashEntry] = []
    @State private var pendingPurge: TrashEntry?
    @State private var confirmEmpty = false
    /// 批量选择态 + 已勾选项（`TrashEntry.id`）
    @State private var isSelecting = false
    @State private var selected: Set<UUID> = []
    @State private var confirmBatchPurge = false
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

    /// 全选判定：都在选中集里才算全选
    private var allSelected: Bool {
        !entries.isEmpty && selected.count == entries.count
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                FREmptyState(
                    title: "回收站是空的",
                    systemImage: "trash",
                    message: "删除的文件会在这里保留 30 天，到期自动清理"
                )
            } else {
                list
            }
        }
        .navigationTitle("回收站")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .safeAreaInset(edge: .bottom) {
            if isSelecting && !entries.isEmpty {
                batchBar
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
        .confirmationDialog(
            "彻底删除选中的 \(selected.count) 项？",
            isPresented: $confirmBatchPurge,
            titleVisibility: .visible
        ) {
            Button("彻底删除", role: .destructive) { purgeSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法恢复")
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

    // MARK: - 列表

    private var list: some View {
        List {
            ForEach(entries) { entry in
                row(entry)
                    // 选择态下不挂左滑：两种删除入口同时在会互相抢手势
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !isSelecting {
                            Button("删除", role: .destructive) { pendingPurge = entry }
                        }
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        if !isSelecting {
                            Button("恢复", systemImage: "arrow.uturn.backward") { restore([entry]) }
                                .tint(.accentColor)
                        }
                    }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { reload() }
    }

    private func row(_ entry: TrashEntry) -> some View {
        Button {
            guard isSelecting else { return }
            toggle(entry)
        } label: {
            HStack(spacing: Tokens.Spacing.s) {
                if isSelecting {
                    Image(systemName: selected.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                        .font(Tokens.textStyle(.title3))
                        .foregroundStyle(selected.contains(entry.id) ? Tokens.UI.tint : Tokens.UI.tertiaryLabel)
                        .accessibilityHidden(true)
                }
                FRListRow(
                    icon: entry.isDirectory ? "folder" : "doc",
                    title: entry.name,
                    subtitle: subtitle(for: entry)
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(entry.name)，\(subtitle(for: entry))"))
        .accessibilityAddTraits(isSelecting && selected.contains(entry.id) ? [.isSelected] : [])
    }

    /// 需求：只显示「剩余 dd 天」，不显示删除日期。
    private func subtitle(for entry: TrashEntry) -> String {
        let days = store.remainingDays(for: entry)
        return days > 0 ? "剩余 \(days) 天" : "今天到期"
    }

    // MARK: - 工具栏与批量条

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") {
                    isSelecting = false
                    selected.removeAll()
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(allSelected ? "取消全选" : "全选") {
                    selected = allSelected ? [] : Set(entries.map(\.id))
                }
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                Button("选择") {
                    isSelecting = true
                    selected.removeAll()
                }
                .disabled(entries.isEmpty)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("清空", role: .destructive) { confirmEmpty = true }
                    .disabled(entries.isEmpty)
            }
        }
    }

    private var batchBar: some View {
        HStack(spacing: Tokens.Spacing.m) {
            Button {
                restore(entries.filter { selected.contains($0.id) })
            } label: {
                Label("恢复", systemImage: "arrow.uturn.backward")
                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitTarget)
            }
            .disabled(selected.isEmpty)

            Button(role: .destructive) {
                confirmBatchPurge = true
            } label: {
                Label("彻底删除", systemImage: "trash")
                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitTarget)
            }
            .disabled(selected.isEmpty)
        }
        .font(Tokens.textStyle(.body))
        .padding(.horizontal, Tokens.Spacing.l)
        .padding(.vertical, Tokens.Spacing.s)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - 数据

    private func toggle(_ entry: TrashEntry) {
        if selected.contains(entry.id) {
            selected.remove(entry.id)
        } else {
            selected.insert(entry.id)
        }
    }

    private func reload() {
        // 打开回收站时先按 30 天规则清一遍，过期项不该再出现在列表里
        _ = store.purgeExpired()
        let loaded = store.loadDetailed()
        entries = loaded.entries
        // 列表变了，已勾选项里可能有不存在的条目，清掉避免「删 3 项实际只删 2 项」
        selected = selected.intersection(Set(entries.map(\.id)))
        // 索引重建过：真实删除时间已丢失，保留期从今天重算（BUG 清单 B30），得让用户知道
        if loaded.didRebuildIndex, !entries.isEmpty {
            notice = "回收站索引已重建，保留期从今天重新计算"
        }
    }

    // MARK: - 恢复

    /// 单项恢复与批量恢复共用：逐条恢复，成功计数 + 首条特殊落位的提示，
    /// 失败不打断其余条目（批量里一条坏掉不该让后面 9 条都恢复不了）。
    private func restore(_ targets: [TrashEntry]) {
        guard !targets.isEmpty else { return }
        var restoredCount = 0
        var renamedCount = 0
        var fellBackCount = 0
        var firstError: String?

        for entry in targets {
            do {
                let outcome = try store.restore(entry)
                let url: URL
                switch outcome {
                case .restored(let restored):
                    url = restored
                case .renamed(let renamed, _):
                    url = renamed
                    renamedCount += 1
                case .fellBackToRoot(let fellBack):
                    url = fellBack
                    fellBackCount += 1
                }
                followRestore(entry: entry, to: url)
                restoredCount += 1
            } catch let error as TrashError {
                if firstError == nil { firstError = error.message }
            } catch {
                if firstError == nil { firstError = "恢复失败：\(error.localizedDescription)" }
            }
        }

        reload()
        if restoredCount > 0 {
            var parts = ["已恢复 \(restoredCount) 项"]
            if renamedCount > 0 { parts.append("\(renamedCount) 项因同名自动改名") }
            if fellBackCount > 0 { parts.append("\(fellBackCount) 项原文件夹已不在，放回根目录") }
            notice = parts.joined(separator: "，")
        }
        if let firstError { message = firstError }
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

    // MARK: - 彻底删除

    private func purgePending() {
        guard let entry = pendingPurge else { return }
        pendingPurge = nil
        let name = entry.name
        do {
            try store.purge(entry)
            discardRecords(of: entry)
            reload()
            notice = "已彻底删除「\(name)」"
        } catch let error as TrashError {
            message = error.message
        } catch {
            message = "删除失败：\(error.localizedDescription)"
        }
    }

    private func purgeSelected() {
        let targets = entries.filter { selected.contains($0.id) }
        guard !targets.isEmpty else { return }
        var purged = 0
        var firstError: String?
        for entry in targets {
            do {
                try store.purge(entry)
                discardRecords(of: entry)
                purged += 1
            } catch let error as TrashError {
                if firstError == nil { firstError = error.message }
            } catch {
                if firstError == nil { firstError = "删除失败：\(error.localizedDescription)" }
            }
        }
        selected.removeAll()
        reload()
        if purged > 0 { notice = "已彻底删除 \(purged) 项" }
        if let firstError { message = firstError }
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
            selected.removeAll()
            notice = "已清空 \(count) 项"
            reload()
        } catch let error as TrashError {
            message = error.message
        } catch {
            message = "清空失败：\(error.localizedDescription)"
        }
    }

    /// 彻底删除 = 文件真的没了，连带清掉最近阅读、待同步记录与文件级设置。
    private func discardRecords(of entry: TrashEntry) {
        PersistenceCascade.remove(
            relativePath: entry.originalRelativePath,
            isDirectory: entry.isDirectory,
            context: modelContext
        )
        settingsStore.removeOverrides(relativePath: entry.originalRelativePath)
    }
}
#endif
