import SwiftUI
import ReadiumShared
import ReadiumNavigator
import FileReaderCore
import FileReaderPure
import FileReaderUI

/// EPUB 阅读页（文档 §9 + 需求：与 PDF 一致的沉浸阅读）。
///
/// Readium 正文 + **底部**工具条（返回 / 字号 / 目录）+ 顶部进度条。
/// 工具条默认展开，点正文收起、再点展开；收起时连状态栏一起收，正文铺满整屏。
///
/// 为什么点击区放在中间一条竖带：Readium 的翻页点击在左右两侧，覆盖全屏会抢掉翻页；
/// 中间这条既能让「点页面」有反应，又不影响两侧翻页。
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
    /// 工具条默认展开：一进来就有「返回」，避免点不中页面时被困在阅读器里
    @State private var showToolbar = true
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
                    .ignoresSafeArea()
                }
            }
        }
        .overlay { tapZone }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.phase == .ready, showToolbar {
                bottomBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .statusBarHidden(!showToolbar)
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
        // 与 PDF 阅读器一致：字号/目录这类会停留一会儿的面板整页打开，不从底部升伸缩卡
        .fullScreenCover(isPresented: $showSettings) {
            if let settings {
                NavigationStack {
                    ScrollView {
                        ReaderSettingsPanel(
                            settings: binding(fallback: settings),
                            showsFontFamily: true,
                            formatNote: "EPUB 为流式排版：字号、字体、页边距与主题都会即时重排。"
                        )
                        .padding(20)
                    }
                    .navigationTitle("字号与版式")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showSettings = false }
                        }
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showTOC) {
            tocSheet
        }
    }

    // MARK: - 点击切换工具条

    /// 中间 44% 宽的竖带：点一下切换工具条。两侧留给 Readium 翻页。
    @ViewBuilder
    private var tapZone: some View {
        if model.phase == .ready {
            GeometryReader { proxy in
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: proxy.size.width * 0.44)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showToolbar.toggle()
                        }
                    }
                    .accessibilityLabel("显示或隐藏工具条")
                    .accessibilityAddTraits(.isButton)
            }
        }
    }

    // MARK: - 底部工具条

    private var bottomBar: some View {
        VStack(spacing: 0) {
            // 进度：流式排版的页码没有意义，用百分比 + 细进度条
            VStack(spacing: Tokens.Spacing.xxs) {
                ProgressView(value: min(max(model.progression, 0), 1))
                    .tint(Tokens.UI.tint)
                Text("已读 \(Int((model.progression * 100).rounded()))%")
                    .font(Tokens.textStyle(.caption2))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
                    .monospacedDigit()
            }
            .padding(.horizontal, Tokens.Spacing.l)
            .padding(.top, Tokens.Spacing.s)

            HStack(spacing: Tokens.Spacing.xxs) {
                chromeButton("返回", systemImage: "chevron.left") { dismiss() }
                chromeButton("字号大小", systemImage: "textformat.size") { showSettings = true }
                chromeButton("目录", systemImage: "list.bullet") { showTOC = true }
                    .disabled(model.toc.isEmpty)
                Spacer(minLength: 0)
                Text(model.title.isEmpty ? fileURL.lastPathComponent : model.title)
                    .font(Tokens.textStyle(.caption))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
                    .lineLimit(1)
            }
            .padding(.horizontal, Tokens.Spacing.s)
            .frame(height: Tokens.toolbarHeight)
        }
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    private func chromeButton(
        _ label: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(Tokens.textStyle(.body))
                .foregroundStyle(Tokens.UI.label)
                .frame(width: Tokens.minHitTarget, height: Tokens.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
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
