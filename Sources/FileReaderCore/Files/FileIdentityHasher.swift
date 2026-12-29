import Foundation
import FileReaderPure

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// 给文件算**内容指纹**（`docs/技术选型与竞品对照.md` T2）。
///
/// 采样规则在纯逻辑层（`FileIdentity.samplingPlan`），这里只负责三件事：
/// 读指定区间、算 SHA-256、按 `FileIdentity` 的格式拼出 `bookID`。
///
/// 为什么采样而不是整文件哈希：一本 200 MB 的 PDF 整文件哈希要几秒，
/// 而「首 1 MiB + 尾 1 MiB」对同一份内容的重命名/搬迁足够稳定，
/// 又不会在启动对账时把主线程卡住。
public enum FileIdentityHasher {

    /// 完整身份（大小 + 首/末段摘要）。读失败返回 nil，调用方当「算不出来」处理。
    public static func identity(of url: URL) -> FileIdentity? {
        guard let size = fileSize(of: url) else { return nil }
        let plan = FileIdentity.samplingPlan(size: size)

        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var whole: String?
        var head: String?
        var tail: String?
        for step in plan {
            do {
                try handle.seek(toOffset: UInt64(step.offset))
            } catch {
                return nil
            }
            let data = (try? handle.read(upToCount: step.length)) ?? Data()
            let digest = sha256Hex(data)
            switch step.role {
            case .whole: whole = digest
            case .head: head = digest
            case .tail: tail = digest
            }
        }

        // 小文件只有一段：首末摘要都用它
        let resolvedHead = head ?? whole
        let resolvedTail = tail ?? whole
        guard let resolvedHead, let resolvedTail else { return nil }

        return FileIdentity(
            size: size,
            headDigest: resolvedHead,
            tailDigest: resolvedTail,
            isWholeFile: whole != nil
        )
    }

    /// 只要 `bookID` 的便捷入口（对账重指向用）。
    public static func bookID(of url: URL) -> String? {
        identity(of: url)?.bookID
    }

    // MARK: - 内部

    private static func fileSize(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize else {
            return nil
        }
        return Int64(size)
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
