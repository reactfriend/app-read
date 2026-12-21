import Foundation

/// 文档 §5 收件箱：其他 App 通过「用 FileReader 打开」送进来的文件，先落到 `收件箱/`，
/// 用户再决定放哪。启动序列里「确保收件箱存在」也走这里（文档 §4.4）。
///
/// 全部是 Foundation 文件操作，没有 SwiftUI / UIKit，可在 Windows 上实测。
public struct InboxIntake {

    /// 收件箱固定名称。测试与 UI 都从这里取，不各自写字符串。
    public static let inboxName = "收件箱"

    public let rootURL: URL
    private let fileManager: FileManager
    /// 体积来源。默认读资源值；测试注入以便不造 500MB 真文件也能覆盖上限分支。
    private let sizeProvider: (URL) -> Int64

    public init(
        rootURL: URL,
        fileManager: FileManager = .default,
        sizeProvider: ((URL) -> Int64)? = nil
    ) {
        self.rootURL = rootURL
        self.fileManager = fileManager
        self.sizeProvider = sizeProvider ?? { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
            if let size = values?.fileSize { return Int64(size) }
            if let allocated = values?.totalFileAllocatedSize { return Int64(allocated) }
            return 0
        }
    }

    public var inboxURL: URL {
        rootURL.appendingPathComponent(Self.inboxName, isDirectory: true)
    }

    public func inboxExists() -> Bool {
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: inboxURL.path, isDirectory: &isDirectory)
        return exists && isDirectory.boolValue
    }

    // MARK: - 确保存在

    /// 幂等：已存在直接返回；不存在就建。
    ///
    /// 同名位置被**普通文件**占着时不自作主张改名或删文件——那是用户的东西。
    /// 抛 `inboxOccupiedByFile`，UI 提示用户处理。
    @discardableResult
    public func ensureInbox() throws -> URL {
        var isDirectory: ObjCBool = false
        let exists = fileManager.fileExists(atPath: inboxURL.path, isDirectory: &isDirectory)
        if exists {
            guard isDirectory.boolValue else {
                throw InboxError.inboxOccupiedByFile(Self.inboxName)
            }
            return inboxURL
        }
        do {
            try fileManager.createDirectory(at: inboxURL, withIntermediateDirectories: true)
        } catch {
            throw InboxError.failed(error.localizedDescription)
        }
        return inboxURL
    }

    // MARK: - 接收

    /// 单个外部文件落进收件箱的结果。
    public struct Receipt: Identifiable, Equatable, Sendable {
        public enum Outcome: Equatable, Sendable {
            /// 复制成功；`name` 是落进收件箱后的名字（可能与来源不同名）
            case copied(name: String)
            /// 来源本身就在收件箱里（重复投递），不再复制一份
            case alreadyInInbox(name: String)
            /// 被拒绝；`reason` 可直接展示
            case rejected(reason: String)
        }

        public let sourceName: String
        public let outcome: Outcome

        public var id: String { sourceName }

        public var storedName: String? {
            switch outcome {
            case .copied(let name), .alreadyInInbox(let name): return name
            case .rejected: return nil
            }
        }
    }

    public struct Report: Equatable, Sendable {
        public var receipts: [Receipt] = []

        public var copiedCount: Int {
            receipts.filter { if case .copied = $0.outcome { return true } else { return false } }.count
        }
        public var skippedCount: Int {
            receipts.filter { if case .alreadyInInbox = $0.outcome { return true } else { return false } }.count
        }
        public var rejectedCount: Int {
            receipts.filter { if case .rejected = $0.outcome { return true } else { return false } }.count
        }
        /// 第一条拒绝原因，UI 弹一次就够，不堆一屏提示
        public var firstRejection: String? {
            for receipt in receipts {
                if case .rejected(let reason) = receipt.outcome { return reason }
            }
            return nil
        }

        public var isEmpty: Bool { receipts.isEmpty }
    }

    /// 逐个收进收件箱：文件夹拒收、超 500MB 拒收、重名自动递增、批内同名也递增。
    ///
    /// 单个失败不影响其余——用户一次选中十个文件，不能因为其中一个坏了就全丢。
    public func receive(_ urls: [URL]) throws -> Report {
        var report = Report()
        guard !urls.isEmpty else { return report }

        if let violation = ImportLimits.validateBatchCount(urls.count) {
            report.receipts = urls.map {
                Receipt(sourceName: $0.lastPathComponent, outcome: .rejected(reason: violation.message))
            }
            return report
        }

        let inbox = try ensureInbox()
        var existing = (try? fileManager.contentsOfDirectory(atPath: inbox.path)) ?? []

        for source in urls {
            let sourceName = source.lastPathComponent

            if PathRelation.isSameOrDescendant(source, of: inbox) {
                report.receipts.append(Receipt(sourceName: sourceName, outcome: .alreadyInInbox(name: sourceName)))
                continue
            }

            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: source.path, isDirectory: &isDirectory) else {
                report.receipts.append(
                    Receipt(sourceName: sourceName, outcome: .rejected(reason: "文件已不存在，可能已被其他操作删除"))
                )
                continue
            }
            if isDirectory.boolValue {
                report.receipts.append(
                    Receipt(sourceName: sourceName, outcome: .rejected(reason: "「\(sourceName)」是文件夹，收件箱只收文件"))
                )
                continue
            }

            if let violation = ImportLimits.validateFileSize(sizeProvider(source)) {
                report.receipts.append(Receipt(sourceName: sourceName, outcome: .rejected(reason: violation.message)))
                continue
            }

            // 外部文件名不可信：先收敛成合法名称，再按同层已有名称递增
            let safeName = FileNaming.sanitize(sourceName)
            let split = FileNaming.split(safeName)
            let candidate = FileNaming.uniqueName(
                base: split.base,
                pathExtension: split.pathExtension,
                existing: existing
            )
            let destination = inbox.appendingPathComponent(candidate)

            do {
                try fileManager.copyItem(at: source, to: destination)
            } catch {
                report.receipts.append(
                    Receipt(
                        sourceName: sourceName,
                        outcome: .rejected(reason: "收到「\(sourceName)」失败：\(error.localizedDescription)")
                    )
                )
                continue
            }

            // 按落盘体积复核：来源读不到体积时不能因此放过超限文件
            if let violation = ImportLimits.validateFileSize(sizeProvider(destination)) {
                try? fileManager.removeItem(at: destination)
                report.receipts.append(Receipt(sourceName: sourceName, outcome: .rejected(reason: violation.message)))
                continue
            }

            existing.append(candidate)
            report.receipts.append(Receipt(sourceName: sourceName, outcome: .copied(name: candidate)))
        }
        return report
    }
}

public enum InboxError: Error, Equatable, LocalizedError, Sendable {
    case inboxOccupiedByFile(String)
    case failed(String)

    public var errorDescription: String? { message }

    public var message: String {
        switch self {
        case .inboxOccupiedByFile(let name):
            return "「\(name)」这个位置被一个同名文件占着，收件箱建不起来。请先改名或移走那个文件"
        case .failed(let reason):
            return "收件箱准备失败：\(reason)"
        }
    }
}
