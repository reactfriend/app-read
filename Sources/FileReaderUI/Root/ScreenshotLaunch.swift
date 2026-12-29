#if !os(macOS)
import Foundation
import FileReaderCore

/// 只为 CI 截图服务：用启动参数把 App 直接带到某一屏。
///
/// 为什么需要它：`simctl` 只能启动 App 和截屏，点不了按钮。要在没有交互的模拟器里
/// 拍到「最近阅读 / 设置 / 回收站 / 阅读器」，只能让 App 自己按参数走进那一屏。
///
/// 只在 DEBUG 生效：Release 里所有入口都返回空，正常启动行为与之前完全一致。
///
/// `public` 是因为 `FileReaderEPUB` 是独立子包：EPUB 阅读器要知道「这次打开是不是
/// 被 CI 放慢了」，只能通过这个公开入口读；成员除了下面这一项都是 internal。
public enum ScreenshotLaunch {

    /// `-frTab library|recent|settings`
    static var tabIndex: Int? {
        #if DEBUG
        switch value(for: "-frTab") {
        case "library": return 0
        case "recent": return 1
        case "settings": return 2
        default: return nil
        }
        #else
        return nil
        #endif
    }

    /// `-frOpenFile <Documents 下的相对路径>`：启动即进阅读器
    static var openRelativePath: String? {
        #if DEBUG
        value(for: "-frOpenFile")
        #else
        nil
        #endif
    }

    /// `-frRecycleBin`：切到设置并弹出回收站
    static var wantsRecycleBin: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-frRecycleBin")
        #else
        false
        #endif
    }

    /// `-frShowChrome`：阅读器一进来就展开工具条。
    /// 正常使用是点一下才出工具条（沉浸阅读），但截图没有手指，看不到就白拍。
    static var showsReaderChrome: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-frShowChrome")
        #else
        false
        #endif
    }

    /// `-frSeedTrash <文件名>`：造一个待删文件，再走产品自己的 `moveToTrash`。
    /// 不手写 `.trash/manifest.json`——清单格式归 `TrashStore` 管，脚本抄一份迟早对不上。
    static func seedTrashIfNeeded(in documents: URL) {
        #if DEBUG
        guard let name = value(for: "-frSeedTrash") else { return }
        let store = TrashStore(rootURL: documents)
        guard store.load().isEmpty else { return }

        let fileURL = documents.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? "截图占位：这条文件用来演示回收站的恢复与彻底删除。"
                .write(to: fileURL, atomically: true, encoding: .utf8)
        }
        _ = try? store.moveToTrash(at: fileURL, isDirectory: false, relativePath: name)
        #endif
    }

    /// `-frRename "旧名:新名"`：模拟「App 没运行时文件在系统「文件」App 里被改名」。
    /// 必须在 `PersistenceCascade.reconcile` 之前执行，才等价于真实的外部改名时序（T2）。
    static func applyExternalRenameIfNeeded(in documents: URL) {
        #if DEBUG
        guard let spec = value(for: "-frRename") else { return }
        let parts = spec.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return }
        let old = documents.appendingPathComponent(String(parts[0]))
        let new = documents.appendingPathComponent(String(parts[1]))
        let fm = FileManager.default
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        try? fm.moveItem(at: old, to: new)
        #endif
    }

    /// `-frOpenDelayMs <毫秒>`：给「打开慢」造一个可控的窗口，好在 CI 上拍到目录先出（T6）。
    /// 只在 DEBUG 生效，Release 里永远为 nil。
    public static var openDelayMilliseconds: Int? {
        #if DEBUG
        guard let raw = value(for: "-frOpenDelayMs"), let ms = Int(raw), ms > 0 else { return nil }
        return ms
        #else
        return nil
        #endif
    }

    #if DEBUG
    private static func value(for flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag),
              arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
    #endif
}

/// `fullScreenCover(item:)` 要求 Identifiable，URL 本身不是。
struct ScreenshotFile: Identifiable {
    let url: URL
    var id: String { url.path }
}
#endif
