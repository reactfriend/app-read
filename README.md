# 阅读 App · iOS 原生工程（SwiftPM）

项目目录：`C:\work-user\work\app-read`。依据 `docs/当前需求规格.md` **v3.1.1** 重建。
当前开发机为 Windows，`swift` / `xcodebuild` 均不存在，
因此本工程状态是 **source-only**：代码已按规格写成可编译形态，但**未编译、未运行、未在真机验证**。

## 目录

```
app-read/
├── Package.swift            # FileReaderKit：Pure / Core / UI + 两组测试 target
├── docs/当前需求规格.md      # 需求规格 v3.1.1（唯一权威口径）
├── .github/workflows/tests.yml # CI：Linux 跑纯逻辑、macOS 跑完整用例
├── Sources/
│   ├── FileReaderPure/      # 只 import Foundation，Windows / Linux 可 `swift test`
│   │   ├── Naming/          # 名称校验、冲突落位
│   │   ├── Limits/          # 500MB / 200 项 / 回收站 30 天
│   │   ├── Format/          # FileRoute：按扩展名决定进哪个阅读器
│   │   ├── Files/           # 重命名 / 移动 / 复制、路径关系、文件夹树、信息面板数据源
│   │   ├── Inbox/           # 收件箱：确保存在、逐项收件、重名递增、超限拒收
│   │   ├── Office/          # DOCX 单 run 文本替换（ZIP 层未接）
│   │   ├── Reading/         # EPUB 续读位置校验、阅读设置 → 渲染参数
│   │   ├── Settings/        # 显示设置与文件级覆盖
│   │   └── Trash/           # 回收站（manifest + 30 天）
│   └── FileReaderCore/      # 依赖 Apple 框架：SwiftData / PDFKit
│   │   ├── Persistence/     # SwiftData Schema、RecentFile、级联删除与启动对账
│   │   ├── Models/          # PendingAnnotationSync（SwiftData）
│   │   ├── PDF/             # PDFKit 批注控制器、三档映射、平台类型
│   │   └── Exports.swift    # @_exported import FileReaderPure
│   └── FileReaderUI/        # SwiftUI 视图
│       ├── Design/          # Tokens（主题色、圆角、行高）、NoticeBar（非阻塞提示条）
│       ├── State/           # LibraryStore、SettingsStore、ReaderSessionStore、InboxStore（收件箱）
│       ├── Router/          # ReaderView 容器、QuickLook 预览
│       ├── Reader/          # PDF 阅读器、划选工具条、批注列表、设置面板、亮度控制
│       └── Root/ Library/ Recent/ Settings/
│                            # Library/ 含文件夹网格、下钻、长按菜单、重命名面板、移动选择器、信息与分享
├── Tests/
│   ├── FileReaderPureTests/ # 155 例：命名 12 / 文件操作 15 / 路由 7 / 回收站 19 / 收件箱 14 / DOCX 10 / 逻辑 12 / 设置键 7 / 排序 6 / 撤销 6 / 搜索 11 / 根目录 4 / 多选 6 / 批量命名 7 / 解压 8 / EPUB 位置与样式 11
│   └── FileReaderCoreTests/ # 22 例：SwiftData 17 / PDFKit 5
├── Packages/
│   └── FileReaderEPUB/      # iOS-only 子包：Readium 渲染 EPUB（根包不能加，Readium 只声明 iOS）
│       ├── Package.swift    # platforms: [.iOS(.v17)]，依赖 Readium 3.11.1 + 根包
│       └── Sources/FileReaderEPUB/ # 打开 Publication、EPUBPreferences 映射、导航器包装、阅读页、注册入口
└── App/
    ├── FileReaderApp.swift   # @main 入口，由 Xcode target 引用（不在 Package.swift 中）
    └── PrivacyInfo.xcprivacy # 隐私清单，必须加入 App target 的 Copy Bundle Resources
```

## 运行方式

**本地能跑的部分（Windows 也能跑，已实测）**

