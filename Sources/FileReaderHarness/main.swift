// FileReaderHarness：在 Windows / Linux 上真跑一遍「文件库」的核心链路。
//
// 为什么需要它：FileReaderUI 依赖 SwiftUI / PDFKit，只能在 macOS 上编译运行。
// 但用户实际会踩的那些坑——导入重名、改名后阅读记录跟不跟、回收站 30 天、搜索命中、
// 批量改名、撤销顺序——全都落在 FileReaderPure 里，可以在真实文件系统上跑。
//
// 它不替代真机：不做渲染、不做手势。它只证明「逻辑与磁盘操作跑得通、结果符合规格」。
//
// 用法：pwsh -NoProfile -File scripts/run-harness.ps1
// 退出码：0 全部通过，1 有失败（可直接当 CI 门槛）

import Foundation
import FileReaderPure

// MARK: - 断言与报告

final class Harness {
    private(set) var passed = 0
    private(set) var failed: [String] = []
    private(set) var currentScenario = ""

    func scenario(_ title: String) {
        currentScenario = title
        print("\n▶ \(title)")
    }

    func check(_ label: String, _ condition: Bool) {
        if condition {
            passed += 1
            print("  ✓ \(label)")
        } else {
            failed.append("[\(currentScenario)] \(label)")
            print("  ✗ \(label)")
        }
    }

    func equal<T: Equatable>(_ label: String, _ actual: T, _ expected: T) {
        if actual == expected {
            passed += 1
            print("  ✓ \(label) — \(actual)")
        } else {
            failed.append("[\(currentScenario)] \(label)：期望 \(expected)，实际 \(actual)")
            print("  ✗ \(label) — 期望 \(expected)，实际 \(actual)")
        }
    }
}

// MARK: - 临时库

let fileManager = FileManager.default
let root = fileManager.temporaryDirectory
    .appendingPathComponent("filereader-harness-\(UUID().uuidString)", isDirectory: true)
try fileManager.createDirectory(at: root, withIntermediateDirectories: true)

func write(_ name: String, _ text: String = "x", in directory: URL? = nil) -> URL {
    let url = (directory ?? root).appendingPathComponent(name)
    try? text.data(using: .utf8)?.write(to: url)
    return url
}

let harness = Harness()
print("FileReaderHarness — 真实文件系统：\(root.path)")

// MARK: - 1. 命名

harness.scenario("命名与冲突（§4.1）")
harness.equal("split 拆扩展名", FileNaming.split("a.tar.gz").base, "a.tar")
harness.check(
    "非法字符被拒绝",
    (try? FileNaming.validateUserInput("a/b.pdf")) == nil
)
harness.equal(
    "同层重名自动递增",
    FileNaming.uniqueName(base: "报告", pathExtension: "pdf", existing: ["报告.pdf", "报告 1.pdf"]),
    "报告 2.pdf"
)

// MARK: - 2. 文件操作

harness.scenario("重命名 / 移动 / 复制（§5）")
let folder = root.appendingPathComponent("文档", isDirectory: true)
try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
let original = write("草稿.pdf", "pdf-bytes")

let fileOperator = FileOperator(rootURL: root)
let renamed = try fileOperator.rename(original, to: "终稿.pdf")
harness.check("改名后新名字存在", fileManager.fileExists(atPath: renamed.path))
harness.check("改名后旧名字不存在", !fileManager.fileExists(atPath: original.path))

let moved = try fileOperator.move(renamed, into: folder)
harness.check("移动后落在目标文件夹", fileManager.fileExists(atPath: moved.path))
harness.equal("移动后相对路径", PathRelation.relativePath(of: moved, in: root), "文档/终稿.pdf")

let copy = try fileOperator.duplicate(moved)
harness.check("复制出的文件与原件并存", fileManager.fileExists(atPath: copy.path) && copy != moved)
harness.check("复制不改名扩展名", copy.pathExtension == "pdf")

