import Foundation

/// 全局搜索（文档 §5：跨目录、大小写不敏感，文件名优先，其次内容）。
///
/// 纯逻辑层只做「匹配与取片段」这件事：内容是调用方按需读出来的
/// （纯文本直接读，PDF 由 Core 的 `PDFTextExtractor` 抽），
/// 这样搜索规则可以脱离文件系统单测。
public struct SearchCandidate: Hashable, Sendable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool

    public init(url: URL, name: String, isDirectory: Bool) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
    }
}

public struct SearchHit: Identifiable, Hashable, Sendable {
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    /// 命中在文件名上时为 true；为 false 表示只在内容里命中
    public let matchedInName: Bool
    /// 内容命中时的上下文片段，文件名命中为 nil
    public let snippet: String?
    /// 相对库根的路径，用于结果行显示位置
    public let relativePath: String

    public var id: URL { url }

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        matchedInName: Bool,
        snippet: String?,
        relativePath: String
    ) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.matchedInName = matchedInName
        self.snippet = snippet
        self.relativePath = relativePath
    }
}

public enum LibrarySearch {

    /// 片段前后各留多少个字符
    public static let snippetRadius = 24

    /// 查询串归一：去首尾空白。空串表示「没在搜」。
    public static func normalized(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func matchesName(_ name: String, query: String) -> Bool {
        let q = normalized(query)
        guard !q.isEmpty else { return false }
        return name.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// 取命中上下文。把换行/连续空白压成单空格，避免片段里出现一堆空行。
    public static func snippet(
        in text: String,
        query: String,
        radius: Int = snippetRadius
    ) -> String? {
        let q = normalized(query)
        guard !q.isEmpty else { return nil }

        let collapsed = collapseWhitespace(text)
        guard let range = collapsed.range(
            of: q,
            options: [.caseInsensitive, .diacriticInsensitive]
        ) else { return nil }

        let characters = Array(collapsed)
        let start = collapsed.distance(from: collapsed.startIndex, to: range.lowerBound)
        let end = collapsed.distance(from: collapsed.startIndex, to: range.upperBound)
        let lower = max(0, start - max(0, radius))
        let upper = min(characters.count, end + max(0, radius))

        var result = String(characters[lower..<upper])
        if lower > 0 { result = "…" + result }
        if upper < characters.count { result += "…" }
        return result
    }

    public static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// 逐个候选判定，命中数达到 `limit` 就停（文档 §4.2：结果上限 300）。
    ///
    /// - Parameter content: 按需取文件文本；文件夹不会调用。返回 nil 表示该文件不参与内容搜索。
    public static func search(
        _ query: String,
        in candidates: [SearchCandidate],
        limit: Int = ImportLimits.maxBookmarkOrSearchResults,
        rootURL: URL? = nil,
        content: ((URL) -> String?)? = nil
    ) -> [SearchHit] {
        let q = normalized(query)
        guard !q.isEmpty, limit > 0 else { return [] }

        var hits: [SearchHit] = []
        for candidate in candidates {
            if hits.count >= limit { break }

            let relativePath = rootURL.map {
                PathRelation.relativePath(of: candidate.url, in: $0)
            } ?? candidate.name

            if matchesName(candidate.name, query: q) {
                hits.append(
                    SearchHit(
                        url: candidate.url,
                        name: candidate.name,
                        isDirectory: candidate.isDirectory,
                        matchedInName: true,
                        snippet: nil,
                        relativePath: relativePath
                    )
                )
                continue
            }

            guard !candidate.isDirectory,
                  let content,
                  let text = content(candidate.url),
                  let snippet = snippet(in: text, query: q) else { continue }

            hits.append(
                SearchHit(
                    url: candidate.url,
                    name: candidate.name,
                    isDirectory: candidate.isDirectory,
                    matchedInName: false,
                    snippet: snippet,
                    relativePath: relativePath
                )
            )
        }
        return hits
    }
}
