import Foundation

/// 统一的阅读位置锚点（`docs/技术选型与竞品对照.md` T1）。
///
/// 今天四种功能各有一套位置：TXT 存页码、EPUB 存 Readium Locator、PDF 存页码，
/// 于是「书签 / 高亮 / 续读 / 最近阅读」都要按格式写一遍。
/// 这里把它们收敛成一种结构：**引擎 + 载荷 + 整本进度 + 上下文**。
///
/// 三个设计约束：
/// 1. **不 import Readium**：EPUB 的 Locator 只当 JSON 串带着走，
///    真正的编解码留在 iOS 侧，纯逻辑层才能在 Windows 上单测（同 `EpubLocation` 的理由）。
/// 2. **载荷可以是空的**：空表示「只知道整本进度、不知道精确位置」。
///    旧记录迁移过来、或 JSON 被判定为脏数据时，宁可退回比例也不要拿坏数据去调引擎。
/// 3. **永远带着 `progression`**：载荷失效时它是不丢位置的最后一根绳。
public struct ReadingAnchor: Equatable, Sendable, Codable {

    public enum Engine: String, Sendable, Codable {
        /// TXT 等纯文本：载荷是字符偏移，改字号后按偏移重映射即可回到同一句话。
        case text
        /// PDF：载荷是页码 + 总页数（PDF 版面固定，页码就是稳定锚点）。
        case pdf
        /// EPUB：载荷是 Readium `Locator` 的 JSON。
        case epub
    }

    /// 载荷体积上限。EPUB 的 Locator 正常不到 1KB，留 8KB 是防脏数据。
    public static let maxPayloadBytes = EpubLocation.maxLocatorJSONBytes
    /// 上下文最多保留多少个字。
    public static let maxContextLength = 64
    /// 编码成 JSON 后的上限（写进 SwiftData 字段前先卡住）。
    public static let maxJSONBytes = 16 * 1024

    public let engine: Engine
    /// 引擎私有载荷；空串表示只有比例。
    public let payload: String
    /// 整本进度 0…1。
    public let progression: Double
    /// 锚点附近的一小段文字，内容重排版后用来重新定位；没有就是 nil。
    public let context: String?

    // MARK: - 构造

    /// 唯一入口：所有工厂方法都走这里，保证载荷与引擎一定匹配。
    public init?(engine: Engine, payload: String, progression: Double?, context: String? = nil) {
        let trimmedPayload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedPayload.utf8.count <= Self.maxPayloadBytes else { return nil }
        guard trimmedPayload.isEmpty || Self.isPayload(trimmedPayload, validFor: engine) else { return nil }

        self.engine = engine
        self.payload = trimmedPayload
        self.progression = EpubLocation.clampedProgression(progression) ?? 0
        self.context = Self.sanitizedContext(context)
    }

    /// 文本：字符偏移（整篇 UTF-16 下标，和 `TextPaginator` 的 `NSRange` 同口径）。
    public static func text(charOffset: Int, progression: Double?, context: String? = nil) -> ReadingAnchor? {
        guard charOffset >= 0 else { return nil }
        return ReadingAnchor(engine: .text, payload: "c:\(charOffset)", progression: progression, context: context)
    }

    /// PDF：0 起页码 + 总页数。总页数未知时传 0，此时只有页码、没有比例。
    public static func pdf(page: Int, pageCount: Int, context: String? = nil) -> ReadingAnchor? {
        guard page >= 0, pageCount >= 0 else { return nil }
        let total = max(pageCount, page + 1)
        let progression: Double? = pageCount > 0 ? Double(page + 1) / Double(total) : nil
        return ReadingAnchor(
            engine: .pdf,
            payload: "p:\(page):\(total)",
            progression: progression,
            context: context
        )
    }

    /// EPUB：Locator JSON 是脏数据时自动降级成「只有比例」，不整条丢弃。
    public static func epub(locatorJSON: String?, totalProgression: Double?) -> ReadingAnchor? {
        let cleaned = EpubLocation.sanitizedJSON(locatorJSON) ?? ""
        return ReadingAnchor(
            engine: .epub,
            payload: cleaned,
            progression: totalProgression
        )
    }

    /// 旧记录迁移：只有页码/比例、没有精确载荷时用它。
    public static func legacy(engine: Engine, progression: Double?) -> ReadingAnchor? {
        ReadingAnchor(engine: engine, payload: "", progression: progression)
    }

    /// 由旧的三列（页码 + 总页数）恢复；TXT/PDF 共用。
    public static func legacy(engine: Engine, pageIndex: Int?, pageCount: Int?) -> ReadingAnchor? {
        guard let pageIndex, let pageCount, pageCount > 0, pageIndex >= 0 else {
            return legacy(engine: engine, progression: nil)
        }
        let clamped = min(pageIndex, pageCount - 1)
        return legacy(engine: engine, progression: Double(clamped + 1) / Double(pageCount))
    }

    // MARK: - 读取载荷

    /// 文本字符偏移；载荷为空或格式不符时 nil。
    public var charOffset: Int? {
        guard engine == .text else { return nil }
        return Self.intValue(payload, prefix: "c:")
    }

    /// PDF 0 起页码。
    public var page: Int? {
        guard engine == .pdf else { return nil }
        let parts = payload.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "p", let value = Int(parts[1]), value >= 0 else { return nil }
        return value
    }

    /// PDF 总页数。
    public var pageCount: Int? {
        guard engine == .pdf else { return nil }
        let parts = payload.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "p", let value = Int(parts[2]), value > 0 else { return nil }
        return value
    }

    /// EPUB 的 Locator JSON；只有比例时 nil。
    public var epubLocatorJSON: String? {
        guard engine == .epub, !payload.isEmpty else { return nil }
        return payload
    }

    /// 能不能回到精确位置（而不是只有比例）。
    public var hasPrecisePosition: Bool {
        switch engine {
        case .text: return charOffset != nil
        case .pdf: return page != nil
        case .epub: return epubLocatorJSON != nil
        }
    }

    public var isAtStart: Bool { progression <= 0.0001 }

    public var percentText: String {
        "\(Int((progression * 100).rounded()))%"
    }

    // MARK: - 序列化

    /// 写进 `RecentFile.anchorJSON` 的串；超上限返回 nil，调用方应改存比例。
    public var jsonString: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self), data.count <= Self.maxJSONBytes else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(_ raw: String?) -> ReadingAnchor? {
        guard let raw, raw.utf8.count <= maxJSONBytes, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ReadingAnchor.self, from: data)
    }

    // MARK: - 内部

    /// 各引擎载荷的形状校验。空串在别处放行（表示只有比例）。
    static func isPayload(_ payload: String, validFor engine: Engine) -> Bool {
        switch engine {
        case .text:
            guard let offset = intValue(payload, prefix: "c:") else { return false }
            return offset >= 0
        case .pdf:
            let parts = payload.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, parts[0] == "p",
                  let page = Int(parts[1]), page >= 0,
                  let total = Int(parts[2]), total > 0, page < total else { return false }
            return true
        case .epub:
            return EpubLocation.sanitizedJSON(payload) != nil
        }
    }

    static func intValue(_ payload: String, prefix: String) -> Int? {
        guard payload.hasPrefix(prefix) else { return nil }
        return Int(payload.dropFirst(prefix.count))
    }

    /// 上下文：压掉换行、去首尾空白、截断到上限；空串当没有。
    static func sanitizedContext(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let flattened = raw
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !flattened.isEmpty else { return nil }
        return String(flattened.prefix(maxContextLength))
    }
}
