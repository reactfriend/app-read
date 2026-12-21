import Testing
import Foundation
@testable import FileReaderPure

/// 文档 §3 / §8.1：文件打开路由。纯逻辑，可在 Windows 上跑。
struct FileRouteTests {

    private func route(_ ext: String?) -> FileRoute {
        FileRoute.resolve(pathExtension: ext)
    }

    @Test func pdfGoesToPDFReader() {
        #expect(route("pdf") == .pdf)
        #expect(route("PDF") == .pdf)
    }

    @Test func officeGoesToQuickLook() {
        for ext in ["docx", "doc", "xlsx", "xls", "pptx", "ppt", "csv"] {
            #expect(route(ext) == .quickLook, "\(ext) 应走 QuickLook")
        }
    }

    @Test func textGoesToQuickLookInV1() {
        // P0 阶段 TXT 先走 QuickLook；TextKit 2 阅读器是 P1，换实现时改这里。
        #expect(route("txt") == .quickLook)
        #expect(route("md") == .quickLook)
    }

    @Test func kindleFormatsAreUnsupported() {
        // EPUB 已接 Readium（见 EpubRouteTests）；Kindle 三种等 Foliate-js
        for ext in ["mobi", "azw", "azw3", "fb2"] {
            #expect(route(ext) == .book, "\(ext) 应进未支持提示")
        }
    }

    @Test func zipIsArchive() {
        #expect(route("zip") == .archive)
        #expect(route("ZIP") == .archive)
    }

    @Test func unknownAndEmptyFallBackToQuickLook() {
        #expect(route(nil) == .quickLook)
        #expect(route("") == .quickLook)
        #expect(route("xyz") == .quickLook)
    }

    @Test func resolveFromURL() {
        let url = URL(fileURLWithPath: "/tmp/合同 v2.DOCX")
        #expect(FileRoute.resolve(for: url) == .quickLook)
        #expect(FileRoute.resolve(for: URL(fileURLWithPath: "/tmp/书.pdf")) == .pdf)
    }
}