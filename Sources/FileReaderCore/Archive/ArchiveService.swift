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
    ///
    /// 逐条解包而不是 `unzipItem`（BUG清单 B35）：条目路径必须先过纯层的安全规则
    /// （zip-slip、`__MACOSX`、资源叉、软链接），再从「所有条目是否同处一个顶层目录」
    /// 决定压平——`unzipItem` 把包结构原样铺开，两条都做不到，
    /// 于是 `ArchiveExtraction.safeRelativePath` / `isSkippable` 长期是死代码。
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
            let zip = try await Archive(url: archive, accessMode: .read)
            let rawEntries = try await zip.entries()
            // 条目类型是模块级的 `Entry`，不是 `Archive.Entry`（ZIPFoundation 3.x 把 Archive 改成了 actor）
            var bySource: [String: Entry] = [:]
            var raws: [ArchiveExtraction.RawEntry] = []
            for entry in rawEntries {
                if bySource[entry.path] == nil { bySource[entry.path] = entry }
                raws.append(
                    ArchiveExtraction.RawEntry(
                        path: entry.path,
                        isDirectory: entry.type == .directory,
                        isSymbolicLink: entry.type == .symlink
                    )
                )
            }

            let plan = ArchiveExtraction.plan(entryPaths: raws)
            guard !plan.isEmpty else { throw ArchiveError.noExtractableEntry }

            let box = progress ?? makeProgress()
            box.progress.totalUnitCount = Int64(plan.entries.count)
            var completed: Int64 = 0

            for planned in plan.entries {
                if box.isCancelled { throw Archive.ArchiveError.cancelledOperation }
                let target = destination.appendingPathComponent(planned.relativePath, isDirectory: planned.isDirectory)
                if planned.isDirectory {
                    try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                } else if let entry = bySource[planned.source] {
                    // 同名已存在（半截失败后重试）时先删掉，否则 extract 会抛 fileWriteFileExists
                    if fileManager.fileExists(atPath: target.path) {
                        try fileManager.removeItem(at: target)
                    }
                    try fileManager.createDirectory(
                        at: target.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    _ = try await zip.extract(entry, to: target)
                }
                completed += 1
                box.progress.completedUnitCount = completed
            }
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

    /// 解包层自己的错误，和 ZIPFoundation 的错误分开，UI 可分别给文案。
    public enum ArchiveError: Error, LocalizedError, Equatable, Sendable {
        /// 包里没有任何可以安全落盘的条目（全是系统垃圾文件或全被安全规则拦下）
        case noExtractableEntry

        public var errorDescription: String? {
            switch self {
            case .noExtractableEntry:
                return "压缩包里没有可解出的文件"
            }
        }
    }
}
#endif
