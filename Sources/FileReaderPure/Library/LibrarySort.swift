import Foundation

/// 文件库排序键（文档 §5：按名称 / 修改时间 / 大小切换）。
public enum LibrarySortKey: String, Codable, CaseIterable, Sendable {
    case name
    case modifiedAt
    case size

    public var title: String {
        switch self {
        case .name: return "名称"
        case .modifiedAt: return "修改时间"
        case .size: return "大小"
        }
    }
}

/// 排序设置：键 + 方向。文件夹恒在前，与键无关（列表分「文件夹 / 文件」两段展示）。
public struct LibrarySort: Codable, Equatable, Sendable {

    public var key: LibrarySortKey
    public var ascending: Bool

    public init(key: LibrarySortKey = .name, ascending: Bool = true) {
        self.key = key
        self.ascending = ascending
    }

    public static let `default` = LibrarySort()

    public var title: String {
        "\(key.title)·\(ascending ? "升序" : "降序")"
    }

    /// 切到同一键时反转方向，换键时用该键的常用方向（时间/大小默认从大到小）。
    public func toggled(_ newKey: LibrarySortKey) -> LibrarySort {
        if newKey == key {
            return LibrarySort(key: key, ascending: !ascending)
        }
        return LibrarySort(key: newKey, ascending: newKey == .name)
    }
}

/// 排序输入：只带排序需要的字段，视图层不必把整个 `Item` 塞进来。
public struct LibrarySortEntry: Equatable, Sendable {

    public let name: String
    public let isDirectory: Bool
    public let modifiedAt: Date
    public let byteSize: Int64

    public init(name: String, isDirectory: Bool, modifiedAt: Date, byteSize: Int64) {
        self.name = name
        self.isDirectory = isDirectory
        self.modifiedAt = modifiedAt
        self.byteSize = byteSize
    }
}

/// 纯排序：不碰文件系统，可在任意平台单测。
public enum LibrarySorter {

    public static func sorted<T>(
        _ values: [T],
        by sort: LibrarySort,
        entry: (T) -> LibrarySortEntry
    ) -> [T] {
        values.sorted { isOrderedBefore(entry($0), entry($1), by: sort) }
    }

    /// 文件夹恒在前；同段内按所选键比较，方向由 `ascending` 决定；
    /// 键值相同时用名称兜底，保证排序结果稳定（列表刷新不会跳来跳去）。
    public static func isOrderedBefore(
        _ lhs: LibrarySortEntry,
        _ rhs: LibrarySortEntry,
        by sort: LibrarySort
    ) -> Bool {
        if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }

        let result: ComparisonResult
        switch sort.key {
        case .name:
            result = compareNames(lhs.name, rhs.name)
        case .modifiedAt:
            result = compare(lhs.modifiedAt, rhs.modifiedAt)
        case .size:
            result = compare(lhs.byteSize, rhs.byteSize)
        }

        if result == .orderedSame {
            return compareNames(lhs.name, rhs.name) == .orderedAscending
        }
        return sort.ascending ? result == .orderedAscending : result == .orderedDescending
    }

    /// 数字感知：`报告 2.pdf` 排在 `报告 10.pdf` 前面。
    static func compareNames(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(rhs, options: [.caseInsensitive, .numeric])
    }

    private static func compare(_ lhs: Date, _ rhs: Date) -> ComparisonResult {
        if lhs == rhs { return .orderedSame }
        return lhs < rhs ? .orderedAscending : .orderedDescending
    }

    private static func compare(_ lhs: Int64, _ rhs: Int64) -> ComparisonResult {
        if lhs == rhs { return .orderedSame }
        return lhs < rhs ? .orderedAscending : .orderedDescending
    }
}
