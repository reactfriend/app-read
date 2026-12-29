import Foundation

/// 文件的内容身份（`docs/技术选型与竞品对照.md` T2）。
///
/// 为什么需要：文件库的阅读记忆今天挂在**路径**上（`RecentFile.relativePath`），
/// 主动改名能靠 `PersistenceCascade.rekey` 搬家保住，但换设备、重装、
/// iCloud 同步后目录结构不同、导出再导入这些场景都会换路径，记忆就断了。
///
/// 采样策略（不整文件哈希，避免大 PDF 卡主线程）：
/// - `< 2 MiB`：整文件参与哈希；
/// - `>= 2 MiB`：首 1 MiB + 尾 1 MiB，两段各算一次，`tailDigest` 是末段。
///
/// 这一层只做**纯逻辑**：采样计划、摘要校验、bookID 生成；
/// 真正算 SHA-256 的是 Core 层（CryptoKit，Apple 平台）。
/// 这样采样规则能在 Windows 上直接单测，不需要文件系统权限。
public struct FileIdentity: Equatable, Hashable, Sendable, Codable {

    /// 采样段的职责。
    public enum Role: String, Sendable, Codable {
        /// 整文件（小文件）
        case whole
        /// 首段
        case head
        /// 末段
        case tail
    }

    /// 一段采样：从 `offset` 起读 `length` 字节。
    public struct SamplingPlan: Equatable, Sendable {
        public let offset: Int64
        public let length: Int
        public let role: Role

        public init(offset: Int64, length: Int, role: Role) {
            self.offset = offset
            self.length = length
            self.role = role
        }
    }

    /// SHA-256 十六进制串长度。短了当脏数据，宁可重算也不要拿它当身份。
    public static let digestHexLength = 64
    /// 单段采样窗口：1 MiB。
    public static let sampleWindowBytes = 1024 * 1024
    /// 小于等于这个大小就整文件哈希：2 MiB。
    public static let wholeFileLimit = 2 * 1024 * 1024
    /// bookID 里每段摘要保留的字符数：16 位（64 bit），够区分同大小不同内容。
    public static let bookIDDigestLength = 16

    public let size: Int64
    /// 整文件模式下与 `tailDigest` 相同。
    public let headDigest: String
    public let tailDigest: String
    public let isWholeFile: Bool

    /// 任一摘要不合法（长度不对、非十六进制）或大小为负时返回 nil。
    public init?(size: Int64, headDigest: String, tailDigest: String, isWholeFile: Bool) {
        guard size >= 0 else { return nil }
        let head = headDigest.lowercased()
        let tail = tailDigest.lowercased()
        guard FileIdentity.isValidDigest(head), FileIdentity.isValidDigest(tail) else { return nil }
        self.size = size
        self.headDigest = head
        self.tailDigest = tail
        self.isWholeFile = isWholeFile
    }

    /// 稳定的书级 ID：`大小-首段摘要前16-末段摘要前16`。
    ///
    /// 只用于**同一本书的识别**，不用于安全场景：两本同名同大小但正文不同的文件，
    /// 首/末段几乎必然不同；正文相同只是路径不同的，ID 相同——这正是要的效果。
    public var bookID: String {
        let head = String(headDigest.prefix(Self.bookIDDigestLength))
        let tail = String(tailDigest.prefix(Self.bookIDDigestLength))
        return "\(size)-\(head)-\(tail)"
    }

    public var isEmpty: Bool { size == 0 }

    /// 判定是不是同一份内容。大小不同直接否；大小相同再比摘要。
    public func matches(_ other: FileIdentity) -> Bool {
        size == other.size
            && headDigest == other.headDigest
            && tailDigest == other.tailDigest
    }

    // MARK: - 采样计划

    /// 这个大小要读哪几段、各读多少。
    ///
    /// `size == 0` 也返回一段 `length: 0`，让调用方统一走「读 0 字节再哈希」的路径，
    /// 空文件的摘要是空数据的 SHA-256，仍然是稳定值。
    public static func samplingPlan(size: Int64) -> [SamplingPlan] {
        guard size > 0 else {
            return [SamplingPlan(offset: 0, length: 0, role: .whole)]
        }
        guard size > Int64(wholeFileLimit) else {
            return [SamplingPlan(offset: 0, length: Int(size), role: .whole)]
        }
        let window = sampleWindowBytes
        return [
            SamplingPlan(offset: 0, length: window, role: .head),
            SamplingPlan(offset: max(0, size - Int64(window)), length: window, role: .tail)
        ]
    }

    /// 64 位小写十六进制。
    public static func isValidDigest(_ value: String) -> Bool {
        guard value.utf8.count == digestHexLength else { return false }
        return value.utf8.allSatisfy { byte in
            (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102)
        }
    }
}
