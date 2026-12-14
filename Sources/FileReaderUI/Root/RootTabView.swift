import SwiftUI
import FileReaderCore

/// 底部三 Tab：文件库 / 最近阅读 / 设置（文档 §3）。
public struct RootTabView: View {

    public init() {}

    public var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("文件库", systemImage: "folder") }

            RecentView()
                .tabItem { Label("最近阅读", systemImage: "clock") }

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .task {
            // 文档 §4.3 / §4.4：启动时做一次回收站惰性清理，过期条目直接删掉
            purgeExpiredTrash()
        }
    }

    private func purgeExpiredTrash() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        _ = TrashStore(rootURL: documents).purgeExpired()
    }
}