import Foundation
import SwiftData

/// 文档 §6.3：旁挂「待同步标记」。
///
/// 只记录「有没有没存的东西」，**不存批注几何与正文**，因此不承诺恢复修改内容。
/// 退出时由 UI 弹「保存并退出 / 丢弃 / 取消」三选；崩溃重进只提示已丢弃。
@Model
public final class PendingAnnotationSync {

    /// 相对文件库根（Documents）的路径，如 `报告/年报.pdf`。
    ///
    /// 用路径而不是 UUID：文件被重命名 / 移动后，路径是唯一能和回收站、最近阅读对上账的键。
    @Attribute(.unique) public var relativePath: String
    public var hasUnsavedChanges: Bool
    public var pendingCount: Int
    public var addedCount: Int
    public var updatedCount: Int
    public var deletedCount: Int
    public var lastEditedAt: Date

    public init(
        relativePath: String,
        hasUnsavedChanges: Bool = false,
        pendingCount: Int = 0,
        addedCount: Int = 0,
        updatedCount: Int = 0,
        deletedCount: Int = 0,
        lastEditedAt: Date = Date()
    ) {
        self.relativePath = relativePath
        self.hasUnsavedChanges = hasUnsavedChanges
        self.pendingCount = pendingCount
        self.addedCount = addedCount
        self.updatedCount = updatedCount
        self.deletedCount = deletedCount
        self.lastEditedAt = lastEditedAt
    }
}

public extension PendingAnnotationSync {

    /// 退出确认文案用：如「新增 2 · 修改 1 · 删除 1」。
    var summary: String {
        var parts: [String] = []
        if addedCount > 0 { parts.append("新增 \(addedCount)") }
        if updatedCount > 0 { parts.append("修改 \(updatedCount)") }
        if deletedCount > 0 { parts.append("删除 \(deletedCount)") }
        return parts.isEmpty ? "无改动" : parts.joined(separator: " · ")
    }

    /// 退出弹窗标题：文档 §6.3 阶段二第 4 条。
    var exitDialogTitle: String {
        "有 \(pendingCount) 处批注修改尚未保存到文件"
    }

    /// 记录一次改动。三类计数只增不减，直到保存或丢弃。
    func recordEdit(added: Int = 0, updated: Int = 0, deleted: Int = 0, at date: Date = Date()) {
        addedCount += max(0, added)
        updatedCount += max(0, updated)
        deletedCount += max(0, deleted)
        pendingCount = addedCount + updatedCount + deletedCount
        hasUnsavedChanges = pendingCount > 0
        lastEditedAt = date
    }

    /// 写回成功后调用。
    func markSaved() {
        hasUnsavedChanges = false
        pendingCount = 0
        addedCount = 0
        updatedCount = 0
        deletedCount = 0
    }

    /// 用户明确丢弃或崩溃后清理时调用。
    func markDiscarded() {
        markSaved()
    }
}

/// 崩溃恢复提示的判定：标记仍为 true 时，只提示「已丢弃」，不提供恢复入口。
public enum PendingAnnotationRecovery {

    public enum Outcome: Equatable, Sendable {
        case none
        case discardedByCrash(count: Int)
    }

    /// - Parameter record: 打开文件时读到的旁挂记录
    /// - Returns: 需要展示的提示类型
    public static func outcome(for record: PendingAnnotationSync?) -> Outcome {
        guard let record, record.hasUnsavedChanges else { return .none }
        let count = record.pendingCount
        record.markDiscarded()
        return .discardedByCrash(count: count)
    }

    public static func message(for outcome: Outcome) -> String? {
        switch outcome {
        case .none:
            return nil
        case .discardedByCrash:
            return "上次有批注修改未保存，已丢弃"
        }
    }
}