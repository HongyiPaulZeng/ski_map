import SwiftUI

struct SettingsView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("雪场包") {
                    LabeledContent("已内置", value: "0 个")
                }
                Section("Passport") {
                    LabeledContent("状态", value: "二期设备")
                }
                Section("关于") {
                    LabeledContent("版本", value: "0.1.0")
                    Text("地图数据 © OpenStreetMap contributors (ODbL)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
        }
    }
}

#Preview {
    SettingsView().preferredColorScheme(.dark)
}
