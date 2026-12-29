import Foundation
import Combine
import AVFoundation
import MediaPlayer
import FileReaderPure

/// 朗读控制器（T8）。
///
/// 只做三件事：把 `SpeechPlan` 切出的句子一句句送进 `AVSpeechSynthesizer`、
/// 把「正在读哪一句」以 `@Published` 抛给视图高亮、处理中断（来电 / 拔耳机 / 其他 App 抢音频）。
///
/// 不碰 UI，不放 SwiftUI —— Core 层只认 Foundation / AVFoundation，
/// 视图订阅 `currentChunkRange` 自己画高亮。
@MainActor
public final class SpeechController: NSObject, ObservableObject {

    /// 正在读的这一句（整篇文本的 UTF-16 范围）；停止后置 nil，高亮随之消失。
    @Published public private(set) var currentChunkRange: NSRange?
    /// 是否在播（暂停不算停：恢复后继续当前句）。
    @Published public private(set) var isSpeaking = false

    /// 全部读完时回调（视图据此翻到下一页接着读）。
    public var onFinishAll: (() -> Void)?

    private let synthesizer = AVSpeechSynthesizer()
    private var queue: [SpeechChunk] = []
    private var didConfigureSession = false

    /// `nonisolated init` 的原因与 `BrightnessController` 同一坑：
    /// `@State private var speech = SpeechController()` 的属性初始化可能落在非隔离上下文，
    /// 类型级 `@MainActor` 会把 `init` 一起隔离掉、编译不过。
    /// delegate 也不在这里挂——挂 delegate 等于把 self 交给另一个对象，放到首次用到时（主线程）再挂。
    public nonisolated override init() {
        super.init()
    }

    // MARK: - 控制

    /// 从 `location` 起读。`text` 是整篇原文（切句要用全文坐标，高亮才对得上页范围）。
    ///
    /// 起播前先暂停已在播的内容：同一份文件里连点两下不该叠两条语音队列。
    public func start(text: String, from location: Int, maxLength: Int = SpeechPlan.defaultMaxLength) {
        stop()
        configureSessionIfNeeded()

        let chunks = SpeechPlan.chunks(in: text, from: location, maxLength: maxLength)
        guard chunks.isEmpty == false else { return }

        queue = chunks
        isSpeaking = true
        speakNext()
    }

    public func stop() {
        queue = []
        currentChunkRange = nil
        isSpeaking = false
        synthesizer.stopSpeaking(at: .immediate)
        deactivateSession()
    }

    /// 暂停不是停止：保留队列与当前句，恢复后从当前句继续。
    public func pause() {
        guard isSpeaking else { return }
        synthesizer.pauseSpeaking(at: .immediate)
        isSpeaking = false
    }

    public func resume() {
        guard queue.isEmpty == false || synthesizer.isPaused else { return }
        configureSessionIfNeeded()
        if synthesizer.isPaused {
            synthesizer.continueSpeaking()
            isSpeaking = true
        } else {
            speakNext()
        }
    }

    // MARK: - 内部

    private func speakNext() {
        guard let chunk = queue.first else {
            currentChunkRange = nil
            isSpeaking = false
            deactivateSession()
            onFinishAll?()
            return
        }
        queue.removeFirst()

        currentChunkRange = chunk.range
        let utterance = AVSpeechUtterance(string: chunk.text)
        // 中文按内容语言挑音色：系统没有 zh-CN 音色时退回默认，宁可音色一般也别不出声
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        utterance.postUtteranceDelay = 0.05
        synthesizer.speak(utterance)
    }

    private func configureSessionIfNeeded() {
        // 首次真正要播时才把 delegate 挂上：`init` 留在 nonisolated 上下文里
        if synthesizer.delegate !== self {
            synthesizer.delegate = self
        }
        // `AVAudioSession` 只有 iOS 有；Core 也会在 macOS 上编（tests 的 full job），
        // 所以音频会话这一段必须按平台隔开，否则 macOS 编译门直接红。
        #if os(iOS)
        guard didConfigureSession == false else {
            try? AVAudioSession.sharedInstance().setActive(true)
            return
        }
        didConfigureSession = true
        let session = AVAudioSession.sharedInstance()
        // 与后台播放配合：`.spokenAudio` 让系统按「有声内容」处理（锁屏显示书名/进度）
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
        #endif
    }

    private func deactivateSession() {
        #if os(iOS)
        guard didConfigureSession else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }

    /// 锁屏 / 控制中心显示「书名 + 读到哪一页」，与微信读书的听书信息一致。
    public func updateNowPlaying(title: String, detail: String) {
        #if os(iOS)
        let info: [String: Any] = [
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: detail
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #endif
    }
}

extension SpeechController: AVSpeechSynthesizerDelegate {

    nonisolated public func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            // 停止时队列已清空，这里再取一次就是「读完一句、下一句」
            self.speakNext()
        }
    }
}
