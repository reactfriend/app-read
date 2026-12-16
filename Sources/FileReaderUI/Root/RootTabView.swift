import SwiftUI
import SwiftData
import FileReaderCore

/// 底部三 Tab：文件库 / 最近阅读 / 设置（文档 §3）。
///
/// 启动顺序是固定的（文档 §4.4）：
/// 1. 回收站惰性清理（过期 30 天的真删掉）；
/// 2. 旁挂记录对账（文件没了就清记录）；
/// 3. 再放 TabView 出来，各页自己去读文件系统。
///
/// 顺序不能反：先放界面再清库，用户会看到几条点进去打不开的「最近阅读」。
public struct RootTabView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @State private var isReady = false

    public init() {}

    public var body: some View {
        Group {
            if isReady {
                TabView {
                    LibraryView()
                        .tabItem { Label("文件库", systemImage: "folder") }

                    RecentView()
                        .tabItem { Label("最近阅读", systemImage: "clock") }

                    SettingsView()
                        .tabItem { Label("设置", systemImage: "gearshape") }
                }
            } else {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { launch() }
        // 长期在前台挂着也不留过期垃圾：每次回到前台再按 30 天规则清一次
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isReady {
                _ = TrashStore(rootURL: documentsURL).purgeExpired()
            }
        }
    }

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    private func launch() {
        guard !isReady else { return }

        let documents = documentsURL

        // 1. 文档 §4.3：回收站惰性清理
        _ = TrashStore(rootURL: documents).purgeExpired()

        // 2. 文档 §4.4：文件系统是真相，库里指向已消失文件的记录要清掉
        _ = PersistenceCascade.reconcile(rootURL: documents, context: modelContext)

        isReady = true
    }
}