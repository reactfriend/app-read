---
name: filereader-unverified-delivery
description: 在无 Xcode / Swift 工具链的环境（如当前 Windows 机器）交付 FileReader 源码时的验证纪律与话术。当要产出或修改这个项目的 Swift 代码、跑不了编译与真机、需要说明"哪些已验证哪些没有"，或判断某步能否算完成时使用。
---

# 无工具链交付纪律

本机是 Windows，工程在本仓库根目录，`swift` 与 `xcodebuild` 均不存在。因此：**源码完成 ≠ 功能完成**。所有交付必须按下面的口径说，不允许用"应该没问题""已实现"替代。

## 交付前必做（不依赖编译器的检查）

1. 括号与花括号配平、`#if` 与 `#endif` 成对：用脚本统计，不能只靠眼看。
2. 交叉引用：`Package.swift` 里声明的 target 目录全部存在；每个 `import` 的模块在 `Package.swift` 依赖里能找到。
3. 类型名、方法名与文档 §6/§8/§12 的术语逐字对齐（`PendingAnnotationSync`、`DocxLiteralEditor`、`quadrilateralPoints`）。
4. 搜索一遍禁用的 API：`shouldDisplay`、`UISwipeGestureRecognizer`、`pageOverlayViewProvider`、`libmobi`；出现在代码里即为越界。
5. 单元测试文件与 Core 类型一一对应；测试里不做真实网络与用户目录写入。

## 状态口径（写进交付说明）

| 状态 | 含义 | 允许的措辞 |
|---|---|---|
| `source-only` | 代码已产出，未编译 | "已产出源码，未编译验证" |
| `identified` | 用例已定义，未执行 | "用例已列出，未执行" |
| `blocked` | 需 macOS / 真机 | "阻塞在 macOS 环境" |
| `verified` | 实际执行并通过 | **本机不得使用** |

禁止的表述：「已完成」「可用」「跑通了」「测试通过」——除非真的执行过。

## 真机迁移清单（交给用户 / 后续环境）

切到 macOS 后按序执行，并回填结果：`swift build` → `swift test` → 在 Xcode 建 App target 并挂 `FileReaderKit` → 按 §13.4 V1–V9 逐项验证。V1–V5 与本次 PDF 批注代码直接相关，V6–V9 属于后续模块。

## 交付话术模板

> 本次产出：<文件清单与职责>。
> 已做的检查：括号配平、target 目录存在、禁用 API 扫描、测试文件对应。
> 未验证：编译、单元测试执行、PDFKit 真机行为（V1–V5）。
> 下一步：macOS 上 `swift build && swift test`，再按 §13.4 跑真机清单。