import XCTest
@testable import FileReaderCore

/// 依赖 SwiftData / PDFKit 的用例：只能在 macOS 上跑。
final class PendingAnnotationSyncTests: XCTestCase {

    func testRecordEditAccumulatesAndPrefixSummary() {
        let record = PendingAnnotationSync(relativePath: "报告/a.pdf")
        record.recordEdit(added: 2)
        record.recordEdit(updated: 1, deleted: 1)

        XCTAssertTrue(record.hasUnsavedChanges)
        XCTAssertEqual(record.pendingCount, 4)
        XCTAssertEqual(record.summary, "新增 2 · 修改 1 · 删除 1")
    }

    func testExitDialogTitle() {
        let record = PendingAnnotationSync(relativePath: "报告/a.pdf")
        record.recordEdit(updated: 3)
        XCTAssertEqual(record.exitDialogTitle, "有 3 处批注修改尚未保存到文件")
    }

    func testMarkSavedClears() {
        let record = PendingAnnotationSync(relativePath: "报告/a.pdf")
        record.recordEdit(added: 1)
        record.markSaved()
        XCTAssertFalse(record.hasUnsavedChanges)
        XCTAssertEqual(record.pendingCount, 0)
        XCTAssertEqual(record.summary, "无改动")
    }

    func testCrashOutcomeDiscardsAndReportsCount() {
        let record = PendingAnnotationSync(relativePath: "报告/a.pdf")
        record.recordEdit(deleted: 2)
        let outcome = PendingAnnotationRecovery.outcome(for: record)
        XCTAssertEqual(outcome, .discardedByCrash(count: 2))
        XCTAssertFalse(record.hasUnsavedChanges)
        XCTAssertEqual(PendingAnnotationRecovery.message(for: outcome), "上次有批注修改未保存，已丢弃")
    }

    func testNoOutcomeWhenClean() {
        let record = PendingAnnotationSync(relativePath: "报告/a.pdf")
        XCTAssertEqual(PendingAnnotationRecovery.outcome(for: record), .none)
        let none = PendingAnnotationRecovery.outcome(for: nil)
        XCTAssertEqual(none, .none)
        XCTAssertNil(PendingAnnotationRecovery.message(for: none))
    }
}

/// 三档翻页到 PDF 的映射文案在 Core 层（`PageModeMapping`），所以要 PDFKit 环境。
final class PageModeMappingTests: XCTestCase {

    func testPageTurnModePDFMapping() {
        XCTAssertEqual(PageTurnMode.auto.pdfCapabilityNote?.contains("连续") ?? false, true)
        XCTAssertEqual(PageTurnMode.page.pdfCapabilityNote?.contains("单页") ?? false, true)
    }
}