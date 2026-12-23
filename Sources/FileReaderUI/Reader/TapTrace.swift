#if DEBUG && !os(macOS)
import Foundation

/// UI 走查用的点按轨迹（只在 DEBUG 包里存在）。
///
/// 有些问题截屏看不出来——比如「第二下点正文工具条没展开」，到底是手势没进来，
/// 还是进来了被守卫挡回去。这里把关键节点写到沙盒 `Documents/tap.log`，
/// CI 跑完 UI 测试后直接打印出来看。
enum TapTrace {

    static func log(_ message: String) {
        NSLog("[TapTrace] %@", message)

        let line = String(format: "%.3f %@\n", Date().timeIntervalSince1970, message)
        guard let data = line.data(using: .utf8) else { return }
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("tap.log")

        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
#endif
