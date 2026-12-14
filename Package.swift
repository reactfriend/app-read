// swift-tools-version: 6.0
// 文档依据：docs/当前需求规格.md §12 技术架构、§15 交付顺序
// 本包只声明 Apple 平台库；Windows 上无法解析 Apple 框架，构建需 macOS + Xcode。

import PackageDescription

let package = Package(
    name: "FileReaderKit",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(name: "FileReaderCore", targets: ["FileReaderCore"]),
        .library(name: "FileReaderUI", targets: ["FileReaderUI"])
    ],
    dependencies: [
        // v3.1.1 依赖准入：三项证据齐全后才在此登记。
        // ZIPFoundation / SwiftSheets 尚未接入，见 README「依赖状态」。
    ],
    targets: [
        .target(
            name: "FileReaderCore",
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
    ]
)