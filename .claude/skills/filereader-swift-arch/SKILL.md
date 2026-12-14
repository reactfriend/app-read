---
name: filereader-swift-arch
description: FileReader 原生 iOS 工程（本仓库根目录）的代码分层、命名、并发与测试约定。当要在这个工程里新增 Swift 文件、改现有模块、接 PDFKit/SwiftData、写单元测试，或判断某段逻辑该放 Core 还是 UI 时使用。
---

# FileReader Swift 分层约定

工程根：本仓库根目录（SwiftPM 包 `FileReaderKit` + `App/` 下的 SwiftUI 入口）。文档：`docs/当前需求规格.md`（随工程一起存放）。

## 目录即分层

```
app-read/
├── Package.swift                 # FileReaderCore / FileReaderUI / CoreTests
├── docs/当前需求规格.md
├── Sources/FileReaderCore/       # 纯逻辑：可测、无 UI 依赖
│   ├── Naming/FileNaming.swift
│   ├── Limits/ImportLimits.swift
│   ├── Models/PendingAnnotationSync.swift
│   ├── PDF/PDFAnnotationController.swift
│   ├── PDF/PageModeMapping.swift
│   ├── Office/DocxLiteralEditor.swift
│   └── Settings/ReaderSettings.swift
├── Sources/FileReaderUI/         # SwiftUI 视图 + 视图模型
├── Tests/FileReaderCoreTests/
└── App/                          # @main 入口、Info.plist、接入说明
```

规则：

- Core 不 import SwiftUI，不持有 `@Observable`/`ObservableObject`；能返回值的不要发通知。
- UI 不直接做文件与 XML 操作，一律经 Core；Core 文件按功能一文件一类型，命名与文档术语一致（`PendingAnnotationSync`、`DocxLiteralEditor`、`quadrilateralPoints`）。
- 平台差异用 `#if canImport(UIKit)` 收在一个 `PlatformColor` 别名的文件里，不要散落 `UIColor`/`NSColor` 分支。
- PDFKit 类型（`PDFAnnotation`、`PDFDocument`）只在 `PDF/` 目录出现，UI 只传 `PDFView` 与 URL。

## 并发与状态

- 写盘、解压、XML 编辑放在 `actor`（如 `PDFAnnotationStore`、`DocxLiteralEditor` 内部串行）；UI 侧 `Task { await ... }`，不阻塞主线程。
- 主线程只做 `@MainActor` 标注的视图模型状态变更；跨 actor 传递的值类型必须 `Sendable`。
- 错误一律 `enum ...: Error, Equatable`，带用户可读 `errorDescription`；UI 不展示原始 error 描述。
- 不吞错误：可恢复的走状态字段（如 `hasUnsavedChanges`），不可恢复的抛出并由调用方决定提示。

## 命名与风格

- 与文档一致的英文标识符 + 中文文案；文案集中在 `Strings.swift`，不散落在视图里。
- 布尔值 `is/has/should` 前缀；页码 `pageIndex`（0 基）与 `pageNumber`（1 基）不得混用，类型上区分或命名写死。
- 魔法数字进常量或 Core 的配置类型：500 MB、200 项、30 天、12–32 字号、44 pt 触控。

## 测试

- 每个 Core 类型至少一个测试文件；纯逻辑优先，不依赖模拟器。
- 文件系统测试用临时目录并在 `tearDown` 清理；不写进用户的 `Documents`。
- 涉及 PDF 的测试标 `#if canImport(PDFKit)`；无法在 CI 跑的用例单独列在 `Tests/Manual/` 并写明真机前置条件。
- 交付时说明哪些测试"未实际运行"——本机无 Swift 工具链时不得声称通过。