- 单元：`pwsh -NoProfile -File scripts/test-pure.ps1`（155 例）
- 端到端：`pwsh -NoProfile -File scripts/run-harness.ps1`（69 项检查，真实文件系统上跑完导入→改名→移动→回收站→搜索→批量→撤销→收件箱→EPUB 续读，退出码可直接当冒烟门槛）
- 这两个都只覆盖 `FileReaderPure`；SwiftUI / PDFKit 不在 Windows 的可执行范围内。

**完整 App（必须有 macOS —— Windows 上无解）**

Windows 没有 iOS SDK，也没有模拟器，SwiftUI / PDFKit / SwiftData 在这里既不能编译也不能运行，换工具链或加虚拟机都补不上。要看到真实界面只有三条路：

| 方式 | 成本 | 能得到什么 |
| --- | --- | --- |
| ① GitHub Actions 的 macOS runner | 免费额度内 0 元 | 自动编译 + 启动模拟器 + 截图（`shots/*.png`），不用买设备 |
| ② 按小时租云 Mac | 小时级计费 | 一台真 Mac，完整 Xcode，可以自己点 |
| ③ 本地 Mac | 一次性购机 | 同上，长期最省 |

### ① GitHub Actions 自动编译 + 模拟器截图（先试这条）

`.github/workflows/ios-simulator.yml` 已经写好：

1. 在 GitHub 建仓库（私有即可），然后 `git remote add origin <url>` + `git push -u origin master`。
2. push 自动触发；也能在 Actions 页面点 **Run workflow** 手动跑。
3. 跑完下载产物 `simulator-shots`：`01-首页.png`（冷启动空态）、`02-文件列表.png`（塞入示例 PDF / TXT 后）、`build.log`。

首次运行很可能在「编译到模拟器」这一步失败——UI 层和 EPUB 子包从没在真实 Xcode 下编译过，CI 也从未触发过。`build.log` 末尾的「失败时定位首条错误」会列出首条 `error:`，按它逐条修即可，这条链路现在就是唯一的真实编译信号。

计费：私有仓库的 macOS 分钟数按 10 倍抵扣免费额度（一次构建约 5–10 分钟），公开仓库不计费；以 GitHub 官方计费说明为准。

### ② 租云 Mac

按小时计费的 macOS 云主机（MacinCloud、Scaleway Apple Silicon、国内云 Mac 等，量级约每小时几元到几十元，以各家官网现价为准）。登录后就是一台真 Mac：

```
xcodegen generate
open FileReader.xcodeproj     # 选 iPhone 模拟器，⌘R
```

### ③ 本地 Mac

1. `swift test` 跑测试；`xcodegen generate` 出工程，或手工新建 iOS App target（最低 iOS 17）后把 `App/` 加入并链接 `FileReaderUI`、`FileReaderEPUB`。
2. **确认 `App/PrivacyInfo.xcprivacy` 在 Copy Bundle Resources 里**——漏了就是 ITMS-91053。
3. 真机验证按规格 §13.4 V1–V9 逐条执行。

> `FileReaderUI` 只给 iOS 用：每个文件首行是 `#if !os(macOS)`，macOS 上编译成空模块。原因是这一层直接引用 iOS-only 的 `PDFReaderView`、`QuickLookReaderView`、UIKit 与 PencilKit。加守卫之前，macOS 的整包 `swift test` 会卡在 UI 编译，连带 `FileReaderCoreTests` 22 例跑不起来；加上之后 macOS job 恢复为 `swift test --parallel`。用 `!os(macOS)` 而不是 `os(iOS)`，是为了让 Windows 上守卫为真，`scripts/parse-check.ps1` 仍能覆盖这些文件的语法。

`project.yml` 由 XcodeGen 使用，属于「未验证」产物：它在 Windows 上写的，没在 Mac 上跑过；首次执行若报 Team 缺失，填上自己的 `DEVELOPMENT_TEAM` 即可。

## 测试

