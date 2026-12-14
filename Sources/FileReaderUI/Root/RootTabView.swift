import SwiftUI

/// 底部三 Tab：文件库 / 最近阅读 / 设置（文档 §5）。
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
    }
}