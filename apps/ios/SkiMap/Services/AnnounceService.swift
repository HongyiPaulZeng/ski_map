import Foundation
import AVFoundation
import SkiMapCore

/// 导航生命周期常驻音频会话（详细设计 §4.7/§17.1）
/// - 训导标准四步：双后台模式 + 常驻激活 + 打断重激活
final class AudioSessionManager {

    static let shared = AudioSessionManager()
    private var started = false

    /// 导航开始时调用（幂等）
    func activateForNavigation() {
        guard !started else { return }
        started = true
        configure()
        beginObservingInterruptions()
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// 导航结束调用
    func deactivate() {
        guard started else { return }
        started = false
        NotificationCenter.default.removeObserver(self)
        try? AVAudioSession.sharedInstance().setActive(false,
                                                        options: .notifyOthersOnDeactivation)
    }

    var isActive: Bool { started }

    private func configure() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .spokenAudio,
                           options: [.duckOthers, .allowBluetoothA2DP])
    }

    private func beginObservingInterruptions() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance())
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            break // 系统挂起会话（来电/Siri）
        case .ended:
            // 关键：来电/Siri 结束后必须重激活，否则此后静默（已修复的历史大坑）
            configure()
            try? AVAudioSession.sharedInstance().setActive(true)
        @unknown default:
            break
        }
    }
}

/// TTS 播报：新事件覆盖旧的；无名道跳过（§4.7 D1 文案）
final class AnnounceService {

    private let synthesizer = AVSpeechSynthesizer()

    /// 返回实际播报文案（nil=不播，无名道）
    @discardableResult
    func announce(enter piste: ResortPackage.Piste) -> String? {
        guard let text = AnnounceText.enter(piste: piste) else { return nil }
        // 覆盖未播完的旧事件：保留最新
        synthesizer.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        u.rate = 0.5
        synthesizer.speak(u)
        return text
    }
}
