import SwiftUI

/// 地图主页（I1 起接入雪场包渲染；I0 为骨架占位）
struct MapHomeView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Image(systemName: "mountain.2.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.cyan)
                Text("雪图")
                    .font(.title2.bold())
                Text("I0 骨架就绪 · 等待雪场包接入")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.08))
            .navigationTitle("地图")
        }
    }
}

#Preview {
    MapHomeView().preferredColorScheme(.dark)
}