包按依赖切成两层，测试也跟着切，目的是让不依赖 Apple 框架的那部分能离开 macOS 验证：

| 层 | target | 用例 | 需要什么 |
| --- | --- | --- | --- |
| 纯逻辑（只 import Foundation） | `FileReaderPure` / `FileReaderPureTests` | 155 | 任意平台的 Swift 6 工具链 |
| Apple 依赖（SwiftData / PDFKit） | `FileReaderCore` / `FileReaderCoreTests` | 22 | macOS + Xcode 16 以上 |
| EPUB 渲染（Readium，只支持 iOS） | `FileReaderEPUB`（`Packages/FileReaderEPUB`） | 无单测 | macOS + Xcode 16 以上 + 模拟器；Windows 只能 `swiftc -parse` |

命令：

- 纯逻辑：`swift test --filter FileReaderPureTests`（在 Windows / Linux 上因 `Package.swift` 的 `#if os(macOS)`，只有这一组 target 会参与构建）。
- 完整：`swift test`（macOS）。
- CI：`.github/workflows/tests.yml` 两个 job，`ubuntu-latest` 跑纯逻辑、`macos-15` 跑完整用例；仓库还没有 remote，推上去才会触发。

在 Windows 上跑纯逻辑层，需要三件东西齐全，缺一件都跑不起来：

1. Swift 官方 Windows 工具链（默认装到 `%LOCALAPPDATA%\Programs\Swift`）。
2. Visual Studio 2022 Build Tools 的「使用 C++ 的桌面开发」工作负载——Swift for Windows 用它的 MSVC 链接器，没有就是 `link.exe not found`。
3. **Smart App Control 关闭**。开启状态下未签名的 `swiftc.exe` 会被直接拦截（`应用程序控制策略已阻止此文件`），换安装路径也绕不过。关掉后无法再打开，只能重装系统，这一步要自己决定。

三件齐全后执行 `pwsh -File scripts/test-pure.ps1`，脚本会自己找 Swift、设好 `SDKROOT`、导入 `vcvars64.bat` 的 MSVC 环境再跑测试。

已实测（Windows 11 + Swift 6.1 + MSVC 14.44）：`swift test` 编译零警告、纯逻辑层 **155 例全通过**（XCTest 84 + swift-testing 71），耗时约 0.35 秒；harness **69 项全通过**。`FileReaderCoreTests` 的 22 例依赖 SwiftData / PDFKit，仍只能在 macOS 上跑；`FileReaderEPUB` 依赖 Readium（iOS-only），Windows 上连编译都进不去。

黑盒（模拟器 / 真机点按）只能在 macOS 上做：按「运行方式」方式 ①/②/③ 拿到一台 Mac，按 §13.4 手工执行 V1–V9；XCUITest 自动化要等这个 App target 首次真实编译通过之后才能加。Windows 上没有替代方案——iOS 模拟器是 macOS 组件，`docker`、WSL 都补不上 iOS SDK。

## 隐私清单

`App/PrivacyInfo.xcprivacy` 按规格 §11 从第一天维护，声明三类 Required Reason API：

| API 类别 | 原因码 | 代码里的触发点 |
| --- | --- | --- |
| `FileTimestamp` | `C617.1`、`3B52.1` | 文件列表与信息面板读修改/创建时间（`LibraryStore.reload`、`FileItemInfoLoader`）、回收站清理 |
| `DiskSpace` | `E174.1` | 导入前空间预检（`LibraryStore.spaceViolation` → `ImportLimits.validateAvailableSpace`） |
| `UserDefaults` | `CA92.1` | 阅读设置的全局默认与文件级覆盖（`SettingsStore` 直连 `UserDefaults`，不是 `@AppStorage`，但命中的是同一个 API） |

`NSPrivacyTracking = false`、`NSPrivacyTrackingDomains` 与 `NSPrivacyCollectedDataTypes` 均为空——本产品不联网、不上传、不收集。

