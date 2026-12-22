---
name: filereader-ios-ui
description: FileReader（app-read）iOS 界面的视觉与交互口径。要改 SwiftUI 视图、配色、字号、按钮、导航、阅读器工具条，或判断某处 UI 是否符合 HIG 与本项目硬约束时使用。含 5 套主题的语义色映射、Dynamic Type 例外、44pt 命中区、三 Tab 层级与本项目禁止的写法。
---

# FileReader iOS 界面口径

工程：本仓库根目录（`app-read`）。通用 HIG 基线见 `mobile-ios-design`，本文件只写"这个 App 特有、通用 skill 不知道"的部分；两者冲突时以本文件为准。

## 不可协商

- 颜色只有两个来源，视图里不写 `Color(red:green:blue:)`、不写 `.white`/`.black` 字面量：
  - **App 外壳**（Tab、列表、设置、面板、空态、提示）→ `Tokens.UI.*`，取的是 UIKit 系统语义色，系统切深色时调用方不用判断 `colorScheme`；
  - **阅读器内部**（正文、页面底色、阅读器工具条）→ `Tokens.palette(for:)` 的 5 套主题。
  - 两者不要混用：外壳不跟随阅读主题，阅读器不取 `Tokens.UI`。
  - 唯一例外是签名板：它要把笔画真正烤进 PDF，所以固定 `Tokens.UI.signaturePaper` / `signatureInk`（白纸黑墨），不跟外观变。
- 每套主题都必须有 light / dark 两组值，通过 `Tokens.dynamic(light:dark:)` 交给系统外观切换；不允许"选了羊皮纸就与系统深色模式脱钩"。
- 界面文字用 `Tokens.textStyle(.body/.headline/.footnote/...)`，禁止 `.font(.system(size:))`（阅读正文除外，见下）。
- 可点区域边长 ≥ `Tokens.minHitTarget`（44pt）；图标按钮必须显式撑满 44×44 并加 `.contentShape(Rectangle())`。
- 所有图标是 SF Symbols，不引第三方图标字体。
- 顶部/底部工具条用 `safeAreaInset` 或 List/Form 原生容器，不叠绝对定位的浮动胶囊。

## 字号的两个世界

| 场景 | 做法 | 理由 |
| --- | --- | --- |
| 界面文字（标题、列表、按钮、表单） | 语义字号，跟随 Dynamic Type | HIG 要求；系统字号调大时界面必须跟着变 |
| 阅读正文 | `Tokens.readingFont(size:family:)`，12–32，用户显式设定 | 阅读器的字号是内容属性，不是界面属性；用户已能精确控制 |

不要把阅读正文的固定字号"顺手"套到列表和按钮上——这是这个 App 早先看起来像网页的主因。

## 5 套主题的语义映射

| 主题 | background | surface | ink（正文） |
| --- | --- | --- | --- |
| 浅色 | 系统分组底色（浅/深双值） | 卡片白（深色下为 #28282B） | 近黑 / 近白 |
| 羊皮纸 | 米色 0.961/0.933/0.886（深色下为暖黑） | 略亮米色 | 暖褐 #3A3128 / #E7E0D4 |
| 护眼绿 | 淡绿 0.878/0.918/0.855（深色下为墨绿黑） | 略亮绿 | 深绿 #212F21 / #DEEAD9 |
| 深色 | #1C1C1E | #28282B | #E6E6E6 |
| 纯黑 | 纯黑 | #121212 | #DBDBDB（不纯白，避免 OLED 光晕） |

`label` / `secondaryLabel` / `separator` 也必须成对给值，不要只改背景。

## 公共组件（先找组件，再动手写）

`Sources/FileReaderUI/Design/Components/`。新页面先看这五个能不能用，**不要再复制一遍 HStack / ToolbarItem**。

| 组件 | 用于 | 关键参数 |
| --- | --- | --- |
| `FRListRow` | 任何「图标 + 标题 + 副标题」的行（文件库、最近阅读、回收站、移动目标、批注） | `icon` / `title` / `subtitle` / `trailingText` / `progress` / `leadingInset` / `accessibilityLabel` |
| `FRSheetScaffold` | 任何 `.sheet` 面板的外壳 | `title`，`cancelTitle` 传 nil 无取消（信息面板），`confirmTitle` 传 nil 无右上角动作（移动到），`confirmDisabled` |
| `FREmptyState` | 空列表、读不到、隐藏态这类占位 | `title` / `systemImage` / `message` / `actionTitle`+`action`（可无） |
| `FRStatusText` | 面板里的一句提示或报错 | `text`，`kind: .hint`（次要灰）/ `.error`（系统红） |
| `FRLoadingView` | 整页加载态 | 可选 `title` |

间距只从 `Tokens.Spacing`（`xxs 2 / xs 4 / s 8 / m 12 / l 16 / xl 24`）取，图标列宽用 `Tokens.iconColumn`（28），圆角用 `Tokens.cornerRadius`。

## 层级与导航

- 底部三 Tab：文件库 / 最近阅读 / 设置，图标 `folder` / `clock` / `gearshape`；不做第四项。
- 文件库：`List` + `.listStyle(.insetGrouped)`，文件夹段在前、文件段在后；右上角单个「＋」Menu（导入 / 新建文件夹），不铺两个按钮。
- 最近阅读：最多 20 条，按修改时间倒序，只读展示 + 点击进入。
- 阅读器：全屏，隐藏 Tab；工具条**默认隐藏**，点页面淡入（`easeInOut 0.18`），只放 返回 / 显示设置 / 保存批注 三个动作。
- 显示设置面板用 `.sheet` + `.presentationDetents([.height(300)])`，面板内只出现 字号 / 主题 / 页边距 / 翻页；**行距、段距不得出现**（v3.1.1 已删）。

## 禁止的写法（历史踩过）

- `onTapGesture` 当按钮用（无按压反馈、VoiceOver 识别不出）→ 用 `Button` + `.buttonStyle(.plain)`。
- 用 `.frame(height: 56)` 撑行高替代 `.frame(minHeight:)`，Dynamic Type 调大后会被切字。
- 自绘卡片 + 阴影堆叠来"显得精致"——系统 List/Form 分组本身就是层级。
- 把 Web 的 hover / 断点 / `padding: 12px` 语义搬到 SwiftUI。
- 用 `Color.secondary.opacity(...)` 充当分隔线；用 `Tokens.UI.separator` 或 `Divider()`。
- 在视图里重新拼 `Image.frame(width: 28)` + `VStack` + `Spacer` 的列表行，或重写 `NavigationStack` + 两个 `ToolbarItem` 的 sheet 外壳——直接换用上面五个组件。
- 自己给行加 `.frame(minHeight: Tokens.minHitTarget)` 再补 `.contentShape`：`FRListRow` 已经带了，重复写会叠出两层命中区。

## 交付前的界面自查

1. 深浅色各看一眼（模拟器切换外观），确认没有"白底白字"或"深色下仍亮块"。
2. 设置 → 辅助功能 → 更大字体，界面文字要跟着变；阅读正文只随用户设定变。
3. VoiceOver 走一遍三个 Tab + 阅读器工具条，每个可点元素都有 label。
4. 所有可点元素用 44pt 网格量一遍。
5. 本机无 Xcode 时以上全部记为 `identified`，不得写成"已验证"。