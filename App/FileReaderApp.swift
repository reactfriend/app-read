import SwiftUI
import SwiftData
import FileReaderCore
import FileReaderUI

/// 应用入口。本文件不在 Package.swift 的 target 里：
/// 需在 macOS 上用 Xcode 新建 iOS App target（最低 iOS 17），把 `App/` 与本目录一起加入工程。
@main
struct FileReaderApp: App {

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