import SwiftUI
import SwiftData
import FileReaderCore
import FileReaderUI
// EPUB 渲染在 iOS-only 子包里（Readium 只支持 iOS），经工厂注册接进来
import FileReaderEPUB

/// 应用入口。本文件不在 Package.swift 的 target 里：
/// 需在 macOS 上用 Xcode 打开 `FileReader.xcodeproj`（由 `project.yml` 经 XcodeGen 生成）。
@main
struct FileReaderApp: App {

    init() {
        // 必须在第一个 ReaderView 出现前注册，否则 EPUB 会先落到「引擎未加载」提示页
        MainActor.assumeIsolated {
            FileReaderEPUB.register()
        }
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .tint(.accentColor)
        }
        // 文档 §12：旁挂记录（最近阅读、待同步标记）走 SwiftData；
        // 正文永远是文件系统里的原文件，库坏了不影响打开。
        .modelContainer(PersistenceSchema.shared)
    }
}
