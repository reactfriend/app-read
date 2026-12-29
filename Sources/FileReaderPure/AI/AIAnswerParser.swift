import Foundation

/// 解析 AI 服务返回体。放在 Pure 层是为了能拿固定 JSON 断言——
/// 「返回了但内容为空」「返回错误体」这些分支必须在 UI 上有区别人话，不能都变成转圈。
public enum AIAnswerParser {

    private struct Response: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message?
        }
        let choices: [Choice]?
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable { let message: String? }
        let error: Detail?
        let message: String?
    }

    /// 成功体里的正文；空白串按「空回答」处理，返回 nil。
    public static func answer(from data: Data) -> String? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        guard let content = response.choices?.first?.message?.content else { return nil }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 服务商给的人话错误（`{"error":{"message":"…"}}` 或 `{"message":"…"}`），拿不到就 nil。
    public static func serverMessage(from data: Data) -> String? {
        guard let body = try? JSONDecoder().decode(ErrorBody.self, from: data) else { return nil }
        let text = (body.error?.message ?? body.message)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}
