import SwiftUI
import UIKit
import ReadiumNavigator
import ReadiumShared
import FileReaderPure

/// 把 Readium 的 `EPUBNavigatorViewController` 交给 SwiftUI，并把位置回调转成纯层类型。
///
/// 这个 VC 由 `EpubReaderModel` 创建（打开与续读都在那边），这里只负责：
/// 挂 delegate、抑制「恢复位置前的假回调」、把每次真实翻页通知出去。
struct EpubNavigatorView: UIViewControllerRepresentable {

    let navigator: EPUBNavigatorViewController
    /// 位置回调带上章节名：书签要按章节显示，引擎侧的 `Locator.title` 就是它，
    /// 放下游再回查一次章节纯属多余（而且流式排版里没有可靠的页码可查）。
    let onLocationChange: (EpubLocation, String?) -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onLocationChange: onLocationChange, onError: onError)
    }

    func makeUIViewController(context: Context) -> EPUBNavigatorViewController {
        navigator.delegate = context.coordinator
        return navigator
    }

    func updateUIViewController(_ controller: EPUBNavigatorViewController, context: Context) {
        // 设置改动经 `submitPreferences` 走模型，这里不重复提交；
        // 但 SwiftUI 可能重建 representable，delegate 要重新指回当前 coordinator
        if controller.delegate !== context.coordinator {
            controller.delegate = context.coordinator
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, EPUBNavigatorDelegate {

        /// 恢复位置期间收到的回调不是用户翻页（引擎先报「资源起点」再跳上次位置），
        /// 直接落库会把进度抹回开头。等第一次 `didJumpTo`（恢复本身就是一次 jump）
        /// 或超时后再开始记录。
        private var isRestoring = true
        private let onLocationChange: (EpubLocation, String?) -> Void
        private let onError: (String) -> Void
        private var restoreTimeout: Task<Void, Never>?

        init(
            onLocationChange: @escaping (EpubLocation, String?) -> Void,
            onError: @escaping (String) -> Void
        ) {
            self.onLocationChange = onLocationChange
            self.onError = onError
            super.init()
            // 有些流式排版首帧只发 locationDidChange、不发 didJumpTo，
            // 只靠 didJumpTo 结束抑制会变成「翻页却不记进度」
            restoreTimeout = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                self?.endRestoring()
            }
        }

        deinit {
            restoreTimeout?.cancel()
        }

        private func endRestoring() {
            isRestoring = false
            restoreTimeout?.cancel()
            restoreTimeout = nil
        }

        private func report(_ locator: Locator) {
            guard let location = EpubDocument.location(from: locator) else { return }
            onLocationChange(location, locator.title)
        }

        // MARK: EPUBNavigatorDelegate

        func navigator(_ navigator: Navigator, locationDidChange locator: Locator) {
            guard !isRestoring else { return }
            report(locator)
        }

        func navigator(_ navigator: Navigator, didJumpTo locator: Locator) {
            endRestoring()
            report(locator)
        }

        func navigator(_ navigator: Navigator, presentError error: NavigatorError) {
            switch error {
            case .copyForbidden:
                onError("这段内容受版权保护，不能复制。")
            }
        }
    }
}
