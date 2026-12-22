// swift-tools-version: 6.0
// 文档依据：docs/当前需求规格.md §12 技术架构、§15 交付顺序
//
// 包分成两层，目的是让「纯逻辑」能离开 macOS 验证：
// - FileReaderPure：只 import Foundation（命名、路径、文件操作、导入限制、格式路由、回收站、
//   DOCX 文本替换、显示设置）。Windows / Linux 上可直接 `swift test`。
// - FileReaderCore / FileReaderUI / FileReaderCoreTests：依赖 SwiftData、PDFKit、SwiftUI，
//   只在 macOS 上声明（`#if os(macOS)`），`swift test` 需要 macOS + Xcode 16（Swift 6）。
//
// iOS 侧不受影响：FileReaderUI 仍只依赖 FileReaderCore，Core 用 `@_exported` 重新导出 Pure。

import PackageDescription

var products: [Product] = [
    .library(name: "FileReaderPure", targets: ["FileReaderPure"])
]

var packageDependencies: [Package.Dependency] = []

var targets: [Target] = [
    .target(
        name: "FileReaderPure",
        path: "Sources/FileReaderPure"
    ),
    .testTarget(
        name: "FileReaderPureTests",
        dependencies: ["FileReaderPure"],
        path: "Tests/FileReaderPureTests"
    ),
    // 可执行的实测入口：在真实文件系统上跑完「导入 → 改名 → 移动 → 回收站 → 搜索 → 批量 → 撤销」，
    // 不依赖 SwiftUI，所以 Windows / Linux 也能真跑（见 scripts/run-harness.ps1）。
    .executableTarget(
        name: "FileReaderHarness",
        dependencies: ["FileReaderPure"],
        path: "Sources/FileReaderHarness"
    )
]

#if os(macOS)
products.append(.library(name: "FileReaderCore", targets: ["FileReaderCore"]))
products.append(.library(name: "FileReaderUI", targets: ["FileReaderUI"]))

// v3.1.1 依赖准入：三项证据齐全后才登记。
// 只写在 macOS 分支里：Windows / Linux 的包图里没有它，纯逻辑层 `swift test`
// 既不需要拉取、也不需要编译第三方源码。
// ZIPFoundation：MIT，用 Readium 维护的 3.x fork（`readium/ZIPFoundation`）。
// 为什么不用 weichsel 上游：上游最新只到 0.9.21，而 Readium swift-toolkit 3.11.1
// 依赖的是 readium fork 的 3.x；两个仓库同名、SwiftPM 的 package identity 都是
// `zipfoundation`，同一个包图里装不下两个版本，Xcode 解析会直接报依赖冲突。
// 3.x 的解包入口是 async 的（`unzipItem(at:to:...)`），调用方相应改成 await。
packageDependencies.append(
    .package(url: "https://github.com/readium/ZIPFoundation.git", from: "3.0.1")
)

targets.append(contentsOf: [
    .target(
        name: "FileReaderCore",
        dependencies: [
            "FileReaderPure",
            // 文档 §12 依赖准入：MIT + 可编译 release tag（3.0.1）+ Package.swift 平台声明（macOS 11 / iOS 13）
            .product(name: "ReadiumZIPFoundation", package: "ZIPFoundation")
        ],
        path: "Sources/FileReaderCore"
    ),
    .target(
        name: "FileReaderUI",
        dependencies: ["FileReaderCore"],
        path: "Sources/FileReaderUI"
        // 这一层只给 iOS 用：每个文件首行是 `#if !os(macOS)`，在 macOS 上编译成空模块。
        // 目的是让 macOS 上的整包 `swift test`（CoreTests 22 例）不被 iOS-only 的
        // PDFReaderView / QuickLookReaderView / UIKit 视图卡住；Windows 上守卫为真，
        // scripts/parse-check.ps1 仍能覆盖这些文件的语法。
    ),
    .testTarget(
        name: "FileReaderCoreTests",
        dependencies: ["FileReaderCore"],
        path: "Tests/FileReaderCoreTests"
    )
])
#endif

let package = Package(
    name: "FileReaderKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: products,
    dependencies: packageDependencies,
    targets: targets
)