import Foundation
import AVFoundation

/// A 级对讲：语音留言（详细设计 §4.11 A 级；≤60s，AAC 16kbps 单声道）
@Observable
final class VoiceMessageService {

    struct Message: Identifiable, Equatable {
        let id = UUID()
        let mem: String
        let t: Date
        let durMs: Int
        var url: URL?
        var isMine: Bool { mem == "-" }
    }

    // MARK: 状态
    private(set) var recording = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var messages: [Message] = []

    func appendLocalMessage(url: URL, ms: Int) {
        messages.append(Message(mem: "-", t: Date(), durMs: ms, url: url))
    }

    private var engine: AVAudioEngine?
    private var fileURL: URL?
    private var recorder: AVAudioFile?
    private var timer: Timer?
    private let maxSec: TimeInterval = 60

    static func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("ptt-\(UUID().uuidString).m4a")
    }

    // MARK: - 录音（PAVAudioEngine → AAC 文件）

    func startRecording() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default,
                                options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try session.setActive(true)

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                   sampleRate: 16_000, channels: 1,
                                   interleaved: false)!

        let url = Self.tempFile()
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 16_000,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        recorder = file
        fileURL = url

        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buf, _ in
            try? file.write(from: buf)
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        recording = true
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) {
            [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.elapsed += 0.5
                if self.elapsed >= self.maxSec {
                    self.stopRecording()
                }
            }
        }
    }

    /// 结束录音：返回 (url, 毫秒)；时长太短（<0.5s）返回 nil
    func stopRecording() -> (url: URL, ms: Int)? {
        timer?.invalidate()
        timer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        recording = false
        recorder = nil
        let lastURL = fileURL
        defer { fileURL = nil }
        guard let url = lastURL, elapsed >= 0.5 else {
            if let u = lastURL {
                try? FileManager.default.removeItem(at: u)
            }
            return nil
        }
        return (url, Int(elapsed * 1000))
    }

    // MARK: - 播放

    private var player: AVAudioPlayer?

    func play(_ m: Message) {
        guard let url = m.url else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }
}
