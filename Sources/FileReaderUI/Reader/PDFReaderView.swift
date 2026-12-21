#if os(iOS)
import SwiftUI
import PDFKit
import UIKit
import SwiftData
import FileReaderCore

/// PDF 阅读器（文档 §6）：PDFKit 正文 + 划选批注工具条 + 批注列表 + 显隐开关 + 写回保存。
///
/// 工具栏默认隐藏、点页面唤出；批注相关全部走 `PDFAnnotationController`，视图不直接改 `PDFAnnotation`。
/// 旁挂记录（最近阅读、待同步标记）统一走 `ReaderSessionStore`。
public struct PDFReaderView: View {

    public let fileURL: URL

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var settingsStore = SettingsStore()
    @State private var session: ReaderSessionStore?
    @State private var document: PDFDocument?
    @State private var controller: PDFAnnotationController?
    @State private var settings: ReaderSettings?
    @State private var brightness = BrightnessController()

    @State private var showToolbar = false
    @State private var showPanel = false
    @State private var showExitChoice = false
    @State private var showAnnotationList = false
    @State private var saveError: String?
    /// 非阻塞提示：上次未保存的批注、保存成功都走这里，不弹窗打断阅读
    @State private var notice: String?

    /// 本轮改动计数：弹窗里的 N 与明细。落库的记录只是崩溃兜底，界面以这里为准。
    @State private var tally = EditTally()
    /// `PDFAnnotationController` 不是可观察对象：批注显隐变化后靠这个令牌让工具条重算标题
    @State private var chromeRevision = 0
    @State private var pageCount = 0
    /// 续读起点：打开时从旁挂记录取，夹在有效页范围内，交给 `PDFKitRepresentable` 首帧定位
    @State private var initialPageIndex = 0

    // 划选态：选区 + 选区在 PDFView 视图坐标里的矩形（用来定位浮动工具条）
    @State private var selection: PDFSelection?
    @State private var selectionRect: CGRect = .zero
    @State private var clearSelectionToken = 0

