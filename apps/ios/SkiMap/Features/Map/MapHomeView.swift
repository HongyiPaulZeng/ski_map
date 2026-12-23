import SwiftUI
import SkiMapCore

struct MapHomeView: View {
    @State private var store = PackageStore()
    @State private var loaded: PackageStore.LoadedPackage?
    @State private var loadError: String?
    @State private var showList = false
    @State private var showPlan = false
    @State private var navOn = false
    @State private var currentXY: CGPointDouble?
    private let location = LocationService()

    // 地图相机 + 视野请求（定位/总览）
    @State private var camera = CameraState()
    @State private var focusToken = 0
    @State private var focusRequest: MapFocusRequest?

    // 规划态（loaded 就绪后创建，不搞占位包）
    @State private var planner: RoutePlanner?
    @State private var selectedHit: MapSelection?

    private var selectedID: String? {
        guard let selectedHit, selectedHit.kind == "piste" else { return nil }
        return selectedHit.id
    }

    private var route: Router.RouteResult? {
        guard let result = planner?.result, case .success(let r) = result else { return nil }
        return r
    }

    var body: some View {
        NavigationStack {
            Group {
                if let loaded {
                    ZStack(alignment: .top) {
                        mapLayer(loaded)
                            .ignoresSafeArea(edges: .bottom)

                        // 地图浮层：图例 / 比例尺 / 定位
                        VStack(spacing: 0) {
                            if navOn {
                                NavBannerView(loaded: loaded, location: location)
                                    .padding(.horizontal)
                                    .padding(.top, 4)
                            }
                            MapLegendView()
                                .padding(.horizontal, 12)
                                .padding(.top, 6)
                            Spacer()
                        }
                        .allowsHitTesting(false)

                        VStack {
                            Spacer()
                            HStack(alignment: .bottom) {
                                MapScaleBar(metersPerPixel: camera.metersPerPixel)
                                Spacer()
                                Button {
                                    focusOnUser()
                                } label: {
                                    Image(systemName: "location.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(Color(red: 0.10, green: 0.45, blue: 0.95))
                                        .frame(width: 40, height: 40)
                                        .background(.white.opacity(0.92), in: Circle())
                                        .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.bottom, 18)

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
                                    .padding(.bottom, 6)
                            }

                            if let result = planner?.result {
                                if case .failure = result {
                                    if let fail = planner?.failText {
                                        Label(fail, systemImage: "xmark.circle")
                                            .font(.footnote)
                                            .foregroundStyle(.red)
                                            .padding(.horizontal)
                                            .padding(.bottom, 6)
                                    }
                                } else if let ok = route {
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
                                    .padding(.bottom, 18)
                                }
                            }
                        }
                    }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                showPlan = true
                            } label: {
                                Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                            }
                            .accessibilityLabel("规划路线")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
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
                            .accessibilityLabel(navOn ? "关闭播报" : "开启播报")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                showList = true
                            } label: {
                                Image(systemName: "list.bullet")
                            }
                            .accessibilityLabel("雪道列表")
                        }
                    }
                    .sheet(isPresented: $showList) {
                        PisteListView(pkg: loaded.package)
                    }
                    .sheet(isPresented: $showPlan) {
                        if let planner {
                            RoutePlanSheet(pkg: loaded.package,
                                           planner: planner,
                                           onNavigate: {
                                               navOn = true
                                               location.start()
                                               AudioSessionManager.shared.activateForNavigation()
                                           },
                                           onPickOnMap: {
                                               selectedHit = nil
                                           })
                            .presentationDetents([.medium, .large])
                            .presentationDragIndicator(.visible)
                        }
                    }
                    .task(id: navOn) {
                        guard navOn else { return }
                        for await f in location.stream {
                            let o = loaded.package.resort.origin
                            let xy = GeoMath.llToXY(originLon: o[0], originLat: o[1],
                                                    lon: f.lon, lat: f.lat)
                            currentXY = CGPointDouble(xy.0, xy.1)
                        }
                    }
                    .task(id: loaded.package.resort.id) {
                        if planner == nil {
                            planner = RoutePlanner(pkg: loaded.package)
                        }
                    }
                    .onChange(of: route?.legs.count) { _, _ in
                        focusOnRoute()
                    }
                } else if let loadError {
                    ContentUnavailableView("加载失败",
                                           systemImage: "exclamationmark.triangle",
                                           description: Text(loadError))
                } else {
                    ContentUnavailableView("没有内置雪场包",
                                           systemImage: "map",
                                           description: Text("等待 CI 打包雪场数据进 Bundle"))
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
                      route: route,
                      userXY: currentXY,
                      focus: focusRequest,
                      selectedID: selectedID,
                      onHit: { hit in
                          selectedHit = hit
                      },
                      camera: $camera)
    }

    // MARK: - 视野

    private func focusOnUser() {
        focusToken += 1
        if let user = currentXY {
            focusRequest = MapFocusRequest(token: focusToken, x: user.x, y: user.y,
                                           scale: max(camera.scale, 0.35))
        } else {
            focusRequest = MapFocusRequest(token: focusToken, x: 0, y: 0, scale: nil)
        }
    }

    private func focusOnRoute() {
        guard let route, !route.legs.isEmpty else { return }
        var xs: [Double] = []
        var ys: [Double] = []
        for leg in route.legs {
            for xy in leg.nodesXY {
                xs.append(xy.0)
                ys.append(xy.1)
            }
        }
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return }
        // 路线跨度较大时自动拉远，避免只看局部
        var fitted = camera
        fitted.fit(minX: minX, maxX: maxX, minY: minY, maxY: maxY,
                   size: CGSize(width: 360, height: 520))
        focusToken += 1
        focusRequest = MapFocusRequest(token: focusToken,
                                       x: fitted.centerX, y: fitted.centerY,
                                       scale: fitted.scale)
    }

    private func loadFirst() {
        guard loaded == nil, loadError == nil else { return }
        do {
            let ids = try store.available()
            guard let first = ids.first else { return }
            let full = try store.loadFull(resortID: first)
            loaded = full
            if planner == nil { planner = RoutePlanner(pkg: full.package) }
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
    MapHomeView()
}
