#if !os(macOS)
import UIKit

/// 文档 §10：亮度设置要真的作用到屏幕，而不只是存一个数。
///
/// 用的是 `UIScreen.main.brightness`（全局系统亮度），所以退出阅读器必须还原——
/// 否则用户回到桌面会发现整个手机被 App 调暗了。
///
/// 不用 `@MainActor` 修饰整个类型：属性初始化发生在非隔离上下文，
/// 而 UIKit 的亮度读写又只能主线程碰，这里用 `assumeIsolated` 在调用点断言。
public final class BrightnessController {

    private var original: CGFloat?
    private var applied: CGFloat?

    public init() {}

    /// 首次调用记下系统原值，之后只改不覆盖原值。
    public func apply(_ value: Double) {
        MainActor.assumeIsolated {
            let target = CGFloat(min(max(value, 0), 1))
            if original == nil { original = UIScreen.main.brightness }
            guard applied != target else { return }
            applied = target
            UIScreen.main.brightness = target
        }
    }

    /// 离开阅读器时还原。
    public func restore() {
        MainActor.assumeIsolated {
            guard let original else { return }
            UIScreen.main.brightness = original
            self.original = nil
            applied = nil
        }
    }
}
#endif