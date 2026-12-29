import Foundation

/// 一次「问 AI」要发出去的东西 —— 拼装放在 Pure 层，是为了能逐字断言
/// 「到底发走了哪些字」，不靠读代码想象（T7 的验收要求：隐私说明与实际请求体一致）。
///
/// 只发三样：书名（文件名）+ 用户划出的那段 + 用户提的问题。
/// 整本正文、阅读进度、批注都不在 payload 里。
public enum AIAskPrompt {

    /// 选中文本的默认预算。超出就截断并留下显式标记，不静默丢字。
    public static let defaultSelectionBudget = 1200

    /// 截断标记：让用户与模型都看得出这里少了内容。
    public static let truncationMarker = "……（以下内容超出长度，已截断）"

    /// 用户没写问题时用的默认问法。
    public static let defaultQuestion = "这段话是什么意思？"

    // MARK: - 三段输入

    /// 书名只取文件名主干，附扩展名，便于模型判断体裁。
    public static func bookTitle(forFileNamed name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func question(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultQuestion : trimmed
    }

    /// 选中文本：先去首尾空白，再按**字符**（不是 UTF-16 单元）预算截断，
    /// 不会把代理对劈成两半。
    public static func selection(_ raw: String, budget: Int = defaultSelectionBudget) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard budget > 0, trimmed.count > budget else { return trimmed }
        return String(trimmed.prefix(budget)) + truncationMarker
    }

    // MARK: - 拼装

    /// 真正放进 `content` 的那段话。格式固定，测试按整段比对。
    public static func prompt(
        bookTitle: String,
        selection: String,
        question: String,
        budget: Int = defaultSelectionBudget
    ) -> String {
        let title = Self.bookTitle(forFileNamed: bookTitle)
        let excerpt = Self.selection(selection, budget: budget)
        let ask = Self.question(question)
        var lines: [String] = []
        if !title.isEmpty {
            lines.append("我在读《\(title)》。")
        }
        lines.append("下面是我划出的一段文字：")
        lines.append("「\(excerpt)」")
        lines.append("我的问题是：\(ask)")
        return lines.joined(separator: "\n")
    }

    /// 授权页上给用户看的那句话：与上面 payload 一一对应，不写「可能会用于改进服务」这类含糊话。
    public static var privacySummary: String {
        """
        只会发送三样东西：
        · 文件名（不含完整路径）
        · 你划出的那段文字（超过 \(defaultSelectionBudget) 字会截断并标注）
        · 你提的问题

        整本书的正文、阅读进度、批注、书签都不会发出去。每次发送前，面板上会再显示一遍这次要发的字。
        """
    }

    /// 面板上的版本：带具体字数，用户能一眼核对「就是这么多」。
    public static func privacySummary(selectionCharacterCount: Int) -> String {
        """
        这一次只会发送三样东西：
        · 文件名（不含完整路径）
        · 你划出的这 \(selectionCharacterCount) 个字（超过 \(defaultSelectionBudget) 字会截断并标注）
        · 你提的问题

        整本书的正文、阅读进度、批注、书签都不会发出去。
        """
    }
}

/// OpenAI 兼容的 chat/completions 请求体。字段只留必要的三个层级，服务商差异交给地址与模型名。
public struct AIChatRequest: Encodable, Sendable {

    public struct Message: Encodable, Sendable {
        public let role: String
        public let content: String

        public init(role: String, content: String) {
            self.role = role
            self.content = content
        }
    }

    public let model: String
    public let messages: [Message]

    public init(model: String, prompt: String) {
        self.model = model
        self.messages = [Message(role: "user", content: prompt)]
    }

    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }
}