// MARK: - 3. 回收站 30 天

harness.scenario("回收站（§4.3）")
let trash = TrashStore(rootURL: root)
let victim = write("要删的.txt", "bye")

let entry = try trash.moveToTrash(at: victim, isDirectory: false, relativePath: "要删的.txt")
harness.check("原位置已不存在", !fileManager.fileExists(atPath: victim.path))
harness.equal("清单里出现一条", trash.load().count, 1)
harness.equal("删除当天剩余天数 = 30", trash.remainingDays(for: entry), 30)

let restored = try trash.restore(entry)
harness.check("恢复回到原路径", fileManager.fileExists(atPath: victim.path))
if case .restored = restored { harness.check("恢复结果类型 = restored", true) }
else { harness.check("恢复结果类型 = restored", false) }
harness.equal("恢复后清单为空", trash.load().count, 0)

// 同名冲突：恢复时要自动改名而不是覆盖
let entry2 = try trash.moveToTrash(at: victim, isDirectory: false, relativePath: "要删的.txt")
_ = write("要删的.txt", "占位")   // 恢复前把原名占住
let conflictRestore = try trash.restore(entry2)
if case .renamed(_, let newName) = conflictRestore {
    harness.check("同名冲突恢复为改名：\(newName)", newName != "要删的.txt")
} else {
    harness.check("同名冲突恢复为改名", false)
}

// 过期清理
let old = write("过期.txt", "old")
let oldEntry = try trash.moveToTrash(
    at: old,
    isDirectory: false,
    relativePath: "过期.txt",
    now: Date().addingTimeInterval(-31 * 86_400)
)
let expired = trash.purgeExpired()
harness.check("超过 30 天被清掉", expired.contains { $0.id == oldEntry.id })
// storedName 是 internal（不对外暴露回收站里的真实文件名），所以按目录扫一遍判断
let trashLeftovers = (try? fileManager.contentsOfDirectory(
    at: trash.trashURL,
    includingPropertiesForKeys: nil
)) ?? []
harness.check(
    "过期文件已物理删除",
    !trashLeftovers.contains { $0.lastPathComponent.hasSuffix("过期.txt") }
)

// MARK: - 4. 搜索

harness.scenario("全局搜索（§5）")
let reportFolder = root.appendingPathComponent("归档", isDirectory: true)
try fileManager.createDirectory(at: reportFolder, withIntermediateDirectories: true)
let annual = write("Annual Report.txt", "本年度由董事会编制，报告期内无重大变化。", in: reportFolder)

let candidates = [reportFolder, annual].map {
    SearchCandidate(url: $0, name: $0.lastPathComponent, isDirectory: $0.hasDirectoryPath)
}
let byName = LibrarySearch.search("annual", in: candidates, rootURL: root)
harness.equal("文件名大小写不敏感命中", byName.count, 1)
harness.check("命中在文件名上", byName.first?.matchedInName == true)

