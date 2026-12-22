import Foundation
import FileReaderPure

#if canImport(ReadiumZIPFoundation)
import ReadiumZIPFoundation

/// 解压进度与取消的线程安全包装。
///
/// `Progress` 自身不是 `Sendable`，但解压在后台任务里跑、UI 在主线程读进度/点取消，
/// 两边必须拿到同一个对象；`Progress` 内部对 `fractionCompleted` 有锁，
/// 这里只做一层转发，不额外持有状态。
public final class ArchiveProgressBox: @unchecked Sendable {

    public let progress: Progress

    public init(totalUnitCount: Int64 = 100) {
        progress = Progress(totalUnitCount: totalUnitCount)
    }

    public var fractionCompleted: Double { progress.fractionCompleted }
    public var isCancelled: Bool { progress.isCancelled }

    public func cancel() { progress.cancel() }
}

/// ZIP 解包（文档 §5：ZIPFoundation + `Progress` + 取消清理）。
///
/// 进度与取消都通过 `ArchiveProgressBox` 暴露：UI 用 KVO / 定时读取
/// `fractionCompleted`，取消时调 `cancel()`，ZIPFoundation 抛 `cancelledOperation`。
public enum ArchiveService {

    public struct Outcome: Sendable {
        /// 解压落地的目录
        public let destination: URL
        /// 目录是不是本次新建的；不是的话失败时不能删（里面可能有用户原有内容）
        public let createdDestination: Bool
    }

    public static func makeProgress() -> ArchiveProgressBox {
        ArchiveProgressBox()
    }

    /// 解包到 `destination`（已存在则解进已有目录）。
    /// 失败或取消时只回收本次新建的目标目录，并把原因原样抛给调用方。
    public static func unzip(
        archive: URL,
        into destination: URL,
        progress: ArchiveProgressBox? = nil
    ) async throws -> Outcome {
        let fileManager = FileManager.default
        let existed = fileManager.fileExists(atPath: destination.path)
        if !existed {
            try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        }

        do {
            // ZIPFoundation 3.x（Readium fork）的解包入口是 async 的
            try await fileManager.unzipItem(at: archive, to: destination, progress: progress?.progress)
        } catch {
            if ArchiveExtraction.shouldRemoveOnFailure(createdDestination: !existed) {
                try? fileManager.removeItem(at: destination)
            }
            throw error
        }
        return Outcome(destination: destination, createdDestination: !existed)
    }

    /// 判断错误是不是「用户取消」，UI 据此换文案。
    public static func isCancellation(_ error: Error) -> Bool {
        if let archiveError = error as? Archive.ArchiveError {
            return archiveError == .cancelledOperation
        }
        return false
    }
}
#endif
