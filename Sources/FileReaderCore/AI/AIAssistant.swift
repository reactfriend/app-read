import Foundation
import FileReaderPure
#if canImport(Security)
import Security
#endif

/// 「问 AI」的失败态。每一种都给一句用户能看懂的话，不允许出现「一直在转圈」。
public enum AIError: Error, Equatable {

    /// 开关没开 / 没授权 / 地址或模型没填——调用方本不该走到请求，但兜一层。
    case notConfigured(String)
    /// 401 / 403：密钥无效或没权限。
    case unauthorized
    /// 429：被限流。
    case rateLimited
    /// 网络层失败（无网络、超时、DNS 等）。
    case network(String)
    /// 服务端错误，带上它自己给的话。
    case server(String)
    /// 200 但正文是空的。
    case emptyAnswer

    public var message: String {
        switch self {
        case .notConfigured(let reason):
            return reason
        case .unauthorized:
            return "密钥没通过校验（401），检查设置里的密钥是否填对"
        case .rateLimited:
            return "请求太频繁被限流（429），稍后再试"
        case .network(let detail):
            return detail
        case .server(let detail):
            return "服务端出错：\(detail)"
        case .emptyAnswer:
            return "服务返回了空内容，再试一次或换个问法"
        }
    }
}

/// 密钥只进钥匙串，不进 UserDefaults、不进配置 JSON、不进日志。
public enum AIKeychain {

    #if canImport(Security)
    private static let service = "local.filereader.ai"
    private static let account = "api-key"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    @discardableResult
    public static func save(_ key: String) -> Bool {
        delete()
        guard !key.isEmpty else { return true }
        var query = baseQuery
        query[kSecValueData as String] = Data(key.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    public static func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty
        else { return nil }
        return key
    }

    public static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
    #else
    public static func save(_ key: String) -> Bool { false }
    public static func load() -> String? { nil }
    public static func delete() {}
    #endif
}

/// 真正出网的那一层。约束写在类型上：
/// - 只有 `AIAssistantConfig.isReady` 为真才会发；
/// - 只发 `AIAskPrompt.prompt(...)` 拼出来的那一段（调用方负责拼）；
/// - 不重试、不缓存、不落盘正文。
///
/// 用 `struct` 而不是 `class`：视图里从 MainActor 调 `await ask(...)` 时，
/// 无可变状态的 Sendable 值类型不会触发「把 main actor 隔离的引用送出去」的并发报错（Swift 6）。
public struct AIAssistant: Sendable {

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// 发一次问句，返回正文。失败抛 `AIError`，由 UI 换成提示。
    public func ask(
        prompt: String,
        config: AIAssistantConfig,
        apiKey: String
    ) async throws -> String {
        guard config.isReady, let url = AIAssistantConfig.chatCompletionsURL(for: config.endpoint) else {
            throw AIError.notConfigured(config.problem ?? "「问 AI」还没配好")
        }

        let body: Data
        do {
            body = try AIChatRequest(
                model: config.model.trimmingCharacters(in: .whitespacesAndNewlines),
                prompt: prompt
            ).encoded()
        } catch {
            throw AIError.notConfigured("问题内容编码失败，换个说法再试")
        }

        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = body

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw AIError.network(Self.networkMessage(error))
        } catch {
            throw AIError.network("请求失败：\(error.localizedDescription)")
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200...299:
            guard let answer = AIAnswerParser.answer(from: data) else { throw AIError.emptyAnswer }
            return answer
        case 401, 403:
            throw AIError.unauthorized
        case 429:
            throw AIError.rateLimited
        default:
            let detail = AIAnswerParser.serverMessage(from: data) ?? "HTTP \(status)"
            throw AIError.server(detail)
        }
    }

    private static func networkMessage(_ error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet:
            return "设备没有网络，连上再试"
        case .timedOut:
            return "请求超时（30 秒），服务器没响应"
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return "连不上这个地址，检查服务地址是否写对"
        case .appTransportSecurityRequiresSecureConnection:
            return "系统拦截了非 https 请求，地址要改成 https"
        default:
            return "网络出错：\(error.localizedDescription)"
        }
    }
}
