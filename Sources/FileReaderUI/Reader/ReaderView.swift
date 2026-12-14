import SwiftUI
import FileReaderCore

#if os(iOS)
import PDFKit
import UIKit

/// PDF 阅读器。工具栏默认隐藏，点页面唤出（文档 §7）。
public struct ReaderView: View {

    public let fileURL: URL

    @Environment(\.dismiss) private var dismiss
    @State private var settingsStore = SettingsStore()
    @State private var document: PDFDocument?
    @State private var controller: PDFAnnotationController?
    @State private var settings: ReaderSettings?
    @State private var showToolbar = false
    @State private var showPanel = false
    @State private var showExitChoice = false
    @State private var saveError: String?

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
                    description: Text("当前版本仅支持 PDF 阅读，其余格式见 README 的实现范围")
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
                background: UIColor(palette.background)
            ) {
                withAnimation(.easeInOut(duration: 0.18)) { showToolbar.toggle() }
            }
            .ignoresSafeArea()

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

    // MARK: - 动作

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

// MARK: - PDFKit 桥接

private struct PDFKitRepresentable: UIViewRepresentable {
    let document: PDFDocument
    let mode: PageTurnMode
    let background: UIColor
    let onTap: () -> Void

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = document
        view.autoScales = true
        view.displayMode = mode.pdfDisplayMode
        view.displayDirection = .vertical
        view.backgroundColor = background
        mode.apply(to: view)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap))
        tap.numberOfTapsRequired = 1
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
        if view.backgroundColor != background { view.backgroundColor = background }
        if view.displayMode != mode.pdfDisplayMode { mode.apply(to: view) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    final class Coordinator: NSObject {
        private let onTap: () -> Void
        init(onTap: @escaping () -> Void) { self.onTap = onTap }

        @objc func handleTap() { onTap() }
    }
}

// MARK: - 显示设置面板

private struct ReaderSettingsPanel: View {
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

#else

/// macOS 构建占位：PDF 阅读依赖 PDFKit 的 UIKit 视图，只在 iOS 上可用。
public struct ReaderView: View {
    public let fileURL: URL
    public init(fileURL: URL) { self.fileURL = fileURL }
    public var body: some View {
        ContentUnavailableView("需要在 iOS 运行", systemImage: "iphone", description: Text("阅读器视图仅支持 iOS 17 及以上"))
    }
}

#endif