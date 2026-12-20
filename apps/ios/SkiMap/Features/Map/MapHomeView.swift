import SwiftUI
import SkiMapCore

struct MapHomeView: View {
    @State private var store = PackageStore()
    @State private var loaded: PackageStore.LoadedPackage?
    @State private var loadError: String?
    @State private var showList = false

    var body: some View {
        NavigationStack {
            Group {
                if let loaded {
                    MapCanvasView(pkg: loaded.package,
                                  geo: loaded.geo,
                                  basemap: loadImage(loaded.basemapURL))
                        .ignoresSafeArea(edges: .bottom)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button {
                                    showList = true
                                } label: {
                                    Image(systemName: "list.bullet")
                                }
                            }
                        }
                        .sheet(isPresented: $showList) {
                            PisteListView(pkg: loaded.package)
                        }
                } else if let loadError {
                    ContentUnavailableView("加载失败",
                                           systemImage: "exclamationmark.triangle",
                                           description: Text(loadError))
                } else {
                    ContentUnavailableView("没有内置雪场包",
                                           systemImage: "map",
                                           description: Text("I1 状态：等待 CI 打包雪场数据进 Bundle"))
                }
            }
            .navigationTitle(loaded?.package.resort.name ?? "地图")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: loadFirst)
        }
    }

    private func loadFirst() {
        guard loaded == nil, loadError == nil else { return }
        do {
            let ids = try store.available()
            guard let first = ids.first else { return }
            loaded = try store.loadFull(resortID: first)
        } catch {
            loadError = "\(error.localizedDescription)"
        }
    }

    private func loadImage(_ url: URL?) -> UIImage? {
        guard let url else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
}

#Preview {
    MapHomeView().preferredColorScheme(.dark)
}
