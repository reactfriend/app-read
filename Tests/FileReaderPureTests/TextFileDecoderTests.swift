import Testing
import Foundation
@testable import FileReaderPure

/// B19：TXT 解码与分页算数。纯逻辑，Windows 上可跑。
struct TextFileDecoderTests {

    @Test func decodesUTF8() {
        let text = "第一行\n第二行 with ASCII\n"
        #expect(TextFileDecoder.decode(Data(text.utf8)) == text)
    }

    @Test func stripsUTF8BOM() {
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data("标题".utf8))
        let decoded = TextFileDecoder.decode(data)
        #expect(decoded == "标题", "带 BOM 的 UTF-8 不该把 BOM 显示成正文第一格")
        #expect(decoded?.unicodeScalars.first != "\u{FEFF}")
    }

    @Test func decodesUTF16() throws {
        let text = "UTF-16 正文"
        let data = try #require(text.data(using: .utf16))
        #expect(TextFileDecoder.decode(data) == text)
    }

    @Test func emptyDataIsEmptyString() {
        #expect(TextFileDecoder.decode(Data()) == "")
    }

    @Test func missingFileReturnsNil() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fr-missing-\(UUID().uuidString).txt")
        #expect(TextFileDecoder.text(at: url) == nil)
    }

    @Test func strippingBOMHandlesRepeatedBOMs() {
        #expect(TextFileDecoder.strippingBOM("\u{FEFF}\u{FEFF}正文") == "正文")
        #expect(TextFileDecoder.strippingBOM("正文") == "正文")
    }
}

/// B19：分页结果必须首尾相接、不重不漏。
struct TXTPageMathTests {

    @Test func rangesAreContiguous() {
        let ranges = TXTPageMath.ranges(pageLengths: [3, 4, 1])
        #expect(ranges.map(\.location) == [0, 3, 7])
        #expect(ranges.map(\.length) == [3, 4, 1])
    }

    @Test func zeroOrNegativeLengthsAreDropped() {
        // 页高太小量出 0：不能让它变成「零长度页」，否则一直翻都在原页
        let ranges = TXTPageMath.ranges(pageLengths: [0, -2, 5])
        #expect(ranges.count == 1)
        #expect(ranges[0] == NSRange(location: 0, length: 5))
    }

    @Test func emptyInputStillHasOnePage() {
        let ranges = TXTPageMath.ranges(pageLengths: [])
        #expect(ranges == [NSRange(location: 0, length: 0)])
    }

    @Test func pageIndexMapsLocationToPage() {
        let ranges = TXTPageMath.ranges(pageLengths: [10, 10, 5])
        #expect(TXTPageMath.pageIndex(forLocation: 0, in: ranges) == 0)
        #expect(TXTPageMath.pageIndex(forLocation: 9, in: ranges) == 0)
        #expect(TXTPageMath.pageIndex(forLocation: 10, in: ranges) == 1)
        #expect(TXTPageMath.pageIndex(forLocation: 24, in: ranges) == 2)
        // 越界落到最后一页，不返回不存在的页
        #expect(TXTPageMath.pageIndex(forLocation: 999, in: ranges) == 2)
    }
}
