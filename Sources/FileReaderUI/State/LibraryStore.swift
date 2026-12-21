import Foundation
import Observation
import FileReaderCore

/// 文件库状态：一个实例对应**一个目录**（根目录或某个文件夹）。
///
/// - `rootURL` 恒为文件库根（Documents），回收站、移动目标树、相对路径都以它为准；
/// - `directoryURL` 是当前浏览的目录，根目录时两者相同。
///
/// 仍不引入 SwiftData 文件索引（见 README 范围），列表直接读 `FileManager`。
///
/// `@unchecked Sendable` 只为把导入的复制工作交给后台任务：
/// 可变状态（`items`、`isImporting`、`errorMessage`）只在主线程读写，
/// 跨线程传递的只有 `URL` / `String` 这些值类型，不用锁也不会共享可变引用。
@Observable
public final class LibraryStore: @unchecked Sendable {

    public struct Item: Identifiable, Hashable, Sendable {
        public let id: URL
        public let name: String
        public let isDirectory: Bool
        public let modifiedAt: Date
        public let byteSize: Int64

        public var url: URL { id }
    }

    public private(set) var items: [Item] = []
    public private(set) var errorMessage: String?
    /// 至少完成过一次读取。视图用它区分「还没读」和「确实为空」，
    /// 否则冷启动第一帧会闪一下「还没有文件」（文档 §4.4）。
    public private(set) var hasLoadedOnce = false

    /// 文件库根目录。
    public let rootURL: URL
    /// 当前浏览目录。
    public let directoryURL: URL

    private let fileManager: FileManager

    public init(
        rootURL: URL? = nil,
        directoryURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        let resolvedRoot = rootURL
            ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.rootURL = resolvedRoot
        self.directoryURL = directoryURL ?? resolvedRoot
    }

    public var isRootDirectory: Bool {
        PathRelation.normalizedPath(directoryURL) == PathRelation.normalizedPath(rootURL)
    }

    public var title: String {
        isRootDirectory ? "文件库" : directoryURL.lastPathComponent
    }

    public var folders: [Item] { items.filter(\.isDirectory) }
    public var files: [Item] { items.filter { !$0.isDirectory } }

    /// 相对文件库根的路径，如 `报告/年报.pdf`；回收站与信息面板共用。
    public func relativePath(of item: Item) -> String {
        PathRelation.relativePath(of: item.url, in: rootURL)
    }

    // MARK: - 加载

