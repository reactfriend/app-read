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

var targets: [Target] = [
    .target(
        name: "FileReaderPure",
        path: "Sources/FileReaderPure"
    ),
    .testTarget(
        name: "FileReaderPureTests",
        dependencies: ["FileReaderPure"],
        path: "Tests/FileReaderPureTests"
    )
]

#if os(macOS)
products.append(.library(name: "FileReaderCore", targets: ["FileReaderCore"]))
products.append(.library(name: "FileReaderUI", targets: ["FileReaderUI"]))

targets.append(contentsOf: [
    .target(
        name: "FileReaderCore",
        dependencies: ["FileReaderPure"],
        path: "Sources/FileReaderCore"
    ),
    .target(
        name: "FileReaderUI",
        dependencies: ["FileReaderCore"],
        path: "Sources/FileReaderUI"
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
    dependencies: [
        // v3.1.1 依赖准入：三项证据齐全后才在此登记。
        // ZIPFoundation / SwiftSheets 尚未接入，见 README「依赖状态」。
    ],
    targets: targets
)