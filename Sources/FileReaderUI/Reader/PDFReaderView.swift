#if os(iOS)
import SwiftUI
import PDFKit
import UIKit
import FileReaderCore

/// PDF 阅读器（文档 §6）：PDFKit 正文 + 划选批注工具条 + 批注列表 + 显隐开关 + 写回保存。
///
/// 工具栏默认隐藏、点页面唤出；批注相关全部走 `PDFAnnotationController`，视图不直接改 `PDFAnnotation`。
public struct PDFReaderView: View {

    public let fileURL: URL

    @Environment(\.dismiss) private var dismiss
    @State private var settingsStore = SettingsStore()
    @State private var document: PDFDocument?
    @State private var controller: PDFAnnotationController?
    @State private var settings: ReaderSettings?

    @State private var showToolbar = false
    @State private var showPanel = false
    @State private var showExitChoice = false
    @State private var showAnnotationList = false
    @State private var saveError: String?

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
        .task { load() }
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
                .presentationDetents([.height(300)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAnnotationList) {
            AnnotationListPanel(
                document: document,
                controller: controller,
                onJump: { pageIndex, bounds in
                    jump = PDFJump(pageIndex: pageIndex, bounds: bounds)
                    showAnnotationList = false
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
        .confirmationDialog("有批注修改尚未保存到文件", isPresented: $showExitChoice, titleVisibility: .visible) {
            Button("保存并退出") { saveThenExit(controller) }
            Button("放弃修改", role: .destructive) { dismiss() }
            Button("继续阅读", role: .cancel) {}
        } message: {
            Text("离开后未保存的批注修改不会保留")
        }
        .alert("保存失败", isPresented: Binding(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("好", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    // MARK: - 主工具栏

    @ViewBuilder
    private func toolbar(
        controller: PDFAnnotationController,
        palette: Tokens.Palette
    ) -> some View {
        HStack(spacing: 8) {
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
                controller.isAnnotationDisplayEnabled ? "隐藏批注" : "显示批注",
                systemImage: controller.isAnnotationDisplayEnabled ? "eye.slash" : "eye"
            ) {
                controller.setAnnotationsHidden(controller.isAnnotationDisplayEnabled)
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
        _ = controller.addLineMarkup(selection: selection, type: type, color: color)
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

    // MARK: - 载入 / 保存

    private func load() {
        guard let document = PDFDocument(url: fileURL) else { return }
        self.document = document
        self.controller = PDFAnnotationController(document: document)
        self.settings = settingsStore.settings(for: fileURL)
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