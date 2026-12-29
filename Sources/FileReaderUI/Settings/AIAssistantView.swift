#if !os(macOS)
import SwiftUI
import FileReaderCore

/// 设置 →「问 AI」（T7）。
///
/// 这一页是整个 App 唯一能打开出网开关的地方，所以规则写死在这儿：
/// - 开关默认关；
/// - 打开开关不会立刻生效，必须先过一整页授权说明（`AIConsentView`）并点「同意并开启」；
/// - 关掉开关即回到「不会有任何出网请求」，密钥可一并清除；
/// - 页面只显示「还差什么」，不预设服务商。
struct AIAssistantView: View {

    @Environment(SettingsStore.self) private var store

    @State private var showConsent = false
    @State private var keyDraft = ""
    @State private var keySaved = false
    @State private var notice: String?

    private var config: AIAssistantConfig { store.aiConfig }

    var body: some View {
        Form {
            Section {
                Toggle("启用问 AI", isOn: Binding(
                    get: { config.isEnabled },
                    set: { wantsOn in
                        if wantsOn {
                            // 先弹授权，同意了才真的开
                            showConsent = true
                        } else {
                            store.updateAI(AIAssistantConfig(
                                endpoint: config.endpoint,
                                model: config.model,
                                isEnabled: false,
                                consentVersion: config.consentVersion
                            ))
                        }
                    }
                ))
                .accessibilityIdentifier("ai.enableToggle")

                Text(config.problem ?? "已就绪：可以长按选中一句，再点「问 AI」")
                    .font(.footnote)
                    .foregroundStyle(config.isReady ? Color.green : Color.secondary)
            } header: {
                Text("开关")
            } footer: {
                Text("默认关闭。关闭状态下不会有任何网络请求，也不会有这个入口。")
            }

            Section("会发出去的内容") {
                Text(AIAskPrompt.privacySummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                TextField("https://api.openai.com/v1", text: Binding(
                    get: { config.endpoint },
                    set: { value in
                        var next = config
                        next.endpoint = value
                        store.updateAI(next)
                    }
                ))
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("ai.endpoint")

                TextField("模型名，例如 gpt-4o-mini", text: Binding(
                    get: { config.model },
                    set: { value in
                        var next = config
                        next.model = value
                        store.updateAI(next)
                    }
                ))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("ai.model")

                HStack {
                    SecureField(keySaved ? "密钥已存在钥匙串" : "密钥（只存钥匙串）", text: $keyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("ai.key")
                    Button("保存") { saveKey() }
                        .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Button("清除密钥", role: .destructive) {
                    AIKeychain.delete()
                    keyDraft = ""
                    keySaved = false
                    notice = "已清除密钥"
                }
                .disabled(!keySaved)
            } header: {
                Text("服务")
            } footer: {
                Text("地址只接受 https。密钥存系统钥匙串，不写进设置文件、不进日志。")
            }
        }
        .navigationTitle("问 AI")
        .navigationBarTitleDisplayMode(.inline)
        .task { keySaved = AIKeychain.load() != nil }
        .notice($notice)
        .fullScreenCover(isPresented: $showConsent) {
            AIConsentView(
                onAgree: {
                    var next = config
                    next.isEnabled = true
                    next.consentVersion = AIAssistantConfig.currentConsentVersion
                    store.updateAI(next)
                    showConsent = false
                },
                onCancel: { showConsent = false }
            )
        }
    }

    private func saveKey() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if AIKeychain.save(key) {
            keyDraft = ""
            keySaved = true
            notice = "密钥已存进钥匙串"
        } else {
            notice = "存钥匙串失败，换个设备或稍后再试"
        }
    }
}

/// 授权页：整页打开（不做底部伸缩卡），把「会发什么」逐条写清，按钮才生效。
struct AIConsentView: View {

    let onAgree: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Spacing.l) {
                    Text("开启后，只有你每次点「问 AI」并确认，才会真的发出去。")
                        .font(Tokens.textStyle(.body))

                    Text(AIAskPrompt.privacySummary)
                        .font(Tokens.textStyle(.callout))
                        .foregroundStyle(Tokens.UI.secondaryLabel)

                    Divider()

                    VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                        bullet("发去哪：只发给你在设置里填的那个地址，不经过我们的服务器（我们没有服务器）。")
                        bullet("存不存：正文与回答都不落盘，关掉面板就没了。")
                        bullet("随时可退：设置里关掉开关，之后不会再有这个入口，也不会有任何请求。")
                    }

                    Text("这段话来自《技术选型与竞品对照》§六 T7 的隐私前提：默认关闭 + 显式授权。")
                        .font(Tokens.textStyle(.caption))
                        .foregroundStyle(Tokens.UI.tertiaryLabel)
                }
                .padding(Tokens.Spacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: Tokens.Spacing.s) {
                    Button {
                        onAgree()
                    } label: {
                        Text("同意并开启")
                            .frame(maxWidth: .infinity, minHeight: Tokens.minHitTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("ai.consentAgree")

                    Button("取消") { onCancel() }
                        .frame(maxWidth: .infinity, minHeight: Tokens.minHitTarget)
                }
                .padding(.horizontal, Tokens.Spacing.l)
                .padding(.bottom, Tokens.Spacing.s)
                .background(.bar)
            }
            .navigationTitle("开启问 AI？")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                }
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: Tokens.Spacing.s) {
            Text("·").font(Tokens.textStyle(.body))
            Text(text)
                .font(Tokens.textStyle(.callout))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
#endif
