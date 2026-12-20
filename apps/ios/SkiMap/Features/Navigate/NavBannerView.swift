import SwiftUI
import SkiMapCore

/// 导航横幅（详细设计 §4.13 导航横幅页）
struct NavBannerView: View {
    @State private var controller: LocateController?
    private let announce = AnnounceService()

    let loaded: PackageStore.LoadedPackage
    let location: LocationStreaming

    var body: some View {
        VStack(spacing: 8) {
            if let c = controller, c.isRunning {
                HStack {
                    Circle()
                        .fill(c.currentPisteColor.c)
                        .frame(width: 12, height: 12)
                    Text(c.currentPisteName ?? "雪道外")
                        .font(.headline)
                        .contentTransition(.numericText())
                    Spacer()
                    Text(String(format: "%.0f km/h", c.speed * 3.6))
                        .font(.title3.monospacedDigit())
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(alignment: .bottomTrailing) {
                    if let last = c.lastAnnounced {
                        Text(last)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(4)
                            .lineLimit(1)
                    }
                }
            } else {
                Label("导航未启动", systemImage: "Location.slash")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .task { startIfNeeded() }
        .onDisappear {
            controller = nil
            AudioSessionManager.shared.deactivate()
        }
    }

    private func startIfNeeded() {
        guard controller == nil else { return }
        let c = LocateController(loaded: loaded)
        controller = c
        AudioSessionManager.shared.activateForNavigation()
        Task {
            await c.run(stream: location.stream) { [announce] piste, _ in
                _ = announce
                let a = AnnounceService()
                a.announce(enter: piste)
            }
        }
    }
}
