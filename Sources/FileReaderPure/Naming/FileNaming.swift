import Foundation

/// 文档 §4.1：名称规则与冲突处理。
///
/// - 名称 ≤ 80 字符，不得为空，禁止 `/ \ : * ? " < > |`
/// - 同层重名大小写不敏感判重
/// - 用户输入冲突：阻止并提示（抛 `nameConflict`）
/// - 系统自动落位：自动递增 `名称 1.ext`；粘贴用 `名称 副本.ext`
public enum FileNaming {

    public static let maxNameLength = 80
    /// APFS / HFS+ 单个名称段的硬上限是 255 字节（不是字符）。80 个 4 字节 emoji = 320 字节，
    /// 真写盘时 `copyItem` 会抛 `ENAMETOOLONG`，所以字符上限之外还要卡这一条（BUG 清单 B34）。
    public static let maxNameByteCount = 255
    public static let illegalCharacters: Set<Character> = ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]
    public static let fallbackBase = "未命名"
    public static let fallbackExtension = "txt"
    public static let pasteSuffix = "副本"

    // MARK: - 校验

    /// 校验用户主动输入的名称（新建、重命名）。
    /// 返回去掉首尾空白后的合法名称；不合法时抛出具体原因，调用方应保持原名并提示。
    public static func validateUserInput(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw FileNamingError.emptyName }

        let illegal = Set(trimmed.filter { illegalCharacters.contains($0) })
        guard illegal.isEmpty else { throw FileNamingError.illegalCharacters(illegal) }

        guard trimmed.count <= maxNameLength else {
            throw FileNamingError.tooLong(limit: maxNameLength)
        }
        // 字符够短但字节超了（emoji / 生僻字），落盘照样失败，必须在这里拦成中文提示
        guard trimmed.utf8.count <= maxNameByteCount else {
            throw FileNamingError.tooLongBytes(limit: maxNameByteCount)
        }
        return trimmed
    }

    /// 把任意字符串收敛成可用名称：去非法字符、压掉首尾空白与连续空白、超长截断。
    /// 仅用于系统生成场景（导入文件名兜底），不要用它替换用户输入校验。
    public static func sanitize(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.removeAll { illegalCharacters.contains($0) }
        cleaned = cleaned.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if cleaned.isEmpty { return fallbackBase }
        return truncate(cleaned)
    }

    // MARK: - 长度

    /// 同时满足「≤80 字符」与「≤255 字节」。两条都是硬限制，缺一条就会在写盘时炸。
    public static func fits(_ name: String) -> Bool {
        name.count <= maxNameLength && name.utf8.count <= maxNameByteCount
    }

    /// 截断到合法长度，尽量保留扩展名（`很长的名字…….pdf` 不能丢掉 `.pdf`）。
    /// 极端情况下扩展名自己就超限，退回不带扩展名的兜底名。
    public static func truncate(_ name: String) -> String {
        guard !fits(name) else { return name }

        let (base, pathExtension) = split(name)
        let suffix = (pathExtension?.isEmpty == false) ? "." + pathExtension! : ""

        var trimmed = base
        while !trimmed.isEmpty, !fits(trimmed + suffix) {
            trimmed.removeLast()
        }
        if trimmed.isEmpty {
            return fits(fallbackBase + suffix) ? fallbackBase + suffix : fallbackBase
        }
        return trimmed + suffix
    }

    // MARK: - 拆分

    /// 拆出基础名与扩展名（不含点）。`a.tar.gz` → ("a.tar", "gz")；`README` → ("README", nil)。
    public static func split(_ name: String) -> (base: String, pathExtension: String?) {
        let url = URL(fileURLWithPath: name)
        let ext = url.pathExtension
        guard !ext.isEmpty else { return (name, nil) }
        let suffix = "." + ext
        guard name.count > suffix.count else { return (name, nil) }
        return (String(name.dropLast(suffix.count)), ext)
    }

    // MARK: - 冲突落位

    public enum CollisionStrategy: Sendable {
        /// 系统自动落位：`名称 1.ext`、`名称 2.ext`……
        case increment
        /// 粘贴：`名称 副本.ext`，再冲突则 `名称 副本 2.ext`
        case pasteCopy
    }

    /// 在同层已有名称中找一个不冲突的名称。
    /// - Parameters:
    ///   - base: 不含扩展名的基础名
    ///   - pathExtension: 不含点；nil 表示文件夹或无扩展名文件
    ///   - existing: 同层已有名称（文件与文件夹各自传入自己的集合）
    public static func uniqueName(
        base: String,
        pathExtension: String?,
        existing: [String],
        strategy: CollisionStrategy = .increment
    ) -> String {
        let taken = Set(existing.map { $0.lowercased() })
        let suffix = (pathExtension?.isEmpty == false) ? "." + pathExtension! : ""
        // 追加「 1」「 副本 2」之后仍要合法：先把基础名收进「带上序号也放得下」的长度，
        // 否则生成出来的名字本身就越界（B34）。
        let reserve: String
        switch strategy {
        case .increment: reserve = " 9999"
        case .pasteCopy: reserve = " \(pasteSuffix) 9999"
        }
        let safeBase = fitBase(base.isEmpty ? fallbackBase : base, suffix: suffix, reserve: reserve)

        func isFree(_ candidate: String) -> Bool {
            !taken.contains(candidate.lowercased())
        }

        if isFree(safeBase + suffix) { return safeBase + suffix }

        switch strategy {
        case .increment:
            var index = 1
            while index < 10_000 {
                let candidate = "\(safeBase) \(index)\(suffix)"
                if isFree(candidate) { return candidate }
                index += 1
            }
            return "\(safeBase) \(UUID().uuidString.prefix(8))\(suffix)"

        case .pasteCopy:
            let first = "\(safeBase) \(pasteSuffix)\(suffix)"
            if isFree(first) { return first }
            var index = 2
            while index < 10_000 {
                let candidate = "\(safeBase) \(pasteSuffix) \(index)\(suffix)"
                if isFree(candidate) { return candidate }
                index += 1
            }
            return "\(safeBase) \(pasteSuffix) \(UUID().uuidString.prefix(8))\(suffix)"
        }
    }

    /// 系统兜底名：空输入时给 `未命名.txt` 这类可用名称。
    public static func fallbackName(pathExtension: String? = fallbackExtension, existing: [String]) -> String {
        uniqueName(
            base: fallbackBase,
            pathExtension: pathExtension ?? fallbackExtension,
            existing: existing
        )
    }

    /// 把基础名收到「加上 suffix 与最坏序号后仍合法」的长度；已经放得下就原样返回。
    private static func fitBase(_ base: String, suffix: String, reserve: String) -> String {
        guard !fits(base + suffix + reserve) else { return base }
        var trimmed = base
        while !trimmed.isEmpty, !fits(trimmed + suffix + reserve) {
            trimmed.removeLast()
        }
        return trimmed.isEmpty ? fallbackBase : trimmed
    }
}

public enum FileNamingError: Error, Equatable, Sendable {
    case emptyName
    case tooLong(limit: Int)
    /// 字符数没超、但 UTF-8 字节数超了（APFS 单段 255 字节）
    case tooLongBytes(limit: Int)
    case illegalCharacters(Set<Character>)
    case nameConflict(String)

    public var message: String {
        switch self {
        case .emptyName:
            return "名称不能为空"
        case .tooLong(let limit):
            return "名称不能超过 \(limit) 个字符"
        case .tooLongBytes(let limit):
            return "名称太长了（上限 \(limit) 字节，中文一个字算 3 字节，表情算 4 字节）"
        case .illegalCharacters(let chars):
            return "名称不能包含 \(chars.sorted().map(String.init).joined(separator: " "))"
        case .nameConflict(let name):
            return "同层已存在「\(name)」，请换一个名称"
        }
    }
}