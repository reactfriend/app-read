---
name: filereader-spec
description: 文件阅读 App（FileReader，原生 iOS）的规格与验收口径。当任务是给这个项目加功能、改界面、评估方案、判断某需求能否做，或核对"文档怎么说的"时使用。覆盖硬约束（零收集/三 Tab/许可白名单）、依赖准入三证据、PDF 批注双阶段与显隐、Office 编辑收缩边界，以及文档里已被否决、不得重提的方案。
---

# FileReader 规格口径

工程根：本仓库根目录，SwiftPM 包 `FileReaderKit`。

权威文档：`docs/当前需求规格.md`（v3.1.1，15 章）。与记忆冲突时以文件为准；动工前先读相关章节，不要凭印象。

## 不可协商的约束

- 形态：三 Tab（文件库 / 最近阅读 / 设置）；回收站从设置进入，不单列菜单；阅读器全屏隐藏 Tab。
- 技术：SwiftUI + PDFKit + WKWebView（仅 Kindle/EPUB）+ QuickLook；最低 iOS 17。
- 隐私：零收集、不埋点、不请求 ATT、无广告/分析 SDK、不要求登录。任何"顺手加个统计"的提议都要否掉。
- 许可：只允许 MIT / Apache 2.0 / BSD；libmobi（LGPL）明确不引。
- 范围：不做自有云同步、不做社交、不做完整 Office 编辑器。

## 依赖准入：三项证据

新增第三方库前必须同时拿到：仓库根目录 LICENSE 文件、可编译的 release tag、`Package.swift` 里的平台与最低版本声明。缺一项就不写进文档，也不写进 `Package.swift`。

**已被否决、不得重新提出**：PicoDocs 作 Office 编辑（未核到三项证据）；`PDFAnnotation.shouldDisplay` 做显隐；遮罩层或 `pageOverlayViewProvider` 隐藏批注；在 PDFView 上叠 `UISwipeGestureRecognizer` 做左右翻页；用 `shinjukunian/DocX` 做 DOCX 就地编辑（它是 NSAttributedString→docx 的全量重写）；"恢复未保存的批注修改"（侧挂模型不存几何与正文）。

## 关键设计的正确形态

- PDF 高亮：`selection.selectionsByLine()` 逐行建 annotation，`quadrilateralPoints` 用 ISO 32000 点序 UL→UR→LL→LR；每行一条注释，用 `userName` 存 groupId 串联整组删除；跨页按 `selection.pages` 逐页处理。
- 批注保存：内存编辑 + `PendingAnnotationSync`（fileId / hasUnsavedChanges / pendingCount / summary / lastEditedAt）；写回走「同目录副本 → 校验批注数 → replaceItemAt」；校验失败不覆盖原文件。
- 退出：`confirmationDialog` 三选（保存并退出 / 丢弃 / 取消）；崩溃后只提示已丢弃，不给恢复入口。
- 显隐：`page.annotations` 移入 `hiddenAnnotations[pageIndex]` 再批量加回；隐藏期间新建的批注直接进暂存；**保存前强制先加回**。
- PDF 翻页三档：自动与滚动都映射 `.singlePageContinuous`，翻页映射 `.singlePage`；切档后重置 `autoScales` 并 `layoutDocumentView()`；PDF 不提供左右滑动翻页，UI 要写明。
- Office：XLSX 用 SwiftSheets 改 `CellValue`（不重算公式）；DOCX 只替换单个 `<w:t>`，跨 run 命中即拒绝；PPTX 只预览 + 外部打开。
- 命名：≤80 字符、禁 `/ \ : * ? " < > |`、同层大小写不敏感判重；用户输入冲突阻止，系统落位自动递增 `名称 1.ext`，粘贴用 `名称 副本.ext`。

## 判断顺序

1. 先定位这条需求在文档里的章节号与原文，再谈实现。
2. 与硬约束冲突 → 直接说不可做并给替代，不要"先做了再说"。
3. 文档没写的细节 → 按相邻章节的既有产品行为推，并在交付里标为推断。
4. 文档自身矛盾 → 指出来并给唯一结论，不要同时保留两种写法（v3.0.0 就吃过这个亏）。