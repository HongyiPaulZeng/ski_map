import SwiftUI
import SkiMapCore

struct MapHomeView: View {
    @State private var store = PackageStore()
    @State private var loaded: PackageStore.LoadedPackage?
    @State private var loadError: String?
    @State private var showList = false
    @State private var navOn = false
    @State private var currentXY: (Double, Double)?
    private let location = LocationService()

    // 规划态（loaded 就绪后创建，不搞占位包）
    @State private var planner: RoutePlanner?
    @State private var selectedHit: MapHit?

    var body: some View {
        NavigationStack {
            Group {
                if let loaded {
                    ZStack(alignment: .top) {
                        mapLayer(loaded)
                            .ignoresSafeArea(edges: .bottom)
                        VStack {
                            if navOn {
                                NavBannerView(loaded: loaded, location: location)
                                    .padding(.horizontal)
                            }
                            Spacer()
                            if let hit = selectedHit, let planner {
                                MapHitCard(
                                    hit: hit,
                                    isStart: planner.startHit?.id == hit.id,
                                    isEnd: planner.endHit?.id == hit.id,
                                    onSetStart: {
                                        planner.setPoint(hit, asStart: true)
                                        selectedHit = nil
                                    },
                                    onSetEnd: {
                                        planner.setPoint(hit, asStart: false)
                                        selectedHit = nil
                                    },
                                    onDismiss: { selectedHit = nil })
                            }
                            if let result = planner?.result {
                                if case .failure = result {
                                    if let fail = planner?.failText {
                                        Label(fail, systemImage: "xmark.circle")
                                            .font(.footnote)
                                            .foregroundStyle(.red)
                                            .padding(.horizontal)
                                    }
                                } else if let ok = routeResult(result) {
                    RouteResultCard(
                        result: ok,
                        onNavigate: {
                                            selectedHit = nil
                                            navOn = true
                                            location.start()
                                            AudioSessionManager.shared.activateForNavigation()
                                        },
                                        onClear: {
                                            planner?.clear()
                                            selectedHit = nil
                                        })
                                    .padding(.bottom, 90)
                                }
                            }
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
                                    planner?.clear()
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
                    .task(id: navOn) {
                        guard navOn else { return }
                        // 记录最近位置供路线规划起点
                        for await f in location.stream {
                            let o = loaded.package.resort.origin
                            let xy = GeoMath.llToXY(originLon: o[0], originLat: o[1],
                                                    lon: f.lon, lat: f.lat)
                            currentXY = xy
                        }
                    }
                    .task(id: loaded.package.resort.id) {
                        if planner == nil {
                            planner = RoutePlanner(pkg: loaded.package)
                        }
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

    private func mapLayer(_ loaded: PackageStore.LoadedPackage) -> some View {
        MapCanvasView(pkg: loaded.package,
                      geo: loaded.geo,
                      basemap: loadImage(loaded.basemapURL),
                      route: planner?.result.flatMap {
                          if case .success(let r) = $0 { return r } else { return nil }
                      },
                      onHit: { hit in
                          selectedHit = hit
                      })
    }

    private func routeResult(_ r: Result<Router.RouteResult, Router.RouteError>)
        -> Router.RouteResult? {
        if case .success(let v) = r { return v }
        return nil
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
