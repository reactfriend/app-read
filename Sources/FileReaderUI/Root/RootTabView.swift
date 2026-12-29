#if !os(macOS)
import SwiftUI
import SwiftData
import FileReaderCore

/// 底部三 Tab：文件库 / 最近阅读 / 设置（文档 §3）。
///
/// 启动顺序是固定的（文档 §4.4）：
/// 1. 回收站惰性清理（过期 30 天的真删掉）；
/// 2. 确保「收件箱」存在（其他 App 送来的文件得有地方落）；
/// 3. 旁挂记录对账（文件没了就清记录）；
/// 4. 再放 TabView 出来，各页自己去读文件系统。
///
/// 顺序不能反：先放界面再清库，用户会看到几条点进去打不开的「最近阅读」。
public struct RootTabView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @State private var isReady = false
    @State private var inbox = InboxStore()
    /// 全局唯一的设置存储（BUG 清单 B28）：各页只读这一份，避免各自 `SettingsStore()`
    /// 读到陈旧副本、写回时把别人刚存的覆盖抹掉。
    @State private var settings = SettingsStore()
    /// 撤销栈也必须是全库唯一的一份（BUG 清单 B36）：`DirectoryView` 每个目录一个实例，
    /// 栈跟着目录走的话，在根目录删完进子文件夹，「撤销」就凭空消失了。
    @State private var undo = LibraryUndoStore()

    /// 当前 Tab：给 CI 截图用启动参数指定，正常启动就是 0（文件库）
    @State private var selectedTab = 0
    /// 截图专用：启动即打开的阅读器、启动即弹出的回收站
    @State private var screenshotFile: ScreenshotFile?
    @State private var showTrashForScreenshot = false

    public init() {}

    public var body: some View {
        Group {
            if isReady {
                TabView(selection: $selectedTab) {
                    LibraryView()
                        .tabItem { Label("文件库", systemImage: "folder") }
                        .tag(0)

                    RecentView()
                        .tabItem { Label("最近阅读", systemImage: "clock") }
                        .tag(1)

                    SettingsView()
                        .tabItem { Label("设置", systemImage: "gearshape") }
                        .tag(2)
                }
            } else {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { launch() }
        // 截图专用入口（ScreenshotLaunch 内部只在 DEBUG 放行，Release 里永远为 nil）
        .fullScreenCover(item: $screenshotFile) { file in
            ReaderView(fileURL: file.url)
        }
        // 截图入口也走整页：回收站在真实路径里是「设置 → 下钻」的一整页，
        // 这里若用 sheet，截图和录屏会呈现成一张底部伸缩卡，与实际形态不符。
        .fullScreenCover(isPresented: $showTrashForScreenshot) {
            NavigationStack {
                RecycleBinView()
            }
        }
        // 文档 §5 收件箱：其他 App「用 FileReader 打开」送进来的文件先进收件箱
        .onOpenURL { url in
            inbox.receive([url])
        }
        // 长期在前台挂着也不留过期垃圾：每次回到前台再按 30 天规则清一次
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isReady {
                purgeExpiredTrash(TrashStore(rootURL: documentsURL))
            }
        }
        // B37：这两个注入必须挂在整条修饰链的最外层（放在 `.fullScreenCover` / `.sheet` 之后）。
        // 写在前面时，弹层内容是「presentation 修饰器」创建的兄弟子树，拿不到本层注入的值，
        // 于是 `.fullScreenCover` 里的阅读器、`.sheet` 里的回收站读 `@Environment(SettingsStore.self)`
        // 直接 crash（表现为一进这两屏就回桌面）。Tab 内的页面在 Group 之下，所以一直没暴露。
        .environment(inbox)
        .environment(settings)
        .environment(undo)
    }

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    private func launch() {
        guard !isReady else { return }

        let documents = documentsURL
        let trash = TrashStore(rootURL: documents)

        // 1. 文档 §4.3：回收站惰性清理；过期 = 真删，连带清掉它的记录
        purgeExpiredTrash(trash)

        // 2. 文档 §4.4：确保「收件箱」存在。建不出来只记错误，不阻断启动
        inbox.prepareOnLaunch()

        // T2：外部改名要先落到磁盘，再走进对账——顺序反了就测不到「指纹把记录搬过去」
        ScreenshotLaunch.applyExternalRenameIfNeeded(in: documents)

        // 3. 文档 §4.4：文件系统是真相。仍在回收站里的文件不算「消失」，
        //    记录要留着，否则恢复回来就丢了读到第几页（BUG清单 B04）
        let restorable = trash.load().map {
            PersistenceCascade.PreservedPath(
                relativePath: $0.originalRelativePath,
                isDirectory: $0.isDirectory
            )
        }
        let reconciled = PersistenceCascade.reconcile(
            rootURL: documents,
            context: modelContext,
            preserving: restorable,
            identity: { FileIdentityHasher.bookID(of: $0) }
        )
        // 内容指纹把记录搬到新路径后，书签 / 画线 / 文件级设置跟着一起走（T2）
        for pair in reconciled.repointed {
            settings.rekey(relativePath: pair.from, to: pair.to)
        }

        isReady = true
        applyScreenshotRoute()
    }

    /// CI 截图用：按启动参数落到指定 Tab / 阅读器 / 回收站。
    /// 不在参数里就什么都不做，正常启动的路径完全不变。
    private func applyScreenshotRoute() {
        ScreenshotLaunch.seedTrashIfNeeded(in: documentsURL)

        if let tab = ScreenshotLaunch.tabIndex {
            selectedTab = tab
        }
        if let path = ScreenshotLaunch.openRelativePath {
            screenshotFile = ScreenshotFile(url: documentsURL.appendingPathComponent(path))
        }
        if ScreenshotLaunch.wantsRecycleBin {
            selectedTab = 2
            showTrashForScreenshot = true
        }
    }

    /// 过期项是永久删除，必须级联；仅仅「移入回收站」不级联。
    private func purgeExpiredTrash(_ store: TrashStore) {
        for entry in store.purgeExpired() {
            PersistenceCascade.remove(
                relativePath: entry.originalRelativePath,
                isDirectory: entry.isDirectory,
                context: modelContext
            )
        }
    }
}
#endif