let byContent = LibrarySearch.search(
    "董事会",
    in: candidates,
    rootURL: root,
    content: { url in
        guard url == annual else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
)
harness.equal("内容命中一条", byContent.count, 1)
harness.check("片段里有命中词", byContent.first?.snippet?.contains("董事会") == true)
harness.equal("结果带库内相对路径", byContent.first?.relativePath, "归档/Annual Report.txt")

// MARK: - 5. 批量改名与多选

harness.scenario("批量操作（§5）")
let plan = try BatchNaming.plan(
    for: ["a.jpg", "b.jpg", "c.jpg"],
    prefix: "旅行",
    existing: ["旅行-01.jpg"]
)
harness.equal("批量改名数量", plan.count, 3)
harness.check("避开库里已有名字", plan[0] != "旅行-01.jpg")
harness.check("保留扩展名", plan.allSatisfy { $0.hasSuffix(".jpg") })

var selection = LibrarySelection()
selection.select([annual, folder].map(\.absoluteURL))
harness.equal("多选计数", selection.count, 2)
harness.equal("区间归一（5→2）", LibrarySelection.span(5, 2), 2...5)
selection.toggle(annual)
harness.check("再点一次退出选择", !selection.contains(annual))

// MARK: - 6. 容量与上限

harness.scenario("容量与上限（§4.2 / §5）")
harness.check(
    "500MB 以内放行",
    ImportLimits.validateFileSize(499 * 1024 * 1024) == nil
)
harness.check(
    "超过 500MB 拒绝",
    ImportLimits.validateFileSize(501 * 1024 * 1024) != nil
)
harness.check(
    "单次 200 项放行",
    ImportLimits.validateBatchCount(200) == nil
)
harness.check(
    "根目录第 31 项拦截",
    ImportLimits.validateRootItems(existing: 30, adding: 1) != nil
)
harness.check(
    "替换同名不占额度",
    ImportLimits.validateRootItems(existing: 30, adding: 0) == nil
)

// MARK: - 7. 文件级设置键

harness.scenario("文件级设置跟随文件（B08）")
let key = SettingsScope.key(for: moved, in: root)
harness.equal("设置键用库内相对路径", key, "文档/终稿.pdf")

// 迁移只处理 iOS 那种以 "/" 开头的旧绝对键（Windows 盘符路径在真机上不会出现），
// 用一段合成的 iOS 路径验证字符串规则本身
let iosRoot = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/APP/Documents")
let migrated = SettingsScope.migratedKeys(
    from: ["/var/mobile/Containers/Data/Application/APP/Documents/报告/年报.pdf"],
    root: iosRoot
)
harness.check(
    "旧绝对路径键迁移成相对键",
    migrated.values.contains("报告/年报.pdf")
)
let rekeyed = SettingsScope.rekeyed(["文档/终稿.pdf"], from: "文档/终稿.pdf", to: "文档/新名.pdf")
harness.check("改名后键跟着走", rekeyed.values.contains("文档/新名.pdf"))
let subtree = SettingsScope.rekeyed(["报告/年报.pdf"], from: "报告", to: "归档")
harness.check("文件夹改名连带子树", subtree["报告/年报.pdf"] == "归档/年报.pdf")

// MARK: - 8. 撤销栈

harness.scenario("撤销栈（§4.2）")
var stack = UndoStack<Int>(limit: 10)
for i in 1...12 { stack.push(i) }
harness.equal("超限只保留 10 条", stack.count, 10)
harness.equal("栈顶是最新一条", stack.top, 12)
var popped: Int?
for _ in 0..<10 { popped = stack.pop() }
harness.equal("撤到底拿到最旧保留项", popped, 3)
harness.check("撤空后不再有可撤", stack.isEmpty)

// MARK: - 9. 格式路由与 ZIP 纯逻辑

harness.scenario("格式路由与 ZIP 安全（§5 / §8.1）")
harness.equal("PDF 走 PDFKit", FileRoute.resolve(pathExtension: "PDF"), .pdf)
harness.equal("ZIP 走压缩包", FileRoute.resolve(pathExtension: "zip"), .archive)
harness.equal("EPUB 走 Readium", FileRoute.resolve(pathExtension: "epub"), .epub)
harness.equal("Kindle 格式仍走未支持提示", FileRoute.resolve(pathExtension: "azw3"), .book)
harness.equal("未知扩展名走 QuickLook", FileRoute.resolve(pathExtension: "xyz"), .quickLook)
harness.equal(
    "解压目录重名走「名称 1」",
    ArchiveExtraction.destinationFolderName(for: "照片.zip", existing: ["照片"]),
    "照片 1"
)
harness.check("zip-slip 上跳被拒", ArchiveExtraction.safeRelativePath("../etc/passwd") == nil)
harness.check("绝对路径被拒", ArchiveExtraction.safeRelativePath("/etc/passwd") == nil)
harness.check("__MACOSX 被跳过", ArchiveExtraction.isSkippable(entryPath: "__MACOSX/a.jpg"))

// MARK: - 10. 收件箱（§5 / §4.4）

harness.scenario("收件箱（§5）")
let incoming = root.appendingPathComponent("Incoming", isDirectory: true)
try fileManager.createDirectory(at: incoming, withIntermediateDirectories: true)
let intake = InboxIntake(rootURL: root)
try intake.ensureInbox()
harness.check("收件箱已建出来", intake.inboxExists())
harness.equal("收件箱名固定", intake.inboxURL.lastPathComponent, "收件箱")

let mailed = incoming.appendingPathComponent("外部.bin")
try Data("payload".utf8).write(to: mailed)
let firstReceive = try intake.receive([mailed])
harness.equal("收到 1 个文件", firstReceive.copiedCount, 1)
harness.check("来源文件保留", fileManager.fileExists(atPath: mailed.path))

let secondReceive = try intake.receive([mailed])
harness.equal("同名自动递增", secondReceive.receipts.first?.storedName, "外部 1.bin")

let resent = try intake.receive([intake.inboxURL.appendingPathComponent("外部.bin")])
harness.equal("收件箱里的文件再次打开不重复复制", resent.skippedCount, 1)

let oversize = try InboxIntake(rootURL: root, sizeProvider: { _ in ImportLimits.maxFileSizeBytes + 1 })
    .receive([mailed])
harness.equal("超 500MB 拒收", oversize.rejectedCount, 1)
harness.equal(
    "拒收时收件箱不多出文件",
    try fileManager.contentsOfDirectory(atPath: intake.inboxURL.path).count,
    2
)

// MARK: - 11. EPUB 续读与样式（§9 / §10）

harness.scenario("EPUB 续读与样式（§9 / §10）")
let epubJSON = #"{"href":"/OEBPS/ch2.xhtml","type":"application/xhtml+xml","locations":{"totalProgression":0.4}}"#
let locatorLocation = EpubLocation(locatorJSON: epubJSON, totalProgression: 0.4)
harness.equal("有效 locator 原样保留", locatorLocation?.locatorJSON, epubJSON)
harness.equal("百分比文案", locatorLocation?.percentText, "40%")

let brokenJSON = EpubLocation(locatorJSON: "{oops", totalProgression: 0.25)
harness.check("坏 JSON 退回比例", brokenJSON?.locatorJSON == nil)
harness.equal("坏 JSON 仍能报进度", brokenJSON?.percentText, "25%")
harness.check("两份都不可用返回 nil", EpubLocation(locatorJSON: " ", totalProgression: .nan) == nil)

let clamped = EpubLocation(totalProgression: 1.4)
harness.equal("比例收敛到 1", clamped.totalProgression, 1)
harness.check("开头判定", EpubLocation(totalProgression: 0).isAtStart)
harness.equal(
    "五套主题映射到三种引擎主题",
    Set(ReaderTheme.allCases.map { EpubStyle.resolved(for: ReaderSettings(theme: $0)).themeName }),
    ["light", "dark", "sepia"]
)
harness.check(
    "窄边距 < 常规 < 宽边距",
    EpubStyle.marginFactor(for: .narrow) < EpubStyle.marginFactor(for: .standard)
        && EpubStyle.marginFactor(for: .standard) < EpubStyle.marginFactor(for: .wide)
)
harness.equal("字号透传", EpubStyle.resolved(for: ReaderSettings(fontSize: 24)).fontSize, 24)

// MARK: - 收尾

try? fileManager.removeItem(at: root)

print("\n" + String(repeating: "─", count: 46))
print("通过 \(harness.passed) 项，失败 \(harness.failed.count) 项")
if harness.failed.isEmpty {
    print("结果：全部通过")
    exit(0)
} else {
    for failure in harness.failed { print("  · \(failure)") }
    print("结果：有失败")
    exit(1)
}
