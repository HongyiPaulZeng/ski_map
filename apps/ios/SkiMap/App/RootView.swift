import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            MapHomeView()
                .tabItem { Label("地图", systemImage: "map") }
            VoiceView(group: nil)
                .tabItem { Label("对讲", systemImage: "waveform") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
    }
}

#Preview {
    RootView().preferredColorScheme(.dark)
}
