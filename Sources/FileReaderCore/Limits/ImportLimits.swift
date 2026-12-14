import Foundation

/// 文档 §4.2 容量与上限、§4.3 回收站保留期。
public enum ImportLimits {

    public static let maxFileSizeBytes: Int64 = 500 * 1024 * 1024
    public static let maxBatchCount = 200
    public static let undoStackDepth = 10
    public static let maxBookmarkOrSearchResults = 300
    public static let maxSpeechCharacters = 200_000
    public static let trashRetentionDays = 30

    /// 单文件体积校验。超限返回具体原因，供 UI 直接展示。
    public static func validateFileSize(_ bytes: Int64) -> ImportLimitViolation? {
        guard bytes > maxFileSizeBytes else { return nil }
        return .fileTooLarge(bytes: bytes, limit: maxFileSizeBytes)
    }

    /// 批量导入数量校验。
    public static func validateBatchCount(_ count: Int) -> ImportLimitViolation? {
        guard count > maxBatchCount else { return nil }
        return .batchTooLarge(count: count, limit: maxBatchCount)
    }

    /// 回收站过期判定：超过 30 天即可惰性清理。
    public static func isExpired(deletedAt: Date, now: Date = Date()) -> Bool {
        guard let deadline = Calendar(identifier: .gregorian).date(
            byAdding: .day,
            value: trashRetentionDays,
            to: deletedAt
        ) else { return false }
        return now >= deadline
    }
}

public enum ImportLimitViolation: Error, Equatable, Sendable {
    case fileTooLarge(bytes: Int64, limit: Int64)
    case batchTooLarge(count: Int, limit: Int)

    public var message: String {
        switch self {
        case .fileTooLarge(let bytes, let limit):
            let mb = Double(bytes) / 1024 / 1024
            let limitMB = Int(limit / 1024 / 1024)
            return String(format: "文件 %.1f MB，超过单文件 %d MB 上限", mb, limitMB)
        case .batchTooLarge(let count, let limit):
            return "本次 \(count) 项，超过单次 \(limit) 项上限"
        }
    }
}