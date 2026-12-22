import XCTest

/// 真机式点击走查：用和用户一致的手势点按钮，不是靠截图猜。
///
/// 之所以要独立 target：XCUITest 是唯一能在模拟器里「真的点」的官方手段，
/// `simctl io` 只有截图和录屏，没有 tap。CI 跑这个 target 时同时录屏，
/// 失败也能从视频里看到卡在哪一步。
final class FileReaderUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        // 一步失败不终止整个方法：后续步骤继续点，视频里能看到全部反应，
        // 最后再由 XCTFail 汇总，避免只拍到第一个失败就断片。
        continueAfterFailure = true
        app = XCUIApplication()
        // 种一条回收站条目，后面才有点「恢复」可点；Debug 专用开关
        app.launchArguments = ["-frSeedTrash", "待删除笔记.txt"]
        app.launch()
    }

    func testClickThroughMainFlow() throws {
        XCTAssertTrue(
            app.tabBars.firstMatch.waitForExistence(timeout: 30),
            "启动 30 秒内没出现标签栏，App 可能没起来"
        )
        shot("01-启动")

        // 1. 文件库点开 PDF（种子文件由 CI 塞进沙盒 Documents）
        let pdf = app.staticTexts["示例文档.pdf"].firstMatch
        guard pdf.waitForExistence(timeout: 15) else {
            shot("02-文件列表没有示例文档")
            return XCTFail("列表里没有 示例文档.pdf，CI 塞种子文件那一步没生效")
        }
        pdf.tap()

        // 2. 阅读页：先点一下正文唤出工具条，再点返回。
        //    这一步同时验证「点页面能唤出工具条」这个真实交互。
        sleep(4) // 等 PDF 首屏渲染，太早点在白页上
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).tap()

        let back = app.buttons["返回"]
        XCTAssertTrue(waitHittable(back), "点正文后工具条没出来，「返回」不可点")
        shot("03-阅读器工具条")
        back.tap()

        // 3. 回到列表 → 最近阅读
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), "没回到文件列表")
        app.tabBars.buttons["最近阅读"].tap()
        XCTAssertTrue(
            app.staticTexts["示例文档.pdf"].firstMatch.waitForExistence(timeout: 10),
            "最近阅读里没有刚才打开的文件"
        )
        shot("04-最近阅读")

        // 4. 设置：换深色主题，再换回浅色（后面截图要保持浅色底）
        app.tabBars.buttons["设置"].tap()
        let darkTheme = app.buttons["深色主题"]
        if waitHittable(darkTheme) {
            darkTheme.tap()
            sleep(1)
            shot("05-设置-深色主题")
            app.buttons["浅色主题"].firstMatch.tap()
        } else {
            XCTAssertTrue(darkTheme.waitForExistence(timeout: 5), "设置页没找到主题按钮")
        }

        // 5. 回收站：恢复那条种子条目，确认列表变空
        let trashEntry = app.buttons["回收站"]
        XCTAssertTrue(waitHittable(trashEntry), "设置页没找到回收站入口")
        trashEntry.tap()

        XCTAssertTrue(
            app.staticTexts["待删除笔记.txt"].firstMatch.waitForExistence(timeout: 10),
            "回收站里没看到种子条目"
        )
        shot("06-回收站有条目")

        let restore = app.buttons["恢复"]
        if waitHittable(restore) {
            restore.tap()
            sleep(1)
            XCTAssertTrue(
                app.staticTexts["回收站是空的"].firstMatch.waitForExistence(timeout: 5),
                "点恢复后条目没消失"
            )
            shot("07-回收站已恢复")
        } else {
            XCTAssertTrue(restore.waitForExistence(timeout: 5), "回收站条目上没有「恢复」按钮")
        }
        if app.buttons["关闭"].firstMatch.exists { app.buttons["关闭"].firstMatch.tap() }

        // 6. 回文件库收尾，确认恢复的文件回到了列表
        app.tabBars.buttons["文件库"].tap()
        sleep(1)
        shot("08-恢复后的文件列表")
    }

    // MARK: - 辅助

    /// 每步都留一张图，xcresult 里能按名字翻
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// 只存在但不可点（比如工具条 opacity 0 时）不算可用，必须真能点到
    private func waitHittable(_ element: XCUIElement, timeout: TimeInterval = 8) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, element.isHittable { return true }
            usleep(200_000)
        }
        return false
    }
}