    public func reload() {
        defer { hasLoadedOnce = true }
        do {
            try ensureDirectoryExists()
            let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
            let urls = try fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            )

            items = urls.compactMap { url -> Item? in
                let values = try? url.resourceValues(forKeys: Set(keys))
                let isDirectory = values?.isDirectory ?? false
                let modified = values?.contentModificationDate ?? .distantPast
                let size = Int64(values?.fileSize ?? 0)
                return Item(
                    id: url,
                    name: url.lastPathComponent,
                    isDirectory: isDirectory,
                    modifiedAt: modified,
                    byteSize: size
                )
            }
            .sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            errorMessage = nil
        } catch {
            items = []
            errorMessage = isRootDirectory
                ? "读取文件库失败：\(error.localizedDescription)"
                : "文件夹已不存在，可能已被移动或删除"
        }
    }

    // MARK: - 导入

    /// 是否正在复制文件。视图据此显示进度，避免用户以为按钮没响应。
    public private(set) var isImporting = false

    /// 导入外部文件到当前目录：体积校验 → 冲突改名 → 复制进沙盒。
    ///
    /// 复制放在非隔离的异步函数里执行（`docs/BUG清单.md` B05）：
    /// 200 项 × 500MB 在主线程序列拷贝会把界面冻死，还可能被 watchdog 杀掉。
    /// 安全作用域访问也一并挪进后台循环，保证整个复制周期内都有效。
    public func importFiles(from urls: [URL]) {
        guard !isImporting else {
            errorMessage = "正在导入，请稍候"
            return
        }
        if let violation = ImportLimits.validateBatchCount(urls.count) {
            errorMessage = violation.message
            return
        }
        // 写入前先看空间：宁可一次拒掉，也不要在拷到一半时失败留下半截文件
        if let violation = spaceViolation(for: urls) {
            errorMessage = violation.message
            return
        }

        let destination = directoryURL
        let existingNames = items.map(\.name)
        isImporting = true
        errorMessage = nil

        Task { @MainActor [weak self] in
            let outcome = await Self.copyInBackground(
                urls: urls,
                into: destination,
                existingNames: existingNames
            )
            guard let self else { return }
            self.isImporting = false
            self.errorMessage = outcome.errorMessage
            self.reload()
        }
    }

    /// 非隔离：调用方在主线程 `await`，实际复制在协作线程池上跑。
    private nonisolated static func copyInBackground(
        urls: [URL],
        into directory: URL,
        existingNames: [String]
    ) async -> ImportOutcome {
        let fileManager = FileManager.default
        var outcome = ImportOutcome()
        var names = existingNames

        for source in urls {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }

            do {
                let size = byteSize(of: source)
                if let violation = ImportLimits.validateFileSize(size) {
                    outcome.errorMessage = violation.message
                    continue
                }

                let split = FileNaming.split(source.lastPathComponent)
                let candidate = FileNaming.uniqueName(
                    base: split.base,
                    pathExtension: split.pathExtension,
                    existing: names
                )
                let destination = directory.appendingPathComponent(candidate)
                try fileManager.copyItem(at: source, to: destination)

                // 复制完按落盘字节复核一次：源侧读不到体积时不能因此放过超限文件
                let actual = byteSize(of: destination)
                if let violation = ImportLimits.validateFileSize(actual) {
                    try? fileManager.removeItem(at: destination)
                    outcome.errorMessage = violation.message
                    continue
                }

                names.append(candidate)
                outcome.importedCount += 1
            } catch {
                outcome.errorMessage = "导入「\(source.lastPathComponent)」失败：\(error.localizedDescription)"
            }
        }
        return outcome
    }

    private struct ImportOutcome: Sendable {
        var importedCount = 0
        var errorMessage: String?
    }

    /// `fileSize` 在 iCloud 占位文件上会是 nil，退回已分配字节数，避免上限被 0 绕过。
    private nonisolated static func byteSize(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
        if let size = values?.fileSize { return Int64(size) }
        if let allocated = values?.totalFileAllocatedSize { return Int64(allocated) }
        return 0
    }

    // MARK: - 新建文件夹

    @discardableResult
    public func createFolder(named rawName: String) throws -> Item {
        let name = try FileNaming.validateUserInput(rawName)
        let siblings = folders.map(\.name)
        guard !siblings.contains(where: { $0.compare(name, options: .caseInsensitive) == .orderedSame }) else {
            throw FileNamingError.nameConflict(name)
        }
        let url = directoryURL.appendingPathComponent(name, isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        reload()
        return Item(id: url, name: name, isDirectory: true, modifiedAt: Date(), byteSize: 0)
    }

    // MARK: - 重命名 / 移动 / 复制

    @discardableResult
    public func rename(_ item: Item, to name: String) throws -> URL {
        let result = try FileOperator(rootURL: rootURL).rename(item.url, to: name)
        reload()
        return result
    }

    @discardableResult
    public func move(_ item: Item, into directory: URL) throws -> URL {
        let result = try FileOperator(rootURL: rootURL).move(item.url, into: directory)
        reload()
        return result
    }

    @discardableResult
    public func duplicate(_ item: Item) throws -> URL {
        let result = try FileOperator(rootURL: rootURL).duplicate(item.url)
        reload()
        return result
    }

    // MARK: - 内部

    /// 磁盘空间预检：读 `volumeAvailableCapacityForImportantUsage`（文档 §11.1 DiskSpace 的触发点）。
    /// 读不到容量时返回 nil，不做拦截——不能因为拿不到数字就禁止导入。
    private func spaceViolation(for urls: [URL]) -> ImportLimitViolation? {
        var required: Int64 = 0
        for url in urls {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
            required += size
        }
        let values = try? directoryURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values?.volumeAvailableCapacityForImportantUsage, available > 0 else {
            return nil
        }
        return ImportLimits.validateAvailableSpace(required: required, available: available)
    }

    private func ensureDirectoryExists() throws {
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory)
        if exists && isDirectory.boolValue { return }

        // 只有根目录可以重建；子文件夹被删/被移走时如实报错，不要凭空造一个空文件夹
        guard isRootDirectory else { throw CocoaError(.fileNoSuchFile) }

        if exists {
            try fileManager.removeItem(at: directoryURL)
        }
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }
}