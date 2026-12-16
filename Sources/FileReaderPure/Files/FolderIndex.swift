import Foundation

/// 一个可选作移动目标的文件夹。`depth` 用于 UI 缩进，`relativePath` 用于面包屑式说明。
public struct FolderNode: Identifiable, Equatable, Hashable, Sendable {
    public let url: URL
    public let name: String
    public let relativePath: String
    public let depth: Int

    public var id: URL { url }

    public init(url: URL, relativePath: String, depth: Int) {
        self.url = url
        self.name = url.lastPathComponent
        self.relativePath = relativePath
        self.depth = depth
    }
}

/// 文件库的文件夹树索引（只读），供「移动到」选择器使用。
///
/// 排除规则在**选择器数据源**就生效，不等到 `moveItem` 才拦：
/// 把自己和自己的身体（子孙）从候选里剔掉，用户看不到点不到。
public enum FolderIndex {

    /// 根目录 + 全部子文件夹（不跳隐藏目录，所以 `.trash` 天然不在列表里）。
    public static func folders(
        in root: URL,
        excluding excluded: [URL] = [],
        maxDepth: Int = 12,
        fileManager: FileManager = .default
    ) -> [FolderNode] {
        var result: [FolderNode] = [
            FolderNode(url: root, relativePath: "", depth: 0)
        ]
        var queue: [(url: URL, depth: Int)] = [(root, 0)]

        while !queue.isEmpty {
            let (directory, depth) = queue.removeFirst()
            guard depth < maxDepth else { continue }
            let children = (try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []

            for child in children {
                guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                    continue
                }
                let isExcluded = excluded.contains { PathRelation.isSameOrDescendant(child, of: $0) }
                guard !isExcluded else { continue }

                result.append(FolderNode(
                    url: child,
                    relativePath: PathRelation.relativePath(of: child, in: root),
                    depth: depth + 1
                ))
                queue.append((child, depth + 1))
            }
        }

        return result.sorted {
            $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        }
    }
}