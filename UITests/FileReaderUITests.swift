import XCTest

/// 真机式点击走查：用和用户一致的手势点按钮，不是靠截图猜。
///
/// 之所以要独立 target：XCUITest 是唯一能在模拟器里「真的点」的官方手段，
/// `simctl io` 只有截图和录屏，没有 tap。CI 跑这个 target 时同时录屏，
/// 失败也能从视频里看到卡在哪一步。
///
/// 注意：`XCUIApplication` / `XCUIElement` 在新 SDK 上标了 `@MainActor`，
/// 测试方法和辅助方法都必须标 `@MainActor`，否则编译报
/// "main actor-isolated property can not be referenced from a nonisolated context"。
final class FileReaderUITests: XCTestCase {

    override func setUpWithError() throws {
        // 一步失败不终止整个方法：后续步骤继续点，视频里能看到全部反应，
        // 最后再汇总失败，避免只拍到第一个失败就断片。
        continueAfterFailure = true
    }

    @MainActor
    func testClickThroughMainFlow() throws {
        let app = XCUIApplication()
        // 种一条回收站条目，后面才有点「恢复」可点；Debug 专用开关
        app.launchArguments = ["-frSeedTrash", "待删除笔记.txt"]
        app.launch()

        XCTAssertTrue(
            app.tabBars.firstMatch.waitForExistence(timeout: 30),
            "启动 30 秒内没出现标签栏，App 可能没起来"
        )
        shot(app, "01-启动")

        // 1. 文件库点开 PDF（种子文件由 CI 塞进沙盒 Documents）
        let pdf = app.staticTexts["示例文档.pdf"].firstMatch
        guard pdf.waitForExistence(timeout: 15) else {
            shot(app, "02-文件列表没有示例文档")
            return XCTFail("列表里没有 示例文档.pdf，CI 塞种子文件那一步没生效")
        }
        pdf.tap()

        // 1b. 打开瞬间不能先闪一帧「无法打开 / 这个 PDF 可能已损坏」。
        // 录屏 03:57 实测过这个假错误态：document 还没解析完时被当成「已损坏」渲染了。
        var sawFailureFlash = false
        for _ in 0..<12 {
            if app.staticTexts["无法打开"].exists {
                sawFailureFlash = true
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertFalse(
            sawFailureFlash,
            "打开正常 PDF 时闪出了「无法打开」占位\n\(app.debugDescription)"
        )

        // 2. 阅读页：工具条默认展开（一进来就能退出），点正文收起、再点展开。
        sleep(4) // 等 PDF 首屏渲染，太早点在白页上
        let back = app.buttons["返回"]
        XCTAssertTrue(waitHittable(back), "打开阅读器后工具条应默认展开，「返回」却不可点\n\(app.debugDescription)")
        let outlineButton = app.buttons["目录"].firstMatch
        shot(app, "02-阅读器工具条展开")

        let body = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        let textSettingsButton = app.buttons["字号大小"]
        body.tap()
        sleep(1)
        // 先留证据再断言：失败时也有一张图说明当时工具条到底长什么样
        shot(app, "03-阅读器工具条收起")
        // 2026-12-30 布局：点正文只收底部「其他功能」；顶部返回/目录/搜索/书签长期固定
        XCTAssertFalse(
            waitHittable(textSettingsButton, timeout: 2),
            "点正文后底部工具条应收起，「字号大小」却仍可点\n\(app.debugDescription)"
        )
        XCTAssertTrue(
            waitHittable(back, timeout: 2),
            "顶部栏是长期固定的，收起底部工具条后「返回」不应跟着消失\n\(app.debugDescription)"
        )
        XCTAssertTrue(
            waitHittable(outlineButton, timeout: 2),
            "顶部栏是长期固定的，「目录」不应跟着底部工具条一起收起\n\(app.debugDescription)"
        )

        body.tap()
        sleep(1)
        shot(app, "03b-阅读器工具条再展开")
        XCTAssertTrue(
            waitHittable(textSettingsButton),
            "再点正文底部工具条应重新展开，「字号大小」不可点\n\(app.debugDescription)"
        )

        // 2b. 工具条新项：目录 / 书签（不弹键盘的先做）/ 搜索（需求第 5 条）
        // 三项都在顶部固定栏，不用先点正文把它叫出来
        let outline = outlineButton
        XCTAssertTrue(waitHittable(outline), "工具条上没有「目录」")
        outline.tap()
        XCTAssertTrue(
            app.navigationBars["目录"].waitForExistence(timeout: 8),
            "点「目录」没打开目录面板\n\(app.debugDescription)"
        )
        shot(app, "03c-目录面板")
        closePanel(app, name: "目录")

        // 书签排在搜索前面：搜索要弹键盘，键盘会盖住底部工具条，后面再点工具条就点不到了
        let bookmark = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "书签")).firstMatch
        XCTAssertTrue(waitHittable(bookmark), "工具条上没有「书签」\n\(app.debugDescription)")
        bookmark.tap()
        let addBookmark = app.buttons["加书签"]
        XCTAssertTrue(waitHittable(addBookmark), "书签面板里没有「加书签」\n\(app.debugDescription)")
        addBookmark.tap()
        XCTAssertTrue(
            waitHittable(app.buttons["移除当前页"], timeout: 5),
            "点「加书签」后按钮没翻成「移除当前页」\n\(app.debugDescription)"
        )
        XCTAssertTrue(
            elementBeginning(with: "第 1 页", in: app).waitForExistence(timeout: 5),
            "加书签后列表里没有第 1 页\n\(app.debugDescription)"
        )
        shot(app, "03e-书签面板")
        closePanel(app, name: "书签")

        let search = app.buttons["搜索"]
        XCTAssertTrue(waitHittable(search), "工具条上没有「搜索」")
        search.tap()
        let searchField = app.searchFields.firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 8), "搜索面板没有输入框")
        searchField.tap()
        searchField.typeText("FileReader")
        // 示例 PDF 的正文就是「FileReader sample PDF」，第一页必须命中
        let hit = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "第 1 页")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 10), "搜索没有命中第 1 页\n\(app.debugDescription)")
        shot(app, "03d-搜索命中")
        // 搜索态下导航栏「完成」被搜索框顶掉，点命中行本身就会跳页并关面板
        hit.tap()
        sleep(1)
        XCTAssertFalse(app.navigationBars["搜索"].exists, "点命中行后搜索面板没关")

        back.tap()

        // 2c. TXT：原生分页阅读（B19）——页码胶囊、点右侧翻页、跳页回来
        sleep(1)
        let txt = app.staticTexts["示例笔记.txt"].firstMatch
        XCTAssertTrue(txt.waitForExistence(timeout: 10), "列表里没有 示例笔记.txt\n\(app.debugDescription)")
        txt.tap()
        sleep(2)

        let pageOne = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第 1 页，共")).firstMatch
        XCTAssertTrue(
            waitHittable(pageOne, timeout: 10),
            "TXT 阅读器没有「第 1 页，共 N 页」页码胶囊\n\(app.debugDescription)"
        )
        shot(app, "03h-文本阅读器")

        // 点右侧三分之一：翻到下一页。种子文本 80 段，绝不止一页
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        sleep(1)
        let pageTwo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第 2 页，共")).firstMatch
        XCTAssertTrue(
            pageTwo.waitForExistence(timeout: 5),
            "点右侧没有翻到第 2 页\n\(app.debugDescription)"
        )
        shot(app, "03i-文本阅读器第2页")

        // 点页码胶囊跳回第 1 页：输入 1 → 跳转
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第 2 页，共")).firstMatch.tap()
        let jumpField = app.alerts.textFields.firstMatch
        XCTAssertTrue(jumpField.waitForExistence(timeout: 5), "点页码胶囊没弹出跳页输入框\n\(app.debugDescription)")
        jumpField.tap()
        jumpField.typeText("1")
        app.alerts.buttons["跳转"].firstMatch.tap()
        sleep(1)
        XCTAssertTrue(
            waitHittable(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第 1 页，共")).firstMatch, timeout: 5),
            "跳页后页码没回到第 1 页\n\(app.debugDescription)"
        )
        shot(app, "03j-文本阅读器跳页回第1页")

        // 2c-1. 朗读（T8 / U6）：入口在工具条内，点一下开始、同一格变成「停止朗读」
        let listenButton = app.buttons["朗读本页"].firstMatch
        XCTAssertTrue(waitHittable(listenButton), "TXT 工具条没有「朗读本页」\n\(app.debugDescription)")
        listenButton.tap()
        let stopListen = app.buttons["停止朗读"].firstMatch
        XCTAssertTrue(
            stopListen.waitForExistence(timeout: 6),
            "点了朗读后工具条没变成「停止朗读」\n\(app.debugDescription)"
        )
        shot(app, "03n1-朗读中")
        stopListen.tap()
        XCTAssertTrue(
            app.buttons["朗读本页"].firstMatch.waitForExistence(timeout: 6),
            "停止朗读后工具条没回到「朗读本页」\n\(app.debugDescription)"
        )

        // 2c-1b. 顶部进度可配（U4）：隐藏 → 页码胶囊消失；改回页码 → 回来
        let sizeButtonForProgress = app.buttons["字号大小"].firstMatch
        XCTAssertTrue(waitHittable(sizeButtonForProgress), "TXT 工具条没有「字号大小」入口\n\(app.debugDescription)")
        sizeButtonForProgress.tap()
        let hideProgress = app.buttons["隐藏"].firstMatch
        XCTAssertTrue(waitHittable(hideProgress), "字号面板没有「进度」选项里的「隐藏」\n\(app.debugDescription)")
        hideProgress.tap()
        app.buttons["完成"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第 1 页，共")).count,
            0,
            "选了「隐藏」后页码胶囊还在\n\(app.debugDescription)"
        )
        shot(app, "03n2-进度已隐藏")

        sizeButtonForProgress.tap()
        let pageProgress = app.buttons["页码"].firstMatch
        XCTAssertTrue(waitHittable(pageProgress), "字号面板没有「进度」选项里的「页码」\n\(app.debugDescription)")
        pageProgress.tap()
        app.buttons["完成"].firstMatch.tap()
        sleep(1)
        XCTAssertTrue(
            waitHittable(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第 1 页，共")).firstMatch, timeout: 6),
            "改回「页码」后页码胶囊没有恢复\n\(app.debugDescription)"
        )

        // 2c-2. 长按选句（U2）：先选内容 → 浮层选动作，不必先切画线模式
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
            .press(forDuration: 0.8)
        let sentenceAction = app.buttons["画线这一段"].firstMatch
        XCTAssertTrue(
            sentenceAction.waitForExistence(timeout: 5),
            "长按正文没有弹出选句动作（画线这一段 / 复制 / 在书内搜索）\n\(app.debugDescription)"
        )
        shot(app, "03l2-长按选句")
        // T7 的默认关必须能从界面上验：没开过开关时，选句面板里不该有「问 AI」这一项
        XCTAssertFalse(app.buttons["问 AI"].exists, "默认关闭时选中面板不该出现「问 AI」")
        app.buttons["取消"].firstMatch.tap()
        sleep(1)

        // 2c-3. 字号与版式面板（U5 样张实时重排 + U3 一键版式）
        let sizeButton = app.buttons["字号大小"].firstMatch
        XCTAssertTrue(waitHittable(sizeButton), "TXT 工具条没有「字号大小」入口\n\(app.debugDescription)")
        sizeButton.tap()
        XCTAssertTrue(
            app.staticTexts["样张（改动立刻生效）"].firstMatch.waitForExistence(timeout: 8),
            "字号面板顶部没有样张预览\n\(app.debugDescription)"
        )
        shot(app, "03l3-字号面板样张")

        let largePreset = app.buttons["特大字版式"].firstMatch
        XCTAssertTrue(waitHittable(largePreset), "字号面板没有版式预设")

        // U3：四档版式逐档截图，观感差异要能从证据里看出来，不靠猜
        let presets = ["紧凑版式", "标准版式", "大字版式", "特大字版式"]
        for (index, title) in presets.enumerated() {
            let preset = app.buttons[title].firstMatch
            XCTAssertTrue(waitHittable(preset), "字号面板没有「\(title)」")
            preset.tap()
            sleep(1)
            XCTAssertTrue(preset.isSelected, "点「\(title)」后预设没有进入选中态")
            shot(app, "03l4-\(index + 1)\(title)")
        }

        // 走查后半段仍按标准字号断言页码，这里恢复标准版式再退出
        let standardPreset = app.buttons["标准版式"].firstMatch
        XCTAssertTrue(waitHittable(standardPreset), "字号面板没有「标准」版式")
        standardPreset.tap()
        sleep(1)
        XCTAssertTrue(standardPreset.isSelected, "恢复「标准」版式失败")
        app.buttons["完成"].firstMatch.tap()
        sleep(1)

        // 2d. 目录（需求：工具条含「目录」）：整页列表，点一行跳过去
        let outlineButton = app.buttons["目录"].firstMatch
        XCTAssertTrue(waitHittable(outlineButton), "TXT 工具条没有「目录」\n\(app.debugDescription)")
        outlineButton.tap()
        XCTAssertTrue(
            buttonBeginning(with: "目录第 1 页", in: app).waitForExistence(timeout: 5),
            "目录面板没有列出页码\n\(app.debugDescription)"
        )
        shot(app, "03k-文本目录")
        buttonBeginning(with: "目录第 2 页", in: app).tap()
        sleep(1)
        XCTAssertTrue(
            waitHittable(
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "第 2 页，共")).firstMatch,
                timeout: 5
            ),
            "目录点第 2 页没有跳过去\n\(app.debugDescription)"
        )

        // 2e. 画线（需求：工具条含「画线」）：开模式 → 点一段 → 提示已画线 → 再点取消
        let highlightToggle = app.buttons["画线"].firstMatch
        XCTAssertTrue(waitHittable(highlightToggle), "TXT 工具条没有「画线」\n\(app.debugDescription)")
        highlightToggle.tap()
        // 现在停在第 2 页，这里只要求「本页有段落热区」，不假定是哪一段
        let paragraph = app.buttons
            .matching(NSPredicate(format: "label MATCHES %@", "第 [0-9]+ 段"))
            .firstMatch
        XCTAssertTrue(waitHittable(paragraph), "画线模式没有出现段落热区\n\(app.debugDescription)")
        shot(app, "03l-画线模式")
        // U2 落点精度：点第 N 段，提示里必须也是第 N 段（不是「附近某段」）
        let tappedNumber = paragraph.label.filter(\.isNumber)
        XCTAssertFalse(tappedNumber.isEmpty, "段落热区的无障碍标签里没有段号：\(paragraph.label)")
        paragraph.tap()
        XCTAssertTrue(
            elementBeginning(with: "已画线：第 \(tappedNumber) 段", in: app).waitForExistence(timeout: 5),
            "点第 \(tappedNumber) 段后提示不是同一段（落点偏了）\n\(app.debugDescription)"
        )
        shot(app, "03m-画线已画")
        paragraph.tap()
        XCTAssertTrue(
            elementBeginning(with: "已取消画线：第 \(tappedNumber) 段", in: app).waitForExistence(timeout: 5),
            "再点第 \(tappedNumber) 段没有取消画线\n\(app.debugDescription)"
        )
        // 关掉画线模式，后面的走查回到普通翻页
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "画线（已开启")).firstMatch.tap()
        sleep(1)

        app.buttons["返回"].firstMatch.tap()
        sleep(1)

        // 3. 回列表：居中「新增」弹窗 → 新增文件（需求第 6 条）
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), "没回到文件列表")
        let add = app.buttons["新增"]
        XCTAssertTrue(waitHittable(add), "文件库工具栏没有「新增」")
        add.tap()
        XCTAssertTrue(
            app.staticTexts["新增文件夹"].waitForExistence(timeout: 5),
            "「新增」没有打开居中弹窗\n\(app.debugDescription)"
        )
        shot(app, "03f-新增居中弹窗")

        let newFile = buttonBeginning(with: "新增文件", in: app)
        XCTAssertTrue(waitHittable(newFile), "居中弹窗里没有「新增文件」")
        newFile.tap()

        let nameField = app.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), "新建文件没有名称输入框")
        nameField.tap()
        nameField.typeText("走查笔记.txt")
        app.alerts.buttons["创建"].firstMatch.tap()
        XCTAssertTrue(
            elementBeginning(with: "走查笔记.txt", in: app).waitForExistence(timeout: 10),
            "新建的文件没有出现在列表里\n\(app.debugDescription)"
        )
        shot(app, "03g-新建文件完成")

        // 4. 最近阅读
        app.tabBars.buttons["最近阅读"].tap()
        XCTAssertTrue(
            app.staticTexts["示例文档.pdf"].firstMatch.waitForExistence(timeout: 10),
            "最近阅读里没有刚才打开的文件"
        )
        shot(app, "04-最近阅读")

        // 5. 设置：现在分「回收站 / 文本设置 / 关于」三列，主题在「文本设置」子页里
        app.tabBars.buttons["设置"].tap()
        let textSettings = buttonBeginning(with: "文本设置", in: app)
        XCTAssertTrue(scrollToHittable(textSettings, in: app), "设置页没找到「文本设置」入口")
        textSettings.tap()

        let darkTheme = app.buttons["深色主题"]
        if scrollToHittable(darkTheme, in: app) {
            darkTheme.tap()
            sleep(1)
            shot(app, "05-文本设置-深色主题")
            let lightTheme = app.buttons["浅色主题"].firstMatch
            if scrollToHittable(lightTheme, in: app) { lightTheme.tap() }
        } else {
            XCTAssertTrue(darkTheme.waitForExistence(timeout: 5), "文本设置页没找到主题按钮")
        }
        // 回设置根页：导航返回按钮的文字是上一页标题
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // 5b. 问 AI（T7）：开关必须默认关，且页面里没有任何「已开启」的状态
        let aiEntry = buttonBeginning(with: "问 AI", in: app)
        XCTAssertTrue(scrollToHittable(aiEntry, in: app), "设置页没找到「问 AI」入口")
        aiEntry.tap()
        let aiToggle = app.switches["ai.enableToggle"].firstMatch
        XCTAssertTrue(aiToggle.waitForExistence(timeout: 6), "问 AI 页没找到开关")
        XCTAssertEqual(aiToggle.value as? String, "0", "问 AI 开关默认必须是关")
        XCTAssertTrue(
            app.staticTexts["「问 AI」已关闭"].firstMatch.exists,
            "关闭状态下没显示「「问 AI」已关闭」\n\(app.debugDescription)"
        )
        shot(app, "05b-问AI默认关闭")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // 6. 回收站：批量选择 → 恢复（需求第 10 条：复选框 + 批量恢复/删除）
        let trashEntry = buttonBeginning(with: "回收站", in: app)
        XCTAssertTrue(scrollToHittable(trashEntry, in: app), "设置页没找到回收站入口")
        trashEntry.tap()

        let entryRow = elementBeginning(with: "待删除笔记.txt", in: app)
        XCTAssertTrue(entryRow.waitForExistence(timeout: 10), "回收站里没看到种子条目")
        shot(app, "06-回收站有条目")

        let select = app.buttons["选择"].firstMatch
        XCTAssertTrue(waitHittable(select), "回收站没有「选择」")
        select.tap()
        XCTAssertTrue(waitHittable(app.buttons["全选"]), "进入选择后没有「全选」")
        shot(app, "06b-回收站选择态")

        // 未勾选时批量按钮应当是禁用的
        let batchRestore = app.buttons["恢复"].firstMatch
        XCTAssertTrue(batchRestore.exists, "批量条上没有「恢复」")
        XCTAssertFalse(batchRestore.isEnabled, "没勾选任何条目时「恢复」不该可点")

        entryRow.tap()
        XCTAssertTrue(batchRestore.isEnabled, "勾选后「恢复」应可点")
        batchRestore.tap()
        sleep(1)
        XCTAssertTrue(
            app.staticTexts["回收站是空的"].firstMatch.waitForExistence(timeout: 5),
            "批量恢复后条目没消失"
        )
        shot(app, "07-回收站已恢复")

        // 7. 回文件库收尾，确认恢复的文件回到了列表
        app.tabBars.buttons["文件库"].tap()
        sleep(1)
        shot(app, "08-恢复后的文件列表")
    }

    /// 页码胶囊目前显示的是第几页（nil ＝ 还没出现）。
    /// 走查不假设「打开一定从第 1 页开始」——续读生效后本来就会落回上次那一页。
    @MainActor
    private func currentPage(of app: XCUIApplication) -> Int? {
        let capsule = app.buttons
            .matching(NSPredicate(format: "label MATCHES %@", "第 [0-9]+ 页，共 [0-9]+ 页"))
            .firstMatch
        guard capsule.exists else { return nil }
        let pattern = try? NSRegularExpression(pattern: "第 ([0-9]+) 页")
        let label = capsule.label
        let range = NSRange(label.startIndex..., in: label)
        guard let match = pattern?.firstMatch(in: label, range: range),
              let digits = Range(match.range(at: 1), in: label) else { return nil }
        return Int(label[digits])
    }

    /// 等页码变成 `target`（翻页有动画，读一次容易读到旧值）。
    @MainActor
    @discardableResult
    private func waitPage(_ target: Int, in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if currentPage(of: app) == target { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return currentPage(of: app) == target
    }

    // MARK: - T1：杀掉进程再启动，进度要跟得上

    /// 文档「T1 统一锚点」的验收点：改名 / 重启 / 换目录后进度仍指向同一句话。
    /// 这里验最直接的一条：翻一页 → 杀进程 → 重启 → 再打开，仍停在同一页。
    @MainActor
    func testResumeAfterRelaunch() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "启动 30 秒内没出现标签栏")

        let txt = app.staticTexts["示例笔记.txt"].firstMatch
        guard txt.waitForExistence(timeout: 15) else {
            return XCTFail("列表里没有 示例笔记.txt，CI 塞种子文件那一步没生效")
        }
        txt.tap()
        XCTAssertTrue(
            waitHittable(
                app.buttons.matching(NSPredicate(format: "label MATCHES %@", "第 [0-9]+ 页，共 [0-9]+ 页")).firstMatch,
                timeout: 15
            ),
            "TXT 阅读器没起来\n\(app.debugDescription)"
        )

        guard let start = currentPage(of: app) else {
            return XCTFail("读不到当前页码\n\(app.debugDescription)")
        }
        let target = start + 1
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(waitPage(target, in: app, timeout: 6), "点右侧没从第 \(start) 页翻到第 \(target) 页\n\(app.debugDescription)")
        shot(app, "09-重启前第\(target)页")

        app.buttons["返回"].firstMatch.tap()
        sleep(2)
        app.terminate()

        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "重启后没出现标签栏")
        let txtAgain = app.staticTexts["示例笔记.txt"].firstMatch
        guard txtAgain.waitForExistence(timeout: 15) else {
            return XCTFail("重启后列表里没有 示例笔记.txt")
        }
        txtAgain.tap()
        XCTAssertTrue(
            waitPage(target, in: app, timeout: 15),
            "重启后再打开没回到第 \(target) 页（续读没落盘或没读回，实际 \(String(describing: currentPage(of: app)))）\n\(app.debugDescription)"
        )
        shot(app, "09b-重启后回到第\(target)页")
    }

    // MARK: - T2：App 没运行时文件被改名，记录要跟着走

    /// 改名发生在 `-frRename` 指定的启动时序里（早于对账），等价于用户离开 App
    /// 后在系统「文件」里改名：内容指纹应当把记录、进度重指到新路径。
    @MainActor
    func testExternalRenameKeepsProgress() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "启动 30 秒内没出现标签栏")

        let txt = app.staticTexts["示例笔记.txt"].firstMatch
        guard txt.waitForExistence(timeout: 15) else {
            return XCTFail("列表里没有 示例笔记.txt，CI 塞种子文件那一步没生效")
        }
        txt.tap()
        XCTAssertTrue(
            waitHittable(
                app.buttons.matching(NSPredicate(format: "label MATCHES %@", "第 [0-9]+ 页，共 [0-9]+ 页")).firstMatch,
                timeout: 15
            ),
            "TXT 阅读器没起来\n\(app.debugDescription)"
        )

        guard let start = currentPage(of: app) else {
            return XCTFail("读不到当前页码\n\(app.debugDescription)")
        }
        let target = start + 1
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(waitPage(target, in: app, timeout: 6), "点右侧没从第 \(start) 页翻到第 \(target) 页\n\(app.debugDescription)")
        app.buttons["返回"].firstMatch.tap()
        sleep(2)
        app.terminate()

        app.launchArguments = ["-frRename", "示例笔记.txt:改名笔记.txt"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "改名后重启没出现标签栏")

        app.tabBars.buttons["最近阅读"].tap()
        let renamed = app.staticTexts["改名笔记.txt"].firstMatch
        XCTAssertTrue(
            renamed.waitForExistence(timeout: 10),
            "改名后「最近阅读」没有跟到新路径\n\(app.debugDescription)"
        )
        XCTAssertFalse(
            app.staticTexts["示例笔记.txt"].firstMatch.exists,
            "改名后「最近阅读」里还留着旧路径（记录没重指）"
        )
        shot(app, "10-改名后最近阅读")

        renamed.tap()
        XCTAssertTrue(
            waitPage(target, in: app, timeout: 15),
            "改名后打开没保住第 \(target) 页进度（实际 \(String(describing: currentPage(of: app)))）\n\(app.debugDescription)"
        )
        shot(app, "10b-改名后仍第\(target)页")

        app.buttons["返回"].firstMatch.tap()
        sleep(2)
        app.terminate()

        // 收尾：把名字改回去，别把后面的用例（以及重跑）带进「文件不见了」的状态
        app.launchArguments = ["-frRename", "改名笔记.txt:示例笔记.txt"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "收尾启动失败")
        app.terminate()
    }

    // MARK: - T6 + T5：EPUB 先出目录、点章排队、工具条项

    /// `-frOpenDelayMs` 把「打开慢」这一档做成可控窗口（DEBUG 专用），
    /// 好在 CI 上真的看到「正文加载中，目录可以先看」并点章，而不是只读代码相信它会出。
    @MainActor
    func testEpubOutlineThenToolbar() throws {
        let app = XCUIApplication()
        // 4 秒窗口：40 章 EPUB 在 CI 上正文也就 1 秒多就绪，1.5 秒挡不住
        // 「截完图回来目录已经换成正文档」这个竞态。
        app.launchArguments = ["-frOpenDelayMs", "4000"]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "启动 30 秒内没出现标签栏")

        let epub = app.staticTexts["示例书.epub"].firstMatch
        guard epub.waitForExistence(timeout: 15) else {
            return XCTFail("列表里没有 示例书.epub，CI 生成种子 EPUB 那一步没生效")
        }
        epub.tap()

        let outlineLoading = app.descendants(matching: .any)
            .matching(identifier: "epub.outlineLoading")
            .firstMatch
        XCTAssertTrue(
            outlineLoading.waitForExistence(timeout: 6),
            "打开 EPUB 时没有先出目录页（T6）\n\(app.debugDescription)"
        )
        shot(app, "04b-EPUB目录先出")

        let chapter = app.buttons.matching(identifier: "epub.outline.row").firstMatch
        XCTAssertTrue(waitHittable(chapter, timeout: 4), "目录页里没有章节行\n\(app.debugDescription)")
        chapter.tap()
        XCTAssertTrue(
            elementBeginning(with: "正文就绪后跳到", in: app).waitForExistence(timeout: 4),
            "点章后没有显示待跳提示\n\(app.debugDescription)"
        )
        shot(app, "04c-EPUB待跳章节")

        let backButton = app.buttons["返回"].firstMatch
        XCTAssertTrue(waitHittable(backButton, timeout: 20), "正文没有就绪，EPUB 工具条没出来\n\(app.debugDescription)")

        // T5（2026-12-30 分区）：顶部固定栏 = 目录 / 搜索 / 书签，底部「其他功能」= 字号 / 加书签
        for item in ["目录", "搜索"] {
            XCTAssertTrue(
                waitHittable(app.buttons[item].firstMatch, timeout: 5),
                "EPUB 顶部固定栏上没有「\(item)」\n\(app.debugDescription)"
            )
        }
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "书签")).firstMatch.exists,
            "EPUB 顶部固定栏上没有「书签」"
        )
        let epubTextSettings = app.buttons["字号大小"].firstMatch
        XCTAssertTrue(
            waitHittable(epubTextSettings, timeout: 5),
            "EPUB 底部工具条上没有「字号大小」\n\(app.debugDescription)"
        )
        shot(app, "04d-EPUB工具条")

        // 点正文只收底部：字号消失，目录仍在（顶栏长期固定）
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(1)
        XCTAssertFalse(
            waitHittable(epubTextSettings, timeout: 2),
            "点正文后 EPUB 底部工具条应收起，「字号大小」却仍可点\n\(app.debugDescription)"
        )
        XCTAssertTrue(
            waitHittable(app.buttons["目录"].firstMatch, timeout: 2),
            "EPUB 顶部固定栏的「目录」不应跟着底部一起收起\n\(app.debugDescription)"
        )
    }

    // MARK: - U5：样张在深色 + 特大字下的实际观感

    @MainActor
    func testSamplePreviewDarkAndLarge() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "启动 30 秒内没出现标签栏")

        // 1. 先把阅读主题切成深色（文本设置子页）
        app.tabBars.buttons["设置"].tap()
        let textSettings = buttonBeginning(with: "文本设置", in: app)
        XCTAssertTrue(scrollToHittable(textSettings, in: app), "设置页没找到「文本设置」入口")
        textSettings.tap()
        let darkTheme = app.buttons["深色主题"]
        XCTAssertTrue(scrollToHittable(darkTheme, in: app), "文本设置页没找到「深色主题」")
        darkTheme.tap()
        sleep(1)

        // 2. 回文件库打开 TXT，字号面板切到特大字，拍样张
        app.tabBars.buttons["文件库"].tap()
        let txt = app.staticTexts["示例笔记.txt"].firstMatch
        guard txt.waitForExistence(timeout: 15) else {
            return XCTFail("列表里没有 示例笔记.txt")
        }
        txt.tap()
        let sizeButton = app.buttons["字号大小"].firstMatch
        XCTAssertTrue(waitHittable(sizeButton, timeout: 12), "TXT 工具条没有「字号大小」入口\n\(app.debugDescription)")
        sizeButton.tap()
        XCTAssertTrue(
            app.staticTexts["样张（改动立刻生效）"].firstMatch.waitForExistence(timeout: 8),
            "字号面板顶部没有样张预览"
        )
        let largeContrast = app.buttons["特大字版式"].firstMatch
        XCTAssertTrue(waitHittable(largeContrast), "字号面板没有「特大字」预设")
        largeContrast.tap()
        sleep(1)
        XCTAssertTrue(largeContrast.isSelected, "点「特大字」后预设没有进入选中态")
        shot(app, "05c-样张深色特大字")
        app.buttons["完成"].firstMatch.tap()
        sleep(1)
        shot(app, "05d-正文深色特大字")

        // 3. 收尾：把主题改回浅色，别影响别的用例
        app.buttons["返回"].firstMatch.tap()
        sleep(1)
        app.tabBars.buttons["设置"].tap()
        let textSettingsAgain = buttonBeginning(with: "文本设置", in: app)
        if scrollToHittable(textSettingsAgain, in: app) {
            textSettingsAgain.tap()
            let lightTheme = app.buttons["浅色主题"].firstMatch
            if scrollToHittable(lightTheme, in: app) { lightTheme.tap() }
        }
    }

    // MARK: - 辅助

    /// 设置页的行把「标题，说明」合成一个 label，按完整文案取会漏；这里按前缀取。
    @MainActor
    private func buttonBeginning(with prefix: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// 列表行把图标/标题/副标题合成一个无障碍元素，按完整标题取会取不到；
    /// 这里在任意元素类型里按 label 前缀找，命中行本身（通常是 Button）。
    @MainActor
    private func elementBeginning(with prefix: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", prefix))
            .firstMatch
    }

    /// 关弹层：正常是导航栏右上「完成」；搜索态下 SwiftUI 会用「取消」，都兜住；
    /// 还不行就从导航栏往下滑关掉。三处面板共用，避免某一种形态变了就卡死整轮走查。
    @MainActor
    private func closePanel(_ app: XCUIApplication, name: String) {
        for label in ["完成", "取消", "关闭"] {
            let button = app.buttons[label].firstMatch
            if waitHittable(button, timeout: 4) {
                button.tap()
                sleep(1)
                return
            }
        }
        if app.navigationBars[name].exists {
            app.navigationBars[name].swipeDown()
            sleep(1)
        }
        XCTAssertFalse(
            app.navigationBars[name].exists,
            "面板「\(name)」关不掉\n\(app.debugDescription)"
        )
    }

    /// 每步都留一张图，xcresult 里能按名字翻
    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// 只存在但不可点（比如工具条没展开时）不算可用，必须真能点到
    @MainActor
    private func waitHittable(_ element: XCUIElement, timeout: TimeInterval = 8) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.exists, element.isHittable { return true }
            usleep(200_000)
        }
        return false
    }

    /// 列表比一屏长时，元素会「存在但不可点」（在可视区外）。
    /// 先看当前是否可点，不行就往下滑着找，最多滑 4 屏。
    @MainActor
    private func scrollToHittable(_ element: XCUIElement, in app: XCUIApplication, attempts: Int = 4) -> Bool {
        if waitHittable(element, timeout: 3) { return true }
        for _ in 0..<attempts {
            app.swipeUp()
            if waitHittable(element, timeout: 3) { return true }
        }
        return false
    }
}



