import Foundation

/// 批量重命名（文档 §5 批量操作条里的「批量重命名」）。
///
/// 规则：`前缀-序号`，序号按总数补零（10 项 → 01…10），各自保留原扩展名。
/// 不提供「找替换」这类正则能力：本 App 的批量改名是为了把一组文件排成序，
/// 不是为了做文本处理，规则越少越可预期。
public enum BatchNaming {

    public static let separator = "-"
    /// 序号至少两位，保证 1…9 也排得整齐
    public static let minimumWidth = 2

    public static func proposedName(
        original: String,
        prefix: String,
        index: Int,
        total: Int
    ) -> String {
        let width = max(minimumWidth, String(max(total, 1)).count)
        let number = String(format: "%0\(width)d", max(1, index))
        let newBase = "\(prefix)\(separator)\(number)"
        guard let ext = FileNaming.split(original).pathExtension else { return newBase }
        return "\(newBase).\(ext)"
    }

    /// 生成整批新名字。与库里现有名称（去掉本批原名）冲突时沿用 `名称 1.ext` 的自动递增，
    /// 不会因为目标重名而整批失败。
    public static func plan(
        for names: [String],
        prefix: String,
        existing: [String]
    ) throws -> [String] {
        let cleaned = try FileNaming.validateUserInput(prefix)
        guard !names.isEmpty else { return [] }

        let originals = Set(names)
        var taken = existing.filter { !originals.contains($0) }
        var result: [String] = []
        result.reserveCapacity(names.count)

        for (offset, name) in names.enumerated() {
            let proposed = proposedName(
                original: name,
                prefix: cleaned,
                index: offset + 1,
                total: names.count
            )
            let split = FileNaming.split(proposed)
            let unique = FileNaming.uniqueName(
                base: split.base,
                pathExtension: split.pathExtension,
                existing: taken
            )
            taken.append(unique)
            result.append(unique)
        }
        return result
    }
}
