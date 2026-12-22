#if !os(macOS)
import UIKit

/// 文档 §10：亮度设置要真的作用到屏幕，而不只是存一个数。
///
/// 用的是 `UIScreen.main.brightness`（全局系统亮度），所以退出阅读器必须还原——
/// 否则用户回到桌面会发现整个手机被 App 调暗了。
///
/// 类型本身不标 `@MainActor`：`@State private var brightness = BrightnessController()`
/// 的属性初始化可能发生在非隔离上下文，标在类型上会连 `init` 一起隔离。改成只把
/// 触到 `UIScreen` 的两个方法隔离——原来包 `MainActor.assumeIsolated`，那个闭包是
/// `@Sendable` 的，捕获非 Sendable 的 self 在 Swift 6 下会报 sending 'self' risks
/// causing data races。
public final class BrightnessController {

    private var original: CGFloat?
    private var applied: CGFloat?

    public init() {}

    /// 首次调用记下系统原值，之后只改不覆盖原值。
    @MainActor
    public func apply(_ value: Double) {
        let target = CGFloat(min(max(value, 0), 1))
        if original == nil { original = UIScreen.main.brightness }
        guard applied != target else { return }
        applied = target
        UIScreen.main.brightness = target
    }

    /// 离开阅读器时还原。
    @MainActor
    public func restore() {
        guard let original else { return }
        UIScreen.main.brightness = original
        self.original = nil
        applied = nil
    }
}
#endif
