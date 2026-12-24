#if !os(macOS)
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

    /// 列表排序（文档 §5）。文件夹恒在前，与键无关。
    public private(set) var sort: LibrarySort

    /// 文件库根目录。
    public let rootURL: URL
    /// 当前浏览目录。
    public let directoryURL: URL

    private let fileManager: FileManager
    private let defaults: UserDefaults

    private static let sortKey = "library.sort.v1"

    public init(
        rootURL: URL? = nil,
        directoryURL: URL? = nil,
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard
    ) {
        self.fileManager = fileManager
        self.defaults = defaults
        self.sort = Self.loadSort(defaults: defaults)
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

    /// 根目录 30 项上限只算**用户自己的项**：收件箱是系统建的容器，
    /// 占一屏位置但不该挤掉用户本来能放的 30 项（文档 §5）。
    private var countedRootItems: Int {
        guard isRootDirectory else { return items.count }
        return items.filter { $0.name != InboxIntake.inboxName }.count
    }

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
                LibrarySorter.isOrderedBefore(
                    LibrarySortEntry(
                        name: lhs.name,
                        isDirectory: lhs.isDirectory,
                        modifiedAt: lhs.modifiedAt,
                        byteSize: lhs.byteSize
                    ),
                    LibrarySortEntry(
                        name: rhs.name,
                        isDirectory: rhs.isDirectory,
                        modifiedAt: rhs.modifiedAt,
                        byteSize: rhs.byteSize
                    ),
                    by: sort
                )
            }
            errorMessage = nil
        } catch {
            items = []
            errorMessage = isRootDirectory
                ? "读取文件库失败：\(error.localizedDescription)"
                : "文件夹已不存在，可能已被移动或删除"
        }
    }

    // MARK: - 排序（文档 §5）

    /// 同一键再选一次即翻转方向；选择写进 UserDefaults，下次打开沿用。
    public func setSort(_ newSort: LibrarySort) {
        guard newSort != sort else { return }
        sort = newSort
        defaults.set(try? JSONEncoder().encode(sort), forKey: Self.sortKey)
        reload()
    }

    private static func loadSort(defaults: UserDefaults) -> LibrarySort {
        guard let data = defaults.data(forKey: sortKey),
              let stored = try? JSONDecoder().decode(LibrarySort.self, from: data) else {
            return .default
        }
        return stored
    }

    // MARK: - 导入

    /// 同名时的处理方式（文档 §5：替换 / 保留两者）。
    public enum ImportConflict: Sendable {
        case keepBoth
        case replace
    }

    /// 是否正在复制文件。视图据此显示进度，避免用户以为按钮没响应。
    public private(set) var isImporting = false

    /// 与当前目录重名的候选名，视图据此决定要不要先问「替换还是保留两者」。
    public func conflictingNames(for urls: [URL]) -> [String] {
        let existing = Set(items.map { $0.name.lowercased() })
        return urls
            .map(\.lastPathComponent)
            .filter { existing.contains($0.lowercased()) }
    }

    /// 导入外部文件到当前目录：体积校验 → 冲突处理 → 复制进沙盒。
    ///
    /// 复制放在非隔离的异步函数里执行（`docs/BUG清单.md` B05）：
    /// 200 项 × 500MB 在主线程序列拷贝会把界面冻死，还可能被 watchdog 杀掉。
    /// 安全作用域访问也一并挪进后台循环，保证整个复制周期内都有效。
    public func importFiles(from urls: [URL], conflict: ImportConflict = .keepBoth) {
        guard !isImporting else {
            errorMessage = "正在导入，请稍候"
            return
        }
        if let violation = ImportLimits.validateBatchCount(urls.count) {
            errorMessage = violation.message
            return
        }
        // 根目录 ≤ 30 项（文档 §5）：替换同名不会增加项数，先扣掉可替换的部分再校验
        if isRootDirectory {
            let replaceable = conflict == .replace
                ? Set(conflictingNames(for: urls).map { $0.lowercased() }).count
                : 0
            let adding = max(0, urls.count - replaceable)
            if let violation = ImportLimits.validateRootItems(existing: countedRootItems, adding: adding) {
                errorMessage = violation.message
                return
            }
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
                existingNames: existingNames,
                conflict: conflict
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
        existingNames: [String],
        conflict: ImportConflict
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

                // 替换只对「同名且是普通文件」生效：同名文件夹一律走改名，
                // 否则一次替换会把用户的整个文件夹顶掉。
                let directTarget = directory.appendingPathComponent(source.lastPathComponent)
                let canReplace = conflict == .replace && isRegularFile(at: directTarget, fileManager: fileManager)

                if canReplace {
                    // 先落临时文件并复核体积，通过了才原子替换：旧文件在替换成功前一直完好，
                    // 超限或复制失败都只是丢弃临时文件。
                    let temp = directTarget
                        .deletingLastPathComponent()
                        .appendingPathComponent(".import-\(UUID().uuidString).tmp")
                    try fileManager.copyItem(at: source, to: temp)
                    if let violation = ImportLimits.validateFileSize(byteSize(of: temp)) {
                        try? fileManager.removeItem(at: temp)
                        outcome.errorMessage = violation.message
                        continue
                    }
                    do {
                        _ = try fileManager.replaceItemAt(directTarget, withItemAt: temp)
                    } catch {
                        try? fileManager.removeItem(at: temp)
                        throw error
                    }
                    outcome.replacedCount += 1
                    outcome.importedCount += 1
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
        var replacedCount = 0
        var errorMessage: String?
    }

    /// 只有「同名且是普通文件」才允许替换；同名文件夹一律走改名。
    private nonisolated static func isRegularFile(at url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return false }
        return !isDirectory.boolValue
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
        if isRootDirectory,
           let violation = ImportLimits.validateRootItems(existing: countedRootItems, adding: 1) {
            throw violation
        }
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

    // MARK: - 新建文件（需求：文件库「新增」里要能自建文件）

    /// 建一个空文本文件。没有扩展名时补 `.txt`——空文件没有扩展名时系统不给任何打开方式，
    /// 用户建完点开只会看到「暂不支持」，等于建了个死文件。
    @discardableResult
    public func createFile(named rawName: String) throws -> Item {
        if isRootDirectory,
           let violation = ImportLimits.validateRootItems(existing: countedRootItems, adding: 1) {
            throw violation
        }
        var candidate = try FileNaming.validateUserInput(rawName)
        if (candidate as NSString).pathExtension.isEmpty {
            candidate += ".txt"
        }
        let name = candidate
        let siblings = items.map(\.name)
        guard !siblings.contains(where: { $0.compare(name, options: .caseInsensitive) == .orderedSame }) else {
            throw FileNamingError.nameConflict(name)
        }
        let url = directoryURL.appendingPathComponent(name, isDirectory: false)
        guard fileManager.createFile(atPath: url.path, contents: Data()) else {
            throw CocoaError(.fileWriteUnknown)
        }
        reload()
        return Item(id: url, name: name, isDirectory: false, modifiedAt: Date(), byteSize: 0)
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

    // MARK: - 全局搜索（文档 §5：跨目录、大小写不敏感、文件名 + 内容、上限 300）

    /// 从库根向下遍历一层层找，不限于当前目录。
    /// 内容匹配只覆盖能直读文本的格式（纯文本）与 PDF；Office、压缩包、电子书不参与内容搜索，
    /// 它们仍可按文件名命中——这类格式要么解析代价太大，要么本就没有可实现的正则文本层。
    public func search(_ query: String) -> [SearchHit] {
        let q = LibrarySearch.normalized(query)
        guard !q.isEmpty else { return [] }

        var candidates: [SearchCandidate] = []
        collectCandidates(in: rootURL, into: &candidates)

        return LibrarySearch.search(
            q,
            in: candidates,
            rootURL: rootURL,
            content: { urls in Self.contentText(for: urls) }
        )
    }

    private func collectCandidates(in directory: URL, into result: inout [SearchCandidate]) {
        guard result.count < ImportLimits.maxBookmarkOrSearchResults * 4 else { return }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey]
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return }

        for url in urls {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory ?? false
            result.append(
                SearchCandidate(
                    url: url,
                    name: url.lastPathComponent,
                    isDirectory: isDirectory
                )
            )
            if isDirectory {
                collectCandidates(in: url, into: &result)
            }
        }
    }

    /// 内容搜索的取文本入口。体积大或解析不了就返回 nil，让该文件只按文件名参与。
    private nonisolated static func contentText(for url: URL) -> String? {
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize), size > 20 * 1024 * 1024 {
            return nil
        }
        switch FileRoute.resolve(for: url) {
        case .pdf:
            #if canImport(PDFKit)
            return PDFTextExtractor.text(at: url, pageLimit: 8)
            #else
            return nil
            #endif
        case .archive, .book, .epub:
            // EPUB 正文在 zip 里，取文本要走引擎；全局搜索先只按文件名参与（全文检索列 P1）
            return nil
        case .text:
            // B19：纯文本走统一解码（UTF-8 / UTF-16 / GB18030），别再按 UTF-8 硬解成乱码
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            return TextFileDecoder.decode(data.prefix(512 * 1024))
        case .quickLook:
            // csv / json / html 这类仍在 QuickLook 里预览，但全局搜索也应当能命中它们的正文
            guard Self.plainTextExtensions.contains(url.pathExtension.lowercased()) else { return nil }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
            return TextFileDecoder.decode(data.prefix(512 * 1024))
        }
    }

    /// 能当纯文本读的扩展名。未知扩展名不尝试解码，避免把二进制读成乱码再误命中。
    private static let plainTextExtensions: Set<String> = [
        "txt", "text", "md", "markdown", "rst", "log", "csv", "tsv", "json", "xml", "html", "htm"
    ]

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
#endif