维护纪律（规格 §11.2）：**新增文件操作、UserDefaults 读写或空间检查时，同一提交内更新本清单**，不要事后补；引入第三方 SDK 时查它是否自带 `PrivacyInfo.xcprivacy`（缺失会触发 ITMS-91061）。

## 实现范围

| 已实现（源码级） | 未实现 / 占位 |
| --- | --- |
| 文件打开路由：PDF 进 PDF 阅读器、Office / TXT / 未知格式进 QuickLook、EPUB 类给明确提示 | TXT / EPUB 的 TextKit 2 阅读器（P1，当前 TXT 走 QuickLook） |
| 文件命名规则与重名递增、`副本`策略 | 撤销栈（10 条）与撤销入口 |
| 文件长按菜单：打开 / 重命名 / 移动 / 复制 / 导出 / 信息 / 删除 | 多选（「选择」入口）、批量复制 / 批量分享 / 批量重命名、拖拽移动、排序升降序 |
| 文件夹下钻（任意层级递归同一视图）+ 文件夹菜单：重命名 / 移动 / 信息 / 删除（文档口径不含复制） | 文件夹层级的面包屑、拖拽进文件夹 |
| 文件夹区 2 列网格（图标 + 名称），文件区保留列表；网格卡片同样支持长按菜单 | 网格尺寸的自适应列数（当前固定 2 列） |
| 重命名：校验就地报错、同名冲突阻止、改后缀「提示但不阻止」 | —— |
| 移动：目标选择器排除自身与子孙；冲突自动改名并提示 | 移动后「撤销」 |
| 信息面板：名称 / 类型 / 大小 / 位置 / 项目数 / 时间，全部实时读 `FileManager`，不落持久化 | —— |
| 删除 = 移入 `.trash` + 清单元数据（保留 30 天，启动惰性清理，`.trash` 已排除 iCloud 备份）；删除不加确认弹窗，完成后用提示条告知「30 天内可恢复」 | SwiftData 存储（当前为旁挂 `manifest.json`，接口不变） |
| 回收站：打开时先按 30 天规则清理一遍再列；恢复（回原位 / 父级缺失回根目录 / 同名递归递增改名）、彻底删除、清空（不可逆的两个动作保留二次确认） | 恢复时的「另存新位置」 |
| 改键：改名 / 移动时把记录里的路径改写过去，页码进度原样保留（目标已有记录时留目标那条、丢旧的一条） | 恢复文件后回填历史阅读记录（按设计不回填） |
| 级联清理：删除 / 彻底删除时同步清掉对应的最近阅读与待同步记录；改名 / 移动从「清掉」改为「改键」 | —— |
| 单文件 500MB、单批 200 项校验；导入前按 `volumeAvailableCapacityForImportantUsage` 做空间预检，容量读不到时不拦截 | 全局搜索、ZIP 解压与包内浏览 |
| PDF 逐行高亮 / 下划线 / 删除线（UL→UR→LL→LR），划选即浮出工具条（高亮四色 / 下划线 / 删除线 / 评论） | 手势划选以外的入口（键盘选词、双击选词未单独适配） |
| 文本旁注、手绘、签名注释的类型与控制器 | PencilKit 手绘板、签名面板（控制器已备，UI 未做） |
| 批注列表：按页列出、点击跳转、单条删除、全部删除；删除后列表与计数即时刷新 | 批注按类型筛选、整组改色、按整段聚合 |
| 批注显隐（临时移除 + 加回，保存前强制恢复），工具栏 eye 按钮切换，标题随状态翻转 | —— |
| 写回：导出 → 重载校验批注数 → 原子替换；退出前三选，标题带「有 N 处」、正文带「新增 / 修改 / 删除」明细；保存成功走提示条 | 写回失败有 alert 提示，但不提供自动重试或「另存为副本」降级 |
| 旁挂标记：改动即写 SwiftData；崩溃后再次打开用提示条告知「已丢弃 N 处」，不弹窗打断 | 恢复未保存的批注内容（规格已否决，不承诺） |
| 最近阅读：真实打开记录（`RecentFile` 表），显示页码与百分比进度，最多 20 条，可单条移出 / 清空；只有真正渲染成功（PDF 读到文档、QuickLook 能预览）才记录 | 文本类格式的滚动位置百分比（当前只有 PDF 有页码） |
| 最近阅读点开时先查文件是否存在：已不在的直接摘掉该条并提示，不再进阅读器报「无法打开」 | —— |
| 启动顺序：回收站清理 → 旁挂记录对账 → 再放界面；文件库首帧不再闪「还没有文件」 | —— |
| 三档翻页到 `PDFDisplayMode` 的映射与说明文案 | 自动分栏（auto 目前等同连续滚动） |
| 显示设置：字号 / 主题 / 边距 / 翻页 / 亮度（无行距段距），面板标注「字号与页边距只影响文本类格式」 | 自动夜间、文件专属设置提示 |
| 亮度接 `UIScreen.brightness`，进入阅读器生效、退出还原；阅读器面板内可调 | 只跟随系统亮度值，不与控制中心手动调节做冲突处理 |
| 全局默认 + 文件级覆盖（JSON 存 UserDefaults） | 覆盖项清理入口（仅切全局时整体清空） |
| QuickLook 单文件预览（Office / ZIP 包内只读查看） | ZIP 解压与包内浏览页、PPTX/XLSX 编辑、EPUB/MOBI |
| DOCX 单 run 文本替换（XML 层） | ZIP 读写（`DocxArchiveIO` 未接）、DOCX 编辑 UI |

