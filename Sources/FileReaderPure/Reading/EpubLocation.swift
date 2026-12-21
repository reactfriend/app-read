import Foundation

/// EPUB 续读位置（文档 §5 续读、§9 EPUB）。
///
/// Readium 用 `Locator` 表示「读到哪个资源、资源内读到几成」，
/// 这里只做两件不依赖 Readium 的事：**保存前校验**、**读回时收敛**。
/// 真正的 `Locator` 编解码留在 iOS 侧——纯逻辑层不该 import Readium，否则 Windows 上无法实测。
///
/// 存两份信息是有意的：
/// - `locatorJSON`：精确位置（章节 href + 资源内进度），能回到同一段话；
/// - `totalProgression`：整本书的进度（0…1），JSON 坏了或被引擎换实现时仍能按比例回去。
public struct EpubLocation: Equatable, Sendable {

    /// Locator JSON 的体积上限。正常一条不到 1KB，留 8KB 是防脏数据把记录撑爆。
    public static let maxLocatorJSONBytes = 8 * 1024

    /// Readium `Locator` 的 JSON；nil 表示只有比例、没有精确位置。
    public let locatorJSON: String?
    /// 整本书进度，0…1，已收敛。
    public let totalProgression: Double

    /// 两份信息都不可用时返回 nil——没有可恢复的位置，调用方应从头打开。
    public init?(locatorJSON: String?, totalProgression: Double?) {
        let cleaned = EpubLocation.sanitizedJSON(locatorJSON)
        let progression = EpubLocation.clampedProgression(totalProgression)
        guard cleaned != nil || progression != nil else { return nil }
        self.locatorJSON = cleaned
        self.totalProgression = progression ?? 0
    }

    /// 只有比例、没有精确位置（引擎换实现后的兜底）。
    public init(totalProgression: Double) {
        self.locatorJSON = nil
        self.totalProgression = EpubLocation.clampedProgression(totalProgression) ?? 0
    }

    /// 刚打开、还没翻过：有位置但停在开头。
    public var isAtStart: Bool {
        totalProgression <= 0.0001
    }

    /// 「42%」。四舍五入到整数，和「最近阅读」的百分比口径一致。
    public var percentText: String {
        "\(Int((totalProgression * 100).rounded()))%"
    }

    // MARK: - 规范化

    /// 0…1；NaN、无穷、缺失都当「没有值」。
    public static func clampedProgression(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(max(value, 0), 1)
    }

    /// 只接受「能解析成 JSON 对象、且带非空 href」的串。
    /// 别的东西（旧版本格式、被截断的串、HTML）一律当没有，宁可退回比例也不要拿坏数据去调引擎。
    public static func sanitizedJSON(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxLocatorJSONBytes else { return nil }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        guard let href = object["href"] as? String, !href.trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        return trimmed
    }
}