    // 批注列表跳转、评论输入
    @State private var jump: PDFJump?
    @State private var commentTarget: PDFSelection?
    @State private var commentDraft = ""

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var body: some View {
        Group {
            if let document, let controller, let settings {
                content(document: document, controller: controller, settings: settings)
            } else {
                ContentUnavailableView(
                    "无法打开",
                    systemImage: "doc.questionmark",
                    description: Text("这个 PDF 可能已损坏或被密码保护")
                )
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task { prepare() }
        .onDisappear { brightness.restore() }
    }

    // MARK: - 主体

    @ViewBuilder
    private func content(
        document: PDFDocument,
        controller: PDFAnnotationController,
        settings: ReaderSettings
    ) -> some View {
        let palette = Tokens.palette(for: settings.theme)

        ZStack(alignment: .bottom) {
            PDFKitRepresentable(
                document: document,
                mode: settings.pageTurnMode,
                background: UIColor(palette.background),
                clearSelectionToken: clearSelectionToken,
                jump: jump,
                initialPageIndex: initialPageIndex,
                onTap: {
                    // 有选区时不切换工具条：这一次点击属于文本选择，不是唤出工具栏
                    guard selection == nil else { return }
                    withAnimation(.easeInOut(duration: 0.18)) { showToolbar.toggle() }
                },
                onSelectionChanged: { newSelection, rect in
                    withAnimation(.easeInOut(duration: 0.15)) {
                        selection = newSelection
                        selectionRect = newSelection == nil ? .zero : rect
                    }
                },
                onPageChanged: { index, total in
                    recordProgress(pageIndex: index, pageCount: total)
                }
            )
            .ignoresSafeArea()

            // 划选浮动工具条：按 PDFView 视图坐标定位，因此同样忽略安全区，坐标系才对得上
            if let selection, selectionRect != .zero {
                GeometryReader { proxy in
                    AnnotationToolbar(
                        onHighlight: { color in
                            addMarkup(selection, type: .highlight, color: color, controller: controller)
                        },
                        onUnderline: {
                            addMarkup(selection, type: .underline, color: .systemBlue, controller: controller)
                        },
                        onStrikeOut: {
                            addMarkup(selection, type: .strikeOut, color: .systemRed, controller: controller)
                        },
                        onComment: {
                            commentDraft = ""
                            commentTarget = selection
                        },
                        onDismiss: { clearSelection() }
                    )
                    .position(x: anchorX(width: proxy.size.width), y: anchorY(height: proxy.size.height))
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }

            // 工具条默认隐藏，点页面淡入；用浮层而非 safeAreaInset，
            // 避免隐藏时仍占掉 52pt 正文高度。
            toolbar(controller: controller, palette: palette)
                .opacity(showToolbar ? 1 : 0)
                .offset(y: showToolbar ? 0 : 12)
                .allowsHitTesting(showToolbar)
                .animation(.easeInOut(duration: 0.18), value: showToolbar)
        }
        .sheet(isPresented: $showPanel) {
            ReaderSettingsPanel(settings: binding(fallback: settings))
                .presentationDetents([.height(340)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAnnotationList) {
            AnnotationListPanel(
                document: document,
                controller: controller,
                onJump: { pageIndex, bounds in
                    jump = PDFJump(pageIndex: pageIndex, bounds: bounds)
                    showAnnotationList = false
                },
                onEdit: { deleted in
                    guard deleted > 0 else { return }
                    tally.deleted += deleted
                    session?.recordEdit(fileURL: fileURL, deleted: deleted)
                }
            )
        }
        .alert("添加评论", isPresented: Binding(
            get: { commentTarget != nil },
            set: { if !$0 { commentTarget = nil } }
        )) {
            TextField("评论内容", text: $commentDraft, axis: .vertical)
            Button("取消", role: .cancel) { commentTarget = nil }
            Button("添加") { commitComment(controller) }
        } message: {
            Text("评论挂在选区末尾，随批注一起写回文件")
        }
        .confirmationDialog(exitTitle, isPresented: $showExitChoice, titleVisibility: .visible) {
            Button("保存并退出") { saveThenExit(controller) }
            Button("放弃修改", role: .destructive) { discardAndExit() }
            Button("继续阅读", role: .cancel) {}
        } message: {
            Text(exitMessage)
        }
        .alert("保存失败", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("好", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
        .notice($notice)
        .onChange(of: settings.brightness) { _, newValue in
            brightness.apply(newValue)
        }
        // 批注列表里也能切换显隐，关掉面板时同步工具条标题
        .onChange(of: showAnnotationList) { _, shown in
            if !shown { chromeRevision += 1 }
        }
        .onAppear { brightness.apply(settings.brightness) }
    }

    // MARK: - 退出弹窗文案（文档 §6.3：标题带 N，正文带明细）

    private var exitTitle: String {
        if let summary = session?.pendingSummary(for: fileURL) { return summary.title }
        return "有 \(tally.total) 处批注修改尚未保存到文件"
    }

    private var exitMessage: String {
        let detail = session?.pendingSummary(for: fileURL)?.detail ?? tally.summary
        if detail == "无改动" { return "离开后未保存的批注修改不会保留" }
        return "\(detail)。离开后未保存的批注修改不会保留"
    }

    // MARK: - 主工具栏

    @ViewBuilder
    private func toolbar(
        controller: PDFAnnotationController,
        palette: Tokens.Palette
    ) -> some View {
        HStack(spacing: 8) {
            let annotationsVisible = controller.isAnnotationDisplayEnabled
            _ = chromeRevision

            toolbarButton("返回", systemImage: "chevron.left") {
                if controller.hasUnsavedChanges { showExitChoice = true } else { dismiss() }
            }

            toolbarButton("显示设置", systemImage: "textformat.size") {
                showPanel = true
            }

            toolbarButton("批注列表", systemImage: "list.bullet.rectangle") {
                showAnnotationList = true
            }

            toolbarButton(
                annotationsVisible ? "隐藏批注" : "显示批注",
                systemImage: annotationsVisible ? "eye.slash" : "eye"
            ) {
                controller.setAnnotationsHidden(annotationsVisible)
                chromeRevision += 1
            }

            Spacer(minLength: 0)

            if controller.hasUnsavedChanges {
                toolbarButton("保存批注", systemImage: "square.and.arrow.down") {
                    save(controller)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Tokens.toolbarHeight)
        .frame(maxWidth: .infinity)
        .foregroundStyle(palette.label)
        .background(.regularMaterial)
        .overlay(alignment: .top) {
            Divider()
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func toolbarButton(
        _ label: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(Tokens.textStyle(.body))
                .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: - 浮动工具条定位

    private func anchorX(width: CGFloat) -> CGFloat {
        let half = AnnotationToolbar.width / 2
        let minX = half + 8
        let maxX = max(minX, width - half - 8)
        return min(max(selectionRect.midX, minX), maxX)
    }

    private func anchorY(height: CGFloat) -> CGFloat {
        let half = AnnotationToolbar.height / 2
        let above = selectionRect.minY - half - 12
        if above > 8 { return above }
        return min(selectionRect.maxY + half + 12, height - half - 8)
    }

    // MARK: - 批注动作

    private func addMarkup(
        _ selection: PDFSelection,
        type: PDFAnnotationSubtype,
        color: UIColor,
        controller: PDFAnnotationController
    ) {
        let created = controller.addLineMarkup(selection: selection, type: type, color: color)
        if !created.isEmpty {
            tally.added += 1
            session?.recordEdit(fileURL: fileURL, added: 1)
        }
        clearSelection()
    }

    private func commitComment(_ controller: PDFAnnotationController) {
        guard let selection = commentTarget, let page = selection.pages.first else {
            commentTarget = nil
            return
        }
        let text = commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            let bounds = selection.bounds(for: page)
            _ = controller.addTextNote(
                at: CGPoint(x: max(bounds.maxX - 24, bounds.minX), y: bounds.maxY),
                on: page,
                text: text,
                color: .systemOrange
            )
            tally.added += 1
            session?.recordEdit(fileURL: fileURL, added: 1)
        }
        commentTarget = nil
        clearSelection()
    }

    /// 清选区：递增 token 让 PDFView 执行 clearSelection()，同时收起浮动工具条。
    private func clearSelection() {
        clearSelectionToken += 1
        selection = nil
        selectionRect = .zero
    }

    // MARK: - 载入 / 保存 / 进度

    private func prepare() {
        let store = ReaderSessionStore(context: modelContext)
        session = store
        load(store)
    }

    private func load(_ store: ReaderSessionStore) {
        guard let document = PDFDocument(url: fileURL) else { return }
        self.document = document
        self.controller = PDFAnnotationController(document: document)
        let loaded = settingsStore.settings(for: fileURL)
        self.settings = loaded

        pageCount = document.pageCount
        // 续读（文档 §5）：先取上次页码并夹到有效范围，再交给首帧定位；
        // 没有记录时保持 0，等价于从头读。
        let saved = store.progress(for: fileURL)?.pageIndex ?? 0
        initialPageIndex = min(max(saved, 0), max(document.pageCount - 1, 0))
        // 只刷新页数、不动页码：打开等于把上次进度清零会让「最近阅读」丢掉位置
        store.markOpened(fileURL: fileURL, pageCount: document.pageCount)
        // 打开时消费一次：上次崩溃留下的标记只提示、不提供恢复（文档 §6.3）
        // 打开时消费一次：上次崩溃留下的标记只提示、不恢复（文档 §6.3）
        notice = store.consumeCrashNotice(for: fileURL)
    }

    private func recordProgress(pageIndex: Int, pageCount total: Int) {
        pageCount = total
        session?.updateProgress(fileURL: fileURL, pageIndex: pageIndex, pageCount: total)
    }

    private func binding(fallback: ReaderSettings) -> Binding<ReaderSettings> {
        Binding(
            get: { settings ?? fallback },
            set: { newValue in
                settings = newValue
                settingsStore.setOverride(for: fileURL, settings: newValue)
            }
        )
    }

    private func save(_ controller: PDFAnnotationController) {
        do {
            _ = try controller.save(to: fileURL)
            showExitChoice = false
            saveError = nil
            tally.reset()
            session?.markSaved(fileURL: fileURL)
            notice = "批注已保存"
        } catch let error as PDFAnnotationError {
            // 写回失败时 hasUnsavedChanges 仍为 true，用户可重试或放弃
            showExitChoice = false
            saveError = error.message
        } catch {
            showExitChoice = false
            saveError = error.localizedDescription
        }
    }

    private func saveThenExit(_ controller: PDFAnnotationController) {
        save(controller)
        if !controller.hasUnsavedChanges { dismiss() }
    }

    /// 放弃：清掉旁挂标记，视图销毁后 PDFDocument 也跟着释放，再打开就是磁盘上的原文件。
    private func discardAndExit() {
        tally.reset()
        session?.markDiscarded(fileURL: fileURL)
        dismiss()
    }
}

/// 本轮改动计数（新增 / 修改 / 删除）。
struct EditTally: Equatable {
    var added = 0
    var updated = 0
    var deleted = 0

    var total: Int { added + updated + deleted }

    var summary: String {
        var parts: [String] = []
        if added > 0 { parts.append("新增 \(added)") }
        if updated > 0 { parts.append("修改 \(updated)") }
        if deleted > 0 { parts.append("删除 \(deleted)") }
        return parts.isEmpty ? "无改动" : parts.joined(separator: " · ")
    }

    mutating func reset() {
        added = 0
        updated = 0
        deleted = 0
    }
}

#else

/// macOS 构建占位：PDF 阅读依赖 PDFKit 的 UIKit 视图，只在 iOS 上可用。
public struct PDFReaderView: View {

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var body: some View {
        ContentUnavailableView(
            "需要在 iOS 运行",
            systemImage: "iphone",
            description: Text("阅读器视图仅支持 iOS 17 及以上")
        )
    }
}

#endif