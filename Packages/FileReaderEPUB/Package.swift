// swift-tools-version: 6.0
import PackageDescription

/// EPUB 渲染只在 iOS 成立：Readium swift-toolkit 的 `Package.swift` 只声明 `.iOS`，
/// 所以它不能进根包（根包同时声明 macOS，会让 macOS 上的 `swift test` 整包解析失败）。
/// 这里做成 iOS-only 子包，由 Xcode 的 App target 链接；根包的 `FileReaderUI`
/// 通过 `EpubReaderFactory` 注册点反向取得渲染入口，不直接依赖 Readium。
///
/// 语言模式固定 v5：SwiftUI 视图与 UIKit 控制器的隔离标注在 v6 严格并发下会放大
/// 一批与阅读器无关的告警，这里不值得为此改写视图层。
let package = Package(
    name: "FileReaderEPUB",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "FileReaderEPUB", targets: ["FileReaderEPUB"]),
    ],
    dependencies: [
        // BSD-3-Clause；3.11.1 是当前最新 stable（4.0.0 只有 alpha）
        .package(url: "https://github.com/readium/swift-toolkit.git", from: "3.11.1"),
        // 显式给 name，和根包在 Xcode 里的包名一致，避免同一路径被当成两个包
        .package(name: "FileReaderKit", path: "../.."),
    ],
    targets: [
        .target(
            name: "FileReaderEPUB",
            dependencies: [
                .product(name: "ReadiumShared", package: "swift-toolkit"),
                .product(name: "ReadiumStreamer", package: "swift-toolkit"),
                .product(name: "ReadiumNavigator", package: "swift-toolkit"),
                .product(name: "FileReaderPure", package: "FileReaderKit"),
                .product(name: "FileReaderCore", package: "FileReaderKit"),
                .product(name: "FileReaderUI", package: "FileReaderKit"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