## 依赖状态

- 已接入 **ZIPFoundation 0.9.21**（MIT，平台声明 iOS 12 / macOS 10.13，三项准入证据齐全，规格 §12 已核准）。依赖只登记在 `Package.swift` 的 `#if os(macOS)` 分支里：Windows / Linux 的包图里没有它，纯逻辑层 `swift test` 既不拉取也不编译第三方源码。
- 已接入 **Readium swift-toolkit 3.11.1**（BSD-3，最新 stable；4.0.0 只有 alpha）。它的 `Package.swift` 只声明 `platforms: [.iOS("15.0")]`，**没有 macOS**，因此不能进根包——否则 macOS 上的 `swift test` 会整包解析失败。落地方式是 iOS-only 子包 `Packages/FileReaderEPUB`（`platforms: [.iOS(.v17)]`）+ UI 层工厂注册（`EpubReaderFactory`）：`FileReaderUI` 不认识 Readium，App 启动时把渲染入口注册进来，未注册时 `ReaderView` 给「引擎未加载」提示页而不是崩。
  - 未验证：该子包在本机（Windows，无 iOS SDK）只过了 `swiftc -parse`；Readium 编译、`EPUBNavigatorViewController` 实际渲染、`xcodegen generate` 后的包解析都要在 Mac 上首次确认。若 Xcode 报同一路径的重复包引用，把 App target 对 `FileReaderKit` 的直接依赖去掉（它会经 `FileReaderEPUB` 传递）。
- **SwiftSheets**（XLSX 值编辑）仍未接入：等 XLSX 编辑进排期时再按同一准入规则登记。
- `DocxLiteralEditor` 通过 `DocxArchiveIO` 协议留出口；目前未注入 ZIP 实现时使用 `UnavailableDocxArchiveIO`，调用即抛 `archiveBackendUnavailable`。接入 ZIPFoundation 后这个出口可以直接换成真实现。

## 界面口径

