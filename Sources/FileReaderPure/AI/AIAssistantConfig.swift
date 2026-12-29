import Foundation

/// 「问 AI」的本地配置（T7）。
///
/// 这个特性是**唯一会把正文送出设备**的入口，所以三件事必须是硬条件：
/// 1. 默认关闭（`isEnabled == false`）；
/// 2. 必须用户显式同意过（`consentVersion >= 当前版本`）；
/// 3. 必须填了可用的 https 地址——三者缺一，`isReady` 为 false，UI 不给发送入口。
///
/// 只存配置，不存任何正文与回答；密钥不进这里（走钥匙串）。
public struct AIAssistantConfig: Codable, Equatable, Sendable {

    /// 授权文案改一次就 +1：老授权自动失效，用户得重新看一眼再同意。
    public static let currentConsentVersion = 1

    /// 服务根地址，如 `https://api.openai.com/v1`；空串表示没配。
    public var endpoint: String
    /// 模型名，随服务商而定，空串表示没配。
    public var model: String
    public var isEnabled: Bool
    /// 用户同意过的授权版本，0 表示从未同意。
    public var consentVersion: Int

    public init(
        endpoint: String = "",
        model: String = "",
        isEnabled: Bool = false,
        consentVersion: Int = 0
    ) {
        self.endpoint = endpoint
        self.model = model
        self.isEnabled = isEnabled
        self.consentVersion = consentVersion
    }

    // MARK: - 门禁

    /// 开关打开 **且** 授权没过期。开关关掉时哪怕以前同意过也不算数。
    public var hasConsent: Bool {
        isEnabled && consentVersion >= Self.currentConsentVersion
    }

    public var isEndpointUsable: Bool {
        Self.chatCompletionsURL(for: endpoint) != nil
    }

    /// 唯一判断「现在能不能发请求」的口子。UI 只认它，不各自拼条件。
    public var isReady: Bool {
        hasConsent && isEndpointUsable && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 设置页 / 面板上那句人话，说清差什么。就绪时返回 nil。
    public var problem: String? {
        guard isEnabled else { return "「问 AI」已关闭" }
        guard hasConsent else { return "需要先看完说明并同意，才能开启" }
        if endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "还没填服务地址"
        }
        guard isEndpointUsable else {
            return "地址要填完整的 https 网址，例如 https://api.openai.com/v1"
        }
        if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "还没填模型名"
        }
        return nil
    }

    // MARK: - 地址

    /// 把用户填的根地址折成 `…/chat/completions`。
    ///
    /// 只接受 https：正文是要出网的，明文 http 直接判无效，不做「先放行再提醒」。
    /// 已经带 `/chat/completions` 的地址原样保留，避免拼成 `…/chat/completions/chat/completions`。
    public static func chatCompletionsURL(for raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty, let url = URL(string: text) else { return nil }
        guard url.scheme?.lowercased() == "https" else { return nil }
        guard let host = url.host, !host.isEmpty else { return nil }
        if text.hasSuffix("/chat/completions") { return url }
        return url.appendingPathComponent("chat/completions")
    }
}
