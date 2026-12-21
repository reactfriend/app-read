#if !os(macOS)
import Foundation
import Observation
import FileReaderCore

/// 收件箱状态（文档 §5、§4.4 启动序列里的「确保收件箱存在」）。
///
/// 只在库根上有一个实例：其他 App 通过「用 FileReader 打开」送来的文件先落进 `收件箱/`，
/// 用户再决定放进哪个文件夹。真正搬文件的是纯逻辑层 `InboxIntake`，这里只负责
/// 后台复制、安全作用域、状态和文案。
@Observable
public final class InboxStore: @unchecked Sendable {

    public let rootURL: URL

    /// 最近一次接收的结果；空批次为 nil。
    public private(set) var lastReport: InboxIntake.Report?
    /// 成功提示（走提示条，不弹窗）。
    public private(set) var notice: String?
    /// 失败提示（必须处理的失败才用，交给 alert）。
    public private(set) var errorMessage: String?
    /// 每次接收完成自增。视图据此决定要不要刷新列表。
    public private(set) var changeToken = 0
    public private(set) var isReceiving = false

    private let fileManager: FileManager

    public init(rootURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.rootURL = rootURL
            ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    public var inboxURL: URL {
        rootURL.appendingPathComponent(InboxIntake.inboxName, isDirectory: true)
    }

    // MARK: - 启动

    /// 启动序列里调用一次。建不出来只记错误，不阻断其它启动步骤——
    /// 收件箱挂了不该让整个文件库打不开。
    public func prepareOnLaunch() {
        do {
            try InboxIntake(rootURL: rootURL, fileManager: fileManager).ensureInbox()
        } catch {
            errorMessage = (error as? InboxError)?.message ?? error.localizedDescription
        }
    }

    // MARK: - 接收

    /// 承接 `onOpenURL`：先占住安全作用域，再把整批复制交给后台。
    public func receive(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard !isReceiving else {
            errorMessage = "正在接收上一批文件，请稍候"
            return
        }
        isReceiving = true
        errorMessage = nil

        let root = rootURL
        let manager = fileManager
        Task { @MainActor [weak self] in
            let result = await Self.receiveInBackground(root: root, urls: urls, fileManager: manager)
            guard let self else { return }
            self.isReceiving = false
            switch result {
            case .success(let report):
                self.lastReport = report
                self.errorMessage = report.firstRejection
                self.notice = Self.noticeText(for: report)
                self.changeToken += 1
            case .failure(let error):
                self.errorMessage = error.message
            }
        }
    }

    public func clearNotice() {
        notice = nil
    }

    public func clearError() {
        errorMessage = nil
    }

    /// 一次成功的接收用提示条说清楚「收到几个、放在哪」。
    /// 全部被拒时不发成功提示，错误由 `errorMessage` 交给 alert。
    private static func noticeText(for report: InboxIntake.Report) -> String? {
        guard report.copiedCount > 0 else { return nil }
        let base = "已收到 \(report.copiedCount) 个文件，放在「\(InboxIntake.inboxName)」"
        return report.rejectedCount > 0
            ? base + "，\(report.rejectedCount) 个未能接收"
            : base
    }

    /// 非隔离：安全作用域在复制全周期内有效（与 `LibraryStore` 的导入同一口径）。
    private nonisolated static func receiveInBackground(
        root: URL,
        urls: [URL],
        fileManager: FileManager
    ) async -> Result<InboxIntake.Report, InboxError> {
        let scoped = urls.map { ($0, $0.startAccessingSecurityScopedResource()) }
        defer {
            for (url, started) in scoped where started {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let intake = InboxIntake(rootURL: root, fileManager: fileManager)
        do {
            return .success(try intake.receive(urls))
        } catch let error as InboxError {
            return .failure(error)
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
    }
}
#endif