- 颜色、字号、命中区只从 `Sources/FileReaderUI/Design/Tokens.swift` 取：`Tokens.palette(for:)` 给出 5 套主题的 light/dark 双值，`Tokens.textStyle(_:)` 给界面语义字号，`Tokens.readingFont(size:family:)` 只给阅读正文。
- 界面文字跟随 Dynamic Type；阅读正文由用户在 12–32 之间显式设定，这是刻意例外。
- 所有可点区域 ≥ 44pt；图标统一 SF Symbols；工具条走 `safeAreaInset`，不用浮动胶囊。
- 弹窗分界：**不可逆**或**必须处理**的（彻底删除、清空回收站、保存失败、未保存就退出、输入类）用 `alert` / `confirmationDialog`；**可恢复或只是告知**的（移入回收站、复制、恢复、已保存、崩溃遗留标记、文件已被外部删除）用底部提示条 `notice(_:)`，2.6 秒自动消失，不打断阅读。
- 详细规则见项目 Skill `filereader-ios-ui`（含 5 套主题的语义映射表与禁止写法）。

## 项目内 Skills

`.claude/skills/` 随仓库一起走，换机器、换工具（Claude Code / 其他支持 SKILL.md 的 Agent）都能直接读到：

| Skill | 什么时候用 |
| --- | --- |
| `filereader-spec` | 判断某需求能不能做、核对文档口径、避免重提已被否决的方案 |
| `filereader-swift-arch` | 新增 Swift 文件、改模块、决定逻辑放 Core 还是 UI |
| `filereader-ios-ui` | 改界面、配色、字号、按钮、导航、阅读器工具条 |
| `filereader-unverified-delivery` | 无 Xcode 环境下交付，说明哪些已验证哪些没有 |
| `mobile-ios-design` | 通用 HIG 基线（第三方，MIT，来源 wshobson/agents） |

内容用相对路径表述（"本仓库根目录"、`docs/当前需求规格.md`），仓库移动位置不需要改内容。这里是这 5 个 Skill 的**唯一副本**——用户级 `.user_skills/` 下的同名目录已移除，避免两处漂移；改规则只改这里。

## 验证边界

| 项目 | 状态 |
| --- | --- |
| 语法解析（`swiftc -parse`） | 已执行 —— 85 个文件全通过（Sources 60 / PureTests 16 / CoreTests 3 / EPUB 子包 6），UI 层文件在 Windows 上也会完整解析 |
| 编译（`swift build` / Xcode） | 未执行 —— Windows 无 iOS SDK；iOS 侧由 `.github/workflows/ios-simulator.yml` 在 macOS runner 上做 |
| 单元测试（`FileReaderPure`） | 已执行 —— **155 例全通过**（XCTest 84 + swift-testing 71），Windows 11 + Swift 6.1 |
| 端到端 harness | 已执行 —— **69 项全通过**（真实文件系统上跑导入→改名→移动→回收站→搜索→批量→撤销→收件箱→EPUB 续读） |
| `FileReaderCoreTests` 22 例（SwiftData / PDFKit） | 未执行 —— 需 macOS 上 `swift test`；UI 层已按 `#if !os(macOS)` 排除，整包可编译 |
| 文件夹网格、最近阅读进度、亮度还原 | 未执行 —— 需模拟器/真机走查 |
| 真机 V1–V9（quadPoints 三端对齐、写回保真、ink/stamp 兼容性等） | 未执行 —— 需 macOS + 真机 |
| 划选工具条（`PDFViewSelectionChanged` 通知、坐标换算、与划词手势的冲突） | 未执行 —— 需真机；代码里已按「有选区不 toggle 工具条」规避 |
| QuickLook 打开 DOCX / XLSX / PPTX / ZIP | 未执行 —— 需真机确认不崩、正文可读 |
| 深浅色外观、Dynamic Type 放大、VoiceOver、44pt 命中区 | 未执行 —— 需模拟器逐项走查 |
| 静态自检（括号配平、禁用 API、裸 RGB 扫描、目录与 target 对应） | 已执行，结果见交付说明 |
| 隐私清单结构（XML 可解析、三类 API 与原因码齐全、顶层键为布尔/空数组） | 已执行 —— XML 解析通过；`plutil` 与 App Store 上传校验需 macOS/Xcode |

未能在本机验证的结论一律记为 `identified`，不得写成「已通过」。