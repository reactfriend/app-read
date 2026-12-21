import SwiftUI
import ReadiumShared
import ReadiumNavigator
import FileReaderCore
import FileReaderPure
import FileReaderUI

/// EPUB 阅读页（文档 §9）：Readium 正文 + 顶栏（返回 / 标题 / 进度 / 目录 / 设置）。
///
/// 与 PDF 阅读器共用同一套「文件级设置 + 最近阅读 + 亮度」模型，区别只有渲染引擎。
/// 顶栏常驻：EPUB 里的点击要么翻页要么命中链接，没有可靠的手势空档来唤出工具条，
/// 与其做一层会抢手势的透明覆盖，不如把最少几条操作固定在上面。
public struct EpubReaderView: View {

    public let fileURL: URL

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @StateObject private var model = EpubReaderModel()
    @State private var settingsStore = SettingsStore()
    @State private var session: ReaderSessionStore?
    @State private var settings: ReaderSettings?
    @State private var brightness = BrightnessController()

    @State private var showSettings = false
    @State private var showTOC = false
    @State private var notice: String?

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()

            switch model.phase {
            case .loading:
                ProgressView("正在打开「\(fileURL.lastPathComponent)」…")
                    .font(.body)

            case let .failed(message):
                failed(message)

            case .ready:
                if let navigator = model.navigator {
                    EpubNavigatorView(
                        navigator: navigator,
                        onLocationChange: { location in
                            model.note(location: location)
                        },
                        onError: { message in
                            notice = message
                        }
                    )
                    .ignoresSafeArea(edges: .bottom)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if model.phase == .ready { topBar }
        }
        .overlay(alignment: .bottom) {
            if let notice {
                Text(notice)
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 16)
                    .transition(.opacity)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(3))
                        self.notice = nil
                    }
            }
        }
        .task { await prepare() }
        .onDisappear {
            model.flush()
            brightness.restore()
        }
        .sheet(isPresented: $showSettings) {
            if let settings {
                ReaderSettingsPanel(
                    settings: binding(fallback: settings),
                    showsFontFamily: true,
                    formatNote: "EPUB 为流式排版：字号、字体、页边距与主题都会即时重排。"
                )
                .presentationDetents([.height(400)])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showTOC) {
            tocSheet
        }
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("返回")

            VStack(alignment: .leading, spacing: 2) {
                Text(model.title.isEmpty ? fileURL.lastPathComponent : model.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("已读 \(Int((model.progression * 100).rounded()))%")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: 0)

            Button {
                showTOC = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.body)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("目录")
            .disabled(model.toc.isEmpty)

            Button {
                showSettings = true
            } label: {
                Image(systemName: "textformat.size")
                    .font(.body)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("显示设置")
        }
        .padding(.horizontal, 8)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private var tocSheet: some View {
        NavigationStack {
            Group {
                if model.toc.isEmpty {
                    ContentUnavailableView(
                        "没有目录",
                        systemImage: "list.bullet.rectangle",
                        description: Text("这本书没有提供可跳转的章节结构。")
                    )
                } else {
                    List(model.toc) { entry in
                        Button {
                            model.go(to: entry)
                            showTOC = false
                        } label: {
                            Text(entry.title)
                                .font(.body)
                                .padding(.leading, CGFloat(entry.depth) * 16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showTOC = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func failed(_ message: String) -> some View {
        ContentUnavailableView {
            Label("打不开这本 EPUB", systemImage: "book.closed")
        } description: {
            Text(message)
        } actions: {
            Button("返回") { dismiss() }
        }
    }

    // MARK: - 装配

    private func prepare() async {
        let store = ReaderSessionStore(context: modelContext)
        session = store

        let loaded = settingsStore.settings(for: fileURL)
        settings = loaded
        brightness.apply(loaded.brightness)
        // 批注的「上次没保存」提示与 EPUB 无关，这里只取一次，避免残留
        notice = store.consumeCrashNotice(for: fileURL)

        await model.open(fileURL: fileURL, session: store, settings: loaded)
    }

    /// 设置改动：写文件级 override、立刻作用到屏幕亮度、并让引擎重排。
    private func binding(fallback: ReaderSettings) -> Binding<ReaderSettings> {
        Binding(
            get: { settings ?? fallback },
            set: { newValue in
                settings = newValue
                settingsStore.setOverride(for: fileURL, settings: newValue)
                brightness.apply(newValue.brightness)
                model.apply(settings: newValue)
            }
        )
    }
}
