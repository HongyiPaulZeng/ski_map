import SwiftUI
import SkiMapCore

/// 对讲页：PTT 大按钮 + 消息列表（I5 A 级）
struct VoiceView: View {
    let group: GroupService?
    @State private var voice = VoiceMessageService()
    @State private var recordError: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    if voice.messages.isEmpty {
                        ContentUnavailableView("暂无语音消息",
                                               systemImage: "waveform")
                    }
                    ForEach(voice.messages) { m in
                        Button {
                            voice.play(m)
                        } label: {
                            HStack {
                                Image(systemName: "play.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(m.isMine ? .blue : .orange)
                                Text(m.mem)
                                Spacer()
                                Text(String(format: "%.0f″", Double(m.durMs) / 1000))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(.primary)
                    }
                }
                if let recordError {
                    Text(recordError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.vertical, 4)
                }
                // PTT 大按钮（按住说话）
                PTTButton { press in
                    if press {
                        do {
                            try voice.startRecording()
                        } catch {
                            recordError = "录音启动失败：\((error as NSError).domain)"
                        }
                    } else {
                        if let done = voice.stopRecording() {
                            let msg = VoiceMessageService.Message(
                                mem: "-", t: Date(), durMs: done.ms)
                            voice.messages.append(msg)
                            // 网络：group 正式接入时改经 MQTT 发送信封（I5 真机联调项）
                        }
                    }
                }
                .padding()
                .background(.ultraThinMaterial)
            }
            .navigationTitle("对讲")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// 按住说话按钮（长按手势模拟 PTT）
struct PTTButton: View {
    let action: (_ pressed: Bool) -> Void

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(.red.gradient)
                    .frame(width: 88, height: 88)
                    .shadow(radius: 6, y: 3)
                Image(systemName: "mic.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.white)
            }
            .onLongPressGesture(minimumDuration: .infinity,
                                pressing: { pressing in
                action(pressing)
            }, perform: {})
            Text("按住说话")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
