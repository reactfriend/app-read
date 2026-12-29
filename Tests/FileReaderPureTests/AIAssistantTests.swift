import XCTest
@testable import FileReaderPure

/// T7「问 AI」的纯逻辑验收：门禁（默认关 / 授权 / https）、发出什么、怎么解析回来。
/// 这三块都不出网，所以能在这台没有 Xcode 的机器上真跑。
final class AIAssistantTests: XCTestCase {

    // MARK: - 地址

    func testChatCompletionsURLAppendsPath() {
        let url = AIAssistantConfig.chatCompletionsURL(for: "https://api.openai.com/v1")
        XCTAssertEqual(url?.absoluteString, "https://api.openai.com/v1/chat/completions")
    }

    func testChatCompletionsURLTrimsTrailingSlashes() {
        let url = AIAssistantConfig.chatCompletionsURL(for: "  https://example.com/v1///  ")
        XCTAssertEqual(url?.absoluteString, "https://example.com/v1/chat/completions")
    }

    func testChatCompletionsURLDoesNotDuplicatePath() {
        let url = AIAssistantConfig.chatCompletionsURL(for: "https://example.com/v1/chat/completions")
        XCTAssertEqual(url?.absoluteString, "https://example.com/v1/chat/completions")
    }

    func testChatCompletionsURLRejectsPlainHTTP() {
        XCTAssertNil(AIAssistantConfig.chatCompletionsURL(for: "http://api.example.com/v1"))
    }

    func testChatCompletionsURLRejectsEmptyAndHostless() {
        XCTAssertNil(AIAssistantConfig.chatCompletionsURL(for: ""))
        XCTAssertNil(AIAssistantConfig.chatCompletionsURL(for: "   "))
        XCTAssertNil(AIAssistantConfig.chatCompletionsURL(for: "https://"))
    }

    // MARK: - 门禁

    func testDefaultConfigIsOff() {
        let config = AIAssistantConfig()
        XCTAssertFalse(config.isEnabled)
        XCTAssertFalse(config.hasConsent)
        XCTAssertFalse(config.isReady)
        XCTAssertEqual(config.problem, "「问 AI」已关闭")
    }

    func testEnabledWithoutConsentIsNotReady() {
        let config = AIAssistantConfig(
            endpoint: "https://api.example.com/v1",
            model: "m",
            isEnabled: true,
            consentVersion: 0
        )
        XCTAssertFalse(config.hasConsent)
        XCTAssertFalse(config.isReady)
        XCTAssertEqual(config.problem, "需要先看完说明并同意，才能开启")
    }

    func testStaleConsentVersionIsNotReady() {
        let config = AIAssistantConfig(
            endpoint: "https://api.example.com/v1",
            model: "m",
            isEnabled: true,
            consentVersion: AIAssistantConfig.currentConsentVersion - 1
        )
        XCTAssertFalse(config.hasConsent)
        XCTAssertFalse(config.isReady)
    }

    func testReadyNeedsConsentAndHTTPSAndModel() {
        let ready = AIAssistantConfig(
            endpoint: "https://api.example.com/v1",
            model: "m",
            isEnabled: true,
            consentVersion: AIAssistantConfig.currentConsentVersion
        )
        XCTAssertTrue(ready.isReady)
        XCTAssertNil(ready.problem)
    }

    func testPlainHTTPBlocksReady() {
        let config = AIAssistantConfig(
            endpoint: "http://api.example.com/v1",
            model: "m",
            isEnabled: true,
            consentVersion: AIAssistantConfig.currentConsentVersion
        )
        XCTAssertFalse(config.isReady)
        XCTAssertTrue(config.problem?.contains("https") ?? false)
    }

    func testMissingModelBlocksReady() {
        let config = AIAssistantConfig(
            endpoint: "https://api.example.com/v1",
            model: "   ",
            isEnabled: true,
            consentVersion: AIAssistantConfig.currentConsentVersion
        )
        XCTAssertFalse(config.isReady)
        XCTAssertEqual(config.problem, "还没填模型名")
    }

    // MARK: - 发出什么

    func testSelectionTrimsWhitespace() {
        XCTAssertEqual(AIAskPrompt.selection("  \n一句话。\n "), "一句话。")
    }

