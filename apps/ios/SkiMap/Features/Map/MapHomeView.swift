import SwiftUI
import SkiMapCore

struct MapHomeView: View {
    @State private var store = PackageStore()
    @State private var loaded: PackageStore.LoadedPackage?
    @State private var loadError: String?
    @State private var showList = false
    @State private var navOn = false
    private let location = LocationService()

    var body: some View {
        NavigationStack {
            Group {
                if let loaded {
                    ZStack(alignment: .top) {
                        MapCanvasView(pkg: loaded.package,
                                      geo: loaded.geo,
                                      basemap: loadImage(loaded.basemapURL))
                            .ignoresSafeArea(edges: .bottom)
                        VStack {
                            if navOn {
                                NavBannerView(loaded: loaded, location: location)
                                    .padding(.horizontal)
                            }
                            Spacer()
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                showList = true
                            } label: {
                                Image(systemName: "list.bullet")
                            }
                        }
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                navOn.toggle()
                                if navOn {
                                    location.start()
                                    AudioSessionManager.shared.activateForNavigation()
                                } else {
                                    location.stop()
                                    AudioSessionManager.shared.deactivate()
                                }
                            } label: {
                                Image(systemName: navOn
                                      ? "speaker.wave.3.fill"
                                      : "speaker.slash")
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
