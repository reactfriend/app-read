#if !os(macOS)
#if canImport(SwiftUI)
import SwiftUI

/// EPUB 渲染引擎的注册点（文档 §9）。
///
/// Readium swift-toolkit 只声明 iOS 平台，不能直接进 `FileReaderKit`——
/// 那会让 macOS 上的 `swift test` 整包解析失败。于是依赖方向反过来：
/// iOS-only 的 `FileReaderEPUB` 子包实现渲染，App 启动时把入口注册进来，
/// UI 层只认这个「URL → 视图」的约定，不认 Readium。
///
/// 未注册时（macOS 测试、或 App 忘了注册）读 `nil`，由 `ReaderView` 回落提示页，
/// 而不是崩在 `fatalError` 上。
@MainActor
public enum EpubReaderFactory {

    public typealias Builder = @MainActor (URL) -> AnyView

    private static var builder: Builder?

    public static func register(_ builder: @escaping Builder) {
        Self.builder = builder
    }

    public static var isRegistered: Bool { builder != nil }

    /// 清掉注册（测试用：验证未注册时的回落路径）。
    public static func reset() {
        builder = nil
    }

    public static func makeView(for fileURL: URL) -> AnyView? {
        builder?(fileURL)
    }
}
#endif
#endif