    func testSelectionTruncatesWithMarker() {
        let long = String(repeating: "字", count: 10)
        let cut = AIAskPrompt.selection(long, budget: 4)
        XCTAssertEqual(cut, "字字字字" + AIAskPrompt.truncationMarker)
    }

    func testSelectionDoesNotSplitEmoji() {
        let emoji = String(repeating: "👩‍🚀", count: 8)
        let cut = AIAskPrompt.selection(emoji, budget: 5)
        XCTAssertTrue(cut.hasSuffix(AIAskPrompt.truncationMarker))
        let body = cut.replacingOccurrences(of: AIAskPrompt.truncationMarker, with: "")
        // 按字符截断，所以截出来一定是完整的 5 个「人」字形，不会出现半个代理对
        XCTAssertEqual(body.count, 5)
        XCTAssertEqual(Array(body).count, 5)
    }

    func testEmptyQuestionFallsBackToDefault() {
        XCTAssertEqual(AIAskPrompt.question("   "), AIAskPrompt.defaultQuestion)
        XCTAssertEqual(AIAskPrompt.question("这句在说什么"), "这句在说什么")
    }

    func testPromptContainsExactlyThreeParts() {
        let prompt = AIAskPrompt.prompt(
            bookTitle: "示例笔记.txt",
            selection: "这是被划出来的一句。",
            question: "什么意思？"
        )
        XCTAssertEqual(prompt, """
        我在读《示例笔记.txt》。
        下面是我划出的一段文字：
        「这是被划出来的一句。」
        我的问题是：什么意思？
        """)
        // 整本书不在里面：除了那句摘录，没有别的正文
        XCTAssertEqual(prompt.components(separatedBy: "这是被划出来的一句。").count, 2)
    }

    func testPromptRespectsBudget() {
        let long = String(repeating: "长", count: 30)
        let prompt = AIAskPrompt.prompt(bookTitle: "书.txt", selection: long, question: "?", budget: 5)
        XCTAssertTrue(prompt.contains("长" + AIAskPrompt.truncationMarker))
        XCTAssertFalse(prompt.contains(String(repeating: "长", count: 6)))
    }

    func testPrivacySummaryStatesBudgetAndScope() {
        let text = AIAskPrompt.privacySummary
        XCTAssertTrue(text.contains("\(AIAskPrompt.defaultSelectionBudget) 字"))
        XCTAssertTrue(text.contains("文件名"))
        XCTAssertTrue(text.contains("不会发出去"))
        let counted = AIAskPrompt.privacySummary(selectionCharacterCount: 42)
        XCTAssertTrue(counted.contains("42 个字"))
    }

    // MARK: - 请求体

    func testRequestPayloadOnlyCarriesModelAndPrompt() throws {
        let data = try AIChatRequest(model: "m", prompt: "问题正文").encoded()
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(json["model"] as? String, "m")
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0]["role"] as? String, "user")
        XCTAssertEqual(messages[0]["content"] as? String, "问题正文")
        // 只发这两个键，没有文件路径、没有整本书、没有设备信息
        XCTAssertEqual(Set(json.keys), ["model", "messages"])
    }

    // MARK: - 解析回来

    func testParserReadsAnswerAndTrims() {
        let body = #"{"choices":[{"message":{"role":"assistant","content":"  这是回答。\n"}}]}"#
        let answer = AIAnswerParser.answer(from: Data(body.utf8))
        XCTAssertEqual(answer, "这是回答。")
    }

    func testParserTreatsBlankAsEmpty() {
        let body = #"{"choices":[{"message":{"content":"   "}}]}"#
        XCTAssertNil(AIAnswerParser.answer(from: Data(body.utf8)))
        XCTAssertNil(AIAnswerParser.answer(from: Data(#"{"choices":[]}"#.utf8)))
        XCTAssertNil(AIAnswerParser.answer(from: Data("not json".utf8)))
    }

    func testParserReadsServerErrorMessage() {
        let body = #"{"error":{"message":"invalid api key"}}"#
        XCTAssertEqual(AIAnswerParser.serverMessage(from: Data(body.utf8)), "invalid api key")
        let top = #"{"message":"quota exceeded"}"#
        XCTAssertEqual(AIAnswerParser.serverMessage(from: Data(top.utf8)), "quota exceeded")
        XCTAssertNil(AIAnswerParser.serverMessage(from: Data("<html>500</html>".utf8)))
    }
}
