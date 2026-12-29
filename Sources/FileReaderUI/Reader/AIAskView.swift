#if !os(macOS)
import SwiftUI
import FileReaderCore

/// 「问 AI」面板（T7）：整页打开，不做底部伸缩卡。
///
/// 三次确认才算真的发出去：
/// 1. 设置里开关打开且过了授权（`AIAssistantConfig.isReady`）；
/// 2. 这里先让用户看到**这次要发的原文**（就是 `prompt` 拼出来的那段，逐字一致）；
/// 3. 点「发送」才出网。
///
/// 失败不转圈：网络、密钥、限流、空回答各自有话说，并且能就地重试。
struct AIAskView: View {

    let fileName: String
    let selection: String
    /// 由调用方把当前配置传进来：整页 cover 里不依赖 environment 注入，少一层「注入没生效」的可能。
    let config: AIAssistantConfig

    @Environment(\.dismiss) private var dismiss

    @State private var question = ""
    @State private var phase: Phase = .idle
    @State private var showsPayload = false
    @State private var assistant = AIAssistant()

    private enum Phase: Equatable {
        case idle
        case sending
        case failed(String)
        case answered(String)
    }

    /// 这次要发出去的那段话——面板上显示的和真正发的是同一个值。
    private var prompt: String {
        AIAskPrompt.prompt(bookTitle: fileName, selection: selection, question: question)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Spacing.l) {
                    excerpt
                    questionField
                    payloadDisclosure
                    result
                }
                .padding(Tokens.Spacing.l)
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .navigationTitle("问 AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    // MARK: - 选区

    private var excerpt: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            Text("已选中 \(selection.count) 字")
                .font(Tokens.textStyle(.caption))
                .foregroundStyle(Tokens.UI.secondaryLabel)
            Text(AIAskPrompt.selection(selection))
                .font(Tokens.textStyle(.callout))
                .foregroundStyle(Tokens.UI.label)
                .padding(Tokens.Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("ai.excerpt")
        }
    }

    private var questionField: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            Text("问什么")
                .font(Tokens.textStyle(.subheadline))
                .foregroundStyle(Tokens.UI.secondaryLabel)
            TextField(AIAskPrompt.defaultQuestion, text: $question, axis: .vertical)
                .font(Tokens.textStyle(.body))
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("ai.question")
        }
    }

    // MARK: - 发什么（可展开核对）

    private var payloadDisclosure: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { showsPayload.toggle() }
            } label: {
                HStack(spacing: Tokens.Spacing.xs) {
                    Image(systemName: showsPayload ? "chevron.down" : "chevron.right")
                        .font(Tokens.textStyle(.caption))
                    Text(showsPayload ? "收起这次要发的内容" : "查看这次要发的内容")
                        .font(Tokens.textStyle(.footnote))
                }
                .frame(minHeight: Tokens.minHitTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ai.togglePayload")

            if showsPayload {
                Text(prompt)
                    .font(Tokens.textStyle(.footnote))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
                    .padding(Tokens.Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("ai.payload")
            }
        }
    }

    // MARK: - 结果

    @ViewBuilder
    private var result: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .sending:
            HStack(spacing: Tokens.Spacing.s) {
                ProgressView()
                Text("正在等回答…")
                    .font(Tokens.textStyle(.callout))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(Tokens.textStyle(.callout))
                    .foregroundStyle(.red)
                Button("重试") { send() }
                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitTarget)
            }
        case .answered(let text):
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                Text("回答")
                    .font(Tokens.textStyle(.subheadline))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
                Text(text)
                    .font(Tokens.textStyle(.body))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("ai.answer")
            }
        }
    }

    // MARK: - 底部

    private var bottomBar: some View {
        VStack(spacing: Tokens.Spacing.s) {
            Button {
                send()
            } label: {
                Text(phase == .sending ? "发送中…" : "发送")
                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitTarget)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!config.isReady || phase == .sending)
            .accessibilityIdentifier("ai.send")

            if let problem = config.problem {
                Text(problem)
                    .font(Tokens.textStyle(.caption))
                    .foregroundStyle(Tokens.UI.secondaryLabel)
            } else {
                Text("只发上面这段和你写的问题，不发整本书")
                    .font(Tokens.textStyle(.caption))
                    .foregroundStyle(Tokens.UI.tertiaryLabel)
            }
        }
        .padding(.horizontal, Tokens.Spacing.l)
        .padding(.vertical, Tokens.Spacing.s)
        .background(.bar)
    }

    // MARK: - 发送

    private func send() {
        guard config.isReady else {
            phase = .failed(config.problem ?? "「问 AI」还没配好")
            return
        }
        phase = .sending
        let outgoing = prompt
        let current = config
        let key = AIKeychain.load() ?? ""
        Task {
            do {
                let answer = try await assistant.ask(prompt: outgoing, config: current, apiKey: key)
                phase = .answered(answer)
            } catch let error as AIError {
                phase = .failed(error.message)
            } catch {
                phase = .failed("请求失败：\(error.localizedDescription)")
            }
        }
    }
}
#endif

