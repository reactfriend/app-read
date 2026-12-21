import Foundation

/// 文档 §4.2 容量与上限、§4.3 回收站保留期。
public enum ImportLimits {

    public static let maxFileSizeBytes: Int64 = 500 * 1024 * 1024
    public static let maxBatchCount = 200
    public static let undoStackDepth = 10
    public static let maxBookmarkOrSearchResults = 300
    public static let maxSpeechCharacters = 200_000
    public static let trashRetentionDays = 30
    /// 根目录最多 30 项（文档 §5）。超了提示归档到文件夹，而不是让文件铺满一屏。
    public static let rootMaxItems = 30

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

    /// 根目录项目数校验（文档 §5：根目录 ≤ 30 项）。
    /// - Parameters:
    ///   - existing: 根目录现有项数（文件 + 文件夹）
    ///   - adding: 本次要新增的项数
    public static func validateRootItems(existing: Int, adding: Int) -> ImportLimitViolation? {
        guard adding > 0, existing + adding > rootMaxItems else { return nil }
        return .rootTooFull(existing: existing, adding: adding, limit: rootMaxItems)
    }

    /// 导入前空间预检（文档 §11.1 的 DiskSpace 声明就靠它兑现）。
    /// - Parameters:
    ///   - required: 本次要写入的总字节数
    ///   - available: `volumeAvailableCapacityForImportantUsage`；读不到时传 0 表示跳过
    public static func validateAvailableSpace(required: Int64, available: Int64) -> ImportLimitViolation? {
        guard required > 0, available > 0, required > available else { return nil }
        return .insufficientSpace(required: required, available: available)
    }
}

public enum ImportLimitViolation: Error, LocalizedError, Equatable, Sendable {
    case fileTooLarge(bytes: Int64, limit: Int64)
    case batchTooLarge(count: Int, limit: Int)
    case insufficientSpace(required: Int64, available: Int64)
    case rootTooFull(existing: Int, adding: Int, limit: Int)

    /// 让 `catch` 后直接展示文案的场景（新建文件夹抛限流）拿到同一句话
    public var errorDescription: String? { message }

    public var message: String {
        switch self {
        case .fileTooLarge(let bytes, let limit):
            let mb = Double(bytes) / 1024 / 1024
            let limitMB = Int(limit / 1024 / 1024)
            return String(format: "文件 %.1f MB，超过单文件 %d MB 上限", mb, limitMB)
        case .batchTooLarge(let count, let limit):
            return "本次 \(count) 项，超过单次 \(limit) 项上限"
        case .insufficientSpace(let required, let available):
            let needMB = Double(required) / 1024 / 1024
            let freeMB = Double(available) / 1024 / 1024
            return String(format: "本次需要 %.1f MB，可用空间只剩 %.1f MB", needMB, freeMB)
        case .rootTooFull(let existing, let adding, let limit):
            let room = max(0, limit - existing)
            return "根目录最多 \(limit) 项，现在已有 \(existing) 项，本次要加 \(adding) 项（还能放 \(room) 项）。请先新建文件夹把文件归档"
        }
    }
}