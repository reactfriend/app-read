import Foundation

/// 文档 §8.2：DOCX 字面量编辑。
///
/// 只改 `word/document.xml` 里**单个** `<w:t>` 的文本，跨 run、域代码、被删除文本一律拒绝。
/// 文件级 ZIP 读写通过 `DocxArchiveIO` 注入；ZIPFoundation 尚未接入（见 README）。
public enum DocxLiteralError: Error, Equatable, Sendable {
    case targetNotFound
    case crossRunNotSupported
    case unsupportedContext
    case malformedXML
    case emptyTarget
    case archiveBackendUnavailable

    public var message: String {
        switch self {
        case .targetNotFound:
            return "没有找到要替换的文本"
        case .crossRunNotSupported:
            return "该文本被拆分，无法安全修改"
        case .unsupportedContext:
            return "该位置是域代码或已删除内容，不能直接修改"
        case .malformedXML:
            return "文档结构异常，已放弃修改"
        case .emptyTarget:
            return "目标文本为空"
        case .archiveBackendUnavailable:
            return "暂不支持编辑该文件"
        }
    }
}

public enum DocxXMLEditor {

    public struct Replacement: Equatable, Sendable {
        public let xml: String
        public let replacedCount: Int
    }

    /// 在 `word/document.xml` 文本中替换第一处命中的字面量。
    /// - Note: 仅替换一处。多处命中时由调用方决定是否再次调用。
    public static func replaceLiteral(
        in xml: String,
        target: String,
        replacement: String
    ) throws -> Replacement {
        guard !target.isEmpty else { throw DocxLiteralError.emptyTarget }

        let nodes = scanTextNodes(in: xml)
        guard !nodes.isEmpty else { throw DocxLiteralError.malformedXML }

        // 拼接可见文本并记录每个节点在拼接串中的区间
        var visible = ""
        var spans: [(nodeIndex: Int, start: Int, end: Int)] = []
        for (index, node) in nodes.enumerated() {
            let start = visible.count
            visible += node.decoded
            spans.append((index, start, visible.count))
        }

        guard let match = visible.range(of: target) else { throw DocxLiteralError.targetNotFound }
        let matchStart = visible.distance(from: visible.startIndex, to: match.lowerBound)
        let matchEnd = visible.distance(from: visible.startIndex, to: match.upperBound)

        let hitSpans = spans.filter { $0.start < matchEnd && $0.end > matchStart }
        guard let firstSpan = hitSpans.first else { throw DocxLiteralError.targetNotFound }

        if hitSpans.count > 1 { throw DocxLiteralError.crossRunNotSupported }
        let node = nodes[firstSpan.nodeIndex]
        if node.isForbidden { throw DocxLiteralError.unsupportedContext }
        guard let innerRange = node.innerRange else { throw DocxLiteralError.unsupportedContext }

        let localStart = matchStart - firstSpan.start
        let localEnd = matchEnd - firstSpan.start
        let local = node.decoded
        guard localStart >= 0, localEnd <= local.count else { throw DocxLiteralError.malformedXML }

        let prefix = String(local.prefix(localStart))
        let suffix = String(local.dropFirst(localEnd))
        let newText = prefix + escape(replacement) + suffix

        var output = xml
        output.replaceSubrange(innerRange, with: newText)
        return Replacement(xml: output, replacedCount: 1)
    }

    /// 拼出文档可见文本（用于校验替换结果、做全文搜索的基础）。
    public static func visibleText(in xml: String) -> String {
        scanTextNodes(in: xml).filter { !$0.isForbidden }.map(\.decoded).joined()
    }

    // MARK: - 扫描

    struct TextNode {
        let innerRange: Range<String.Index>?
        let decoded: String
        let isForbidden: Bool
    }

    static func scanTextNodes(in xml: String) -> [TextNode] {
        var nodes: [TextNode] = []
        nodes.append(contentsOf: scan(tag: "<w:t", closingTag: "</w:t>", in: xml, forbidden: false))
        nodes.append(contentsOf: scan(tag: "<w:instrText", closingTag: "</w:instrText>", in: xml, forbidden: true))
        nodes.append(contentsOf: scan(tag: "<w:delText", closingTag: "</w:delText>", in: xml, forbidden: true))
        return nodes.sorted { lhs, rhs in
            let l = lhs.innerRange?.lowerBound ?? xml.startIndex
            let r = rhs.innerRange?.lowerBound ?? xml.startIndex
            return l < r
        }
    }

    private static func scan(
        tag: String,
        closingTag: String,
        in xml: String,
        forbidden: Bool
    ) -> [TextNode] {
        var result: [TextNode] = []
        var searchStart = xml.startIndex

        while let tagRange = xml.range(of: tag, range: searchStart..<xml.endIndex) {
            let afterTag = tagRange.upperBound
            // 排除 <w:tab/ >、<w:tbl> 这类同前缀标签
            guard afterTag < xml.endIndex else { break }
            let next = xml[afterTag]
            guard next == ">" || next == "/" || next.isWhitespace else {
                searchStart = afterTag
                continue
            }

            guard let gt = xml.range(of: ">", range: afterTag..<xml.endIndex) else { break }
            let isSelfClosing = xml[xml.index(before: gt.lowerBound)] == "/"

            if isSelfClosing {
                result.append(TextNode(innerRange: nil, decoded: "", isForbidden: forbidden))
                searchStart = gt.upperBound
                continue
            }

            guard let closing = xml.range(of: closingTag, range: gt.upperBound..<xml.endIndex) else { break }
            let innerRange = gt.upperBound..<closing.lowerBound
            let raw = String(xml[innerRange])
            result.append(TextNode(innerRange: innerRange, decoded: unescape(raw), isForbidden: forbidden))
            searchStart = closing.upperBound
        }
        return result
    }

    // MARK: - 转义

    static func unescape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

// MARK: - 文件级

/// 解包 / 打包 `word/document.xml` 的抽象。ZIPFoundation 接入前由 `UnavailableDocxArchiveIO` 占位。
public protocol DocxArchiveIO: AnyObject, Sendable {
    func readDocumentXML() throws -> String
    func writeDocumentXML(_ xml: String) throws
}

public final class UnavailableDocxArchiveIO: DocxArchiveIO {
    public init() {}
    public func readDocumentXML() throws -> String { throw DocxLiteralError.archiveBackendUnavailable }
    public func writeDocumentXML(_ xml: String) throws { throw DocxLiteralError.archiveBackendUnavailable }
}

public actor DocxLiteralEditor {

    private let io: DocxArchiveIO

    public init(io: DocxArchiveIO) {
        self.io = io
    }

    /// 读出 → 单点替换 → 写回。任一步失败都不落盘。
    @discardableResult
    public func replace(target: String, with replacement: String) throws -> Int {
        let xml = try io.readDocumentXML()
        let result = try DocxXMLEditor.replaceLiteral(in: xml, target: target, replacement: replacement)
        try io.writeDocumentXML(result.xml)
        return result.replacedCount
    }
}