import SwiftUI
import SkiMapCore

/// 地图定位/总览请求（带 token，避免重复触发）
struct MapFocusRequest: Equatable {
    var token: Int
    var x: Double
    var y: Double
    var scale: Double?
}

/// 地图画布：彩色地形底图 + 雪道 + 缆车 + 地标 + 路线高亮 + 标注
/// 手势：拖动 / 捏合（锚点不动）/ 双击放大 / 点选
struct MapCanvasView: View {
    let pkg: ResortPackage
    let geo: GeoJSON?
    let basemap: UIImage?
    var route: Router.RouteResult?
    var userXY: CGPointDouble?
    var focus: MapFocusRequest?
    var selectedID: String?
    var onHit: ((MapSelection) -> Void)?

    @Binding var camera: CameraState
    @State private var didFit = false
    @State private var lastDrag: CGSize = .zero
    @State private var lastMagnify: CGFloat = 1

    var body: some View {
        GeometryReader { gm in
            Canvas { ctx, size in
                ctx.clip(to: Path(CGRect(origin: .zero, size: size)))
                drawBasemap(&ctx, size: size)
                drawPistes(&ctx, size: size)
                drawLifts(&ctx, size: size)
                drawRoute(&ctx, size: size)
                drawPois(&ctx, size: size)
                drawLabels(&ctx, size: size)
                drawUser(&ctx, size: size)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(size: gm.size))
            .simultaneousGesture(magnifyGesture(size: gm.size))
            .gesture(doubleTap(size: gm.size)
                .exclusively(before: singleTap(size: gm.size)))
            .onAppear { fitIfNeeded(gm.size) }
            .onChange(of: focus) { _, new in
                guard let new else { return }
                camera.focus(x: new.x, y: new.y, scale: new.scale)
            }
            .onChange(of: gm.size) { _, s in fitIfNeeded(s) }
        }
    }

    // MARK: - 初始视野

    private func fitIfNeeded(_ size: CGSize) {
        guard !didFit, size.width > 10 else { return }
        var xs: [Double] = []
        var ys: [Double] = []
        for p in pkg.pistes {
            for c in p.polyline where c.count >= 2 {
                xs.append(c[0]); ys.append(c[1])
            }
        }
        for l in pkg.lifts {
            if l.from.count >= 2 { xs.append(l.from[0]); ys.append(l.from[1]) }
            if l.to.count >= 2 { xs.append(l.to[0]); ys.append(l.to[1]) }
        }
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else { return }
        camera.fit(minX: minX, maxX: maxX, minY: minY, maxY: maxY, size: size)
        didFit = true
    }

    // MARK: - 手势

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                camera.pan(dxPixels: Double(v.translation.width - lastDrag.width),
                           dyPixels: Double(v.translation.height - lastDrag.height))
                lastDrag = v.translation
            }
            .onEnded { _ in lastDrag = .zero }
    }

    private func magnifyGesture(size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let anchor = CGPoint(x: v.startAnchor.x * size.width,
                                     y: v.startAnchor.y * size.height)
                let m = CGFloat(v.magnification)
                if lastMagnify > 0, m > 0 {
                    camera.zoom(factor: Double(m / lastMagnify),
                                anchor: anchor, size: size)
                }
                lastMagnify = m
            }
            .onEnded { _ in lastMagnify = 1 }
    }

    private func singleTap(size: CGSize) -> some Gesture {
        SpatialTapGesture(count: 1)
            .onEnded { v in
                guard let onHit else { return }
                if let hit = MapHitTester.hit(at: v.location, size: size,
                                              camera: camera,
                                              pistes: pkg.pistes,
                                              lifts: pkg.lifts) {
                    onHit(hit)
                }
            }
    }

    private func doubleTap(size: CGSize) -> some Gesture {
        SpatialTapGesture(count: 2)
            .onEnded { v in
                camera.zoom(factor: 1.9, anchor: v.location, size: size)
            }
    }

    // MARK: - 底图

    private func drawBasemap(_ ctx: inout GraphicsContext, size: CGSize) {
        ctx.fill(Path(CGRect(origin: .zero, size: size)),
                 with: .color(Color(red: 0.93, green: 0.96, blue: 0.98)))
        guard let basemap, let geo,
              geo.topLeft.count == 2, geo.bottomRight.count == 2 else { return }
        let o = pkg.resort.origin
        let tl = GeoMath.llToXY(originLon: o[0], originLat: o[1],
                                lon: geo.topLeft[0], lat: geo.topLeft[1])
        let br = GeoMath.llToXY(originLon: o[0], originLat: o[1],
                                lon: geo.bottomRight[0], lat: geo.bottomRight[1])
        let p0 = camera.screenPoint(x: tl.0, y: tl.1, size: size)
        let p1 = camera.screenPoint(x: br.0, y: br.1, size: size)
        let rect = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
                          width: abs(p1.x - p0.x), height: abs(p1.y - p0.y))
        ctx.draw(Image(uiImage: basemap), in: rect)
    }

    // MARK: - 雪道

    private func drawPistes(_ ctx: inout GraphicsContext, size: CGSize) {
        for p in pkg.pistes where p.polyline.count >= 2 {
            let d = PisteDifficulty.from(p.difficulty)
            var path = Path()
            var first = true
            for c in p.polyline where c.count >= 2 {
                let pt = camera.screenPoint(x: c[0], y: c[1], size: size)
                if first { path.move(to: pt); first = false } else { path.addLine(to: pt) }
            }
            let selected = (selectedID == p.id)
            // 雪面白描边（保证任何底色上都清晰）
            ctx.stroke(path, with: .color(Color.white.opacity(0.92)),
                       style: StrokeStyle(lineWidth: d.lineWidth + 3.2,
                                          lineCap: .round, lineJoin: .round))
            if selected {
                ctx.stroke(path, with: .color(d.color.opacity(0.35)),
                           style: StrokeStyle(lineWidth: d.lineWidth + 10,
                                              lineCap: .round, lineJoin: .round))
            }
            if d == .freeride {
                ctx.stroke(path, with: .color(d.color.opacity(0.95)),
                           style: StrokeStyle(lineWidth: d.lineWidth,
                                              lineCap: .round, lineJoin: .round,
                                              dash: [7, 5]))
            } else {
                ctx.stroke(path, with: .color(d.color.opacity(0.97)),
                           style: StrokeStyle(lineWidth: d.lineWidth,
                                              lineCap: .round, lineJoin: .round))
            }
        }
    }

    // MARK: - 缆车

    private func drawLifts(_ ctx: inout GraphicsContext, size: CGSize) {
        let tint = Color(red: 0.90, green: 0.47, blue: 0.10)
        for l in pkg.lifts {
            guard l.from.count >= 2, l.to.count >= 2 else { continue }
            let a = camera.screenPoint(x: l.from[0], y: l.from[1], size: size)
            let b = camera.screenPoint(x: l.to[0], y: l.to[1], size: size)
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            ctx.stroke(path, with: .color(.white.opacity(0.9)),
                       style: StrokeStyle(lineWidth: 4.2, lineCap: .round))
            ctx.stroke(path, with: .color(tint.opacity(0.95)),
                       style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
            // 上下站标记
            for (pt, isTop) in [(a, false), (b, true)] {
                let r: CGFloat = isTop ? 5.0 : 4.2
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r,
                                                width: r * 2, height: r * 2)),
                         with: .color(.white))
                ctx.stroke(Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r,
                                                  width: r * 2, height: r * 2)),
                           with: .color(tint), style: StrokeStyle(lineWidth: 2))
            }
        }
    }

    // MARK: - 路线

    private func drawRoute(_ ctx: inout GraphicsContext, size: CGSize) {
        guard let route else { return }
        var under = Path()
        var first = true
        var startPt: CGPoint?
        for (i, leg) in route.legs.enumerated() {
            for (j, xy) in leg.nodesXY.enumerated() {
                let pt = camera.screenPoint(x: xy.0, y: xy.1, size: size)
                if i == 0 && j == 0 { startPt = pt }
                if first { under.move(to: pt); first = false } else { under.addLine(to: pt) }
            }
        }
        ctx.stroke(under, with: .color(.white.opacity(0.95)),
                   style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
        for leg in route.legs where leg.nodesXY.count >= 2 {
            var path = Path()
            var f = true
            for xy in leg.nodesXY {
                let pt = camera.screenPoint(x: xy.0, y: xy.1, size: size)
                if f { path.move(to: pt); f = false } else { path.addLine(to: pt) }
            }
            let color: Color = leg.type == "lift" ? .cyan
                : (leg.type == "link" ? Color(red: 0.98, green: 0.78, blue: 0.16) : .green)
            ctx.stroke(path, with: .color(color),
                       style: StrokeStyle(lineWidth: 5.2, lineCap: .round, lineJoin: .round))
        }
        if let s = startPt { drawDot(&ctx, at: s, color: Color(red: 0.10, green: 0.45, blue: 0.95), label: "起") }
        if let lastLeg = route.legs.last, let e = lastLeg.nodesXY.last {
            drawDot(&ctx, at: camera.screenPoint(x: e.0, y: e.1, size: size),
                    color: Color(red: 0.90, green: 0.22, blue: 0.22), label: "终")
        }
    }

    private func drawDot(_ ctx: inout GraphicsContext, at p: CGPoint,
                         color: Color, label: String) {
        let r: CGFloat = 11
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                 with: .color(.white))
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r + 2, y: p.y - r + 2,
                                        width: r * 2 - 4, height: r * 2 - 4)),
                 with: .color(color))
        ctx.draw(Text(label).font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white), at: p)
    }

    // MARK: - 地标

    private func drawPois(_ ctx: inout GraphicsContext, size: CGSize) {
        for poi in (pkg.pois ?? []) where poi.xy.count >= 2 {
            let cat = PoiCategory.from(poi.category)
            guard camera.scale >= cat.minScale else { continue }
            let p = camera.screenPoint(x: poi.xy[0], y: poi.xy[1], size: size)
            guard p.x > -40, p.x < size.width + 40,
                  p.y > -40, p.y < size.height + 40 else { continue }
            let r: CGFloat = 9
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r,
                                            width: r * 2, height: r * 2)),
                     with: .color(.white.opacity(0.95)))
            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r,
                                              width: r * 2, height: r * 2)),
                       with: .color(cat.tint), style: StrokeStyle(lineWidth: 1.6))
            ctx.draw(Text(cat.glyph).font(.system(size: 11)), at: p)
        }
    }

    // MARK: - 文字标注（贪心避让）

    private func drawLabels(_ ctx: inout GraphicsContext, size: CGSize) {
        let bounds = CGRect(x: 6, y: 6, width: size.width - 12, height: size.height - 12)
        var candidates: [LabelCandidate] = []

        // 雪道名：远看只标长道，近看全标
        for p in pkg.pistes {
            guard let name = p.name, !name.isEmpty, p.polyline.count >= 2 else { continue }
            let show = camera.scale >= 0.06 || p.lengthM >= 1200
            guard show else { continue }
            let anchor = polylineMidpoint(p.polyline)
            let pt = camera.screenPoint(x: anchor.x, y: anchor.y, size: size)
            let fontSize: CGFloat = camera.scale >= 0.30 ? 12 : 11
            candidates.append(LabelCandidate(
                text: name, point: pt,
                size: LabelLayout.estimateSize(text: name, fontSize: fontSize),
                priority: PisteDifficulty.from(p.difficulty).order * 100
                    + (p.lengthM >= 1200 ? 0 : 60)))
        }

        // 缆车名
        if camera.scale >= 0.05 {
            for l in pkg.lifts {
                guard let name = l.name, !name.isEmpty,
                      l.from.count >= 2, l.to.count >= 2 else { continue }
                let mid = CGPoint(x: (l.from[0] + l.to[0]) / 2,
                                  y: (l.from[1] + l.to[1]) / 2)
                let pt = camera.screenPoint(x: mid.x, y: mid.y, size: size)
                candidates.append(LabelCandidate(
                    text: name, point: pt,
                    size: LabelLayout.estimateSize(text: name, fontSize: 10.5),
                    priority: 260))
            }
        }

        // 地标名
        for poi in (pkg.pois ?? []) where poi.xy.count >= 2 {
            let cat = PoiCategory.from(poi.category)
            guard camera.scale >= cat.minScale else { continue }
            let pt = camera.screenPoint(x: poi.xy[0], y: poi.xy[1], size: size)
            candidates.append(LabelCandidate(
                text: poi.name, point: CGPoint(x: pt.x, y: pt.y - 16),
                size: LabelLayout.estimateSize(text: poi.name, fontSize: 10.5),
                priority: cat.labelPriority * 30 + 5))
        }

        for placed in LabelLayout.place(candidates, bounds: bounds, maxCount: 64) {
            drawBubble(&ctx, placed: placed)
        }
    }

    private func drawBubble(_ ctx: inout GraphicsContext, placed: PlacedLabel) {
        let rect = placed.rect
        let path = Path(roundedRect: rect, cornerRadius: rect.height / 2)
        ctx.fill(path, with: .color(.white.opacity(0.90)))
        ctx.stroke(path, with: .color(Color(white: 0.35, opacity: 0.28)),
                   style: StrokeStyle(lineWidth: 0.8))
        ctx.draw(Text(placed.text)
                    .font(.system(size: rect.height / 1.35, weight: .medium))
                    .foregroundStyle(Color(red: 0.13, green: 0.16, blue: 0.22)),
                 at: CGPoint(x: rect.midX, y: rect.midY))
    }

    private func polylineMidpoint(_ polyline: [[Double]]) -> (x: Double, y: Double) {
        var lengths: [Double] = []
        var total = 0.0
        for i in 0..<(polyline.count - 1) {
            let a = polyline[i], b = polyline[i + 1]
            guard a.count >= 2, b.count >= 2 else { continue }
            let l = hypot(b[0] - a[0], b[1] - a[1])
            lengths.append(l)
            total += l
        }
        guard total > 0 else {
            let pts = polyline.filter { $0.count >= 2 }
            guard let f = pts.first else { return (0, 0) }
            return (f[0], f[1])
        }
        var acc = 0.0
        for (i, l) in lengths.enumerated() {
            if acc + l >= total / 2 {
                let t = (total / 2 - acc) / max(l, 0.001)
                let a = polyline[i], b = polyline[i + 1]
                return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)
            }
            acc += l
        }
        let last = polyline[polyline.count - 1]
        return (last[0], last[1])
    }

    // MARK: - 当前位置

    private func drawUser(_ ctx: inout GraphicsContext, size: CGSize) {
        guard let userXY else { return }
        let p = camera.screenPoint(x: userXY.x, y: userXY.y, size: size)
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 12, y: p.y - 12, width: 24, height: 24)),
                 with: .color(Color(red: 0.10, green: 0.45, blue: 0.95).opacity(0.18)))
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)),
                 with: .color(.white))
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)),
                 with: .color(Color(red: 0.10, green: 0.45, blue: 0.95)))
    }
}

// MARK: - 图例 / 比例尺 / 定位按钮

struct MapLegendView: View {
    private let items = PisteDifficulty.allCases.filter { $0 != .unknown }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.rawValue) { d in
                HStack(spacing: 4) {
                    Circle().fill(d.color).frame(width: 7, height: 7)
                    Text(d.title).font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color(red: 0.16, green: 0.20, blue: 0.26))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(.white.opacity(0.88), in: Capsule())
            }
        }
    }
}

struct MapScaleBar: View {
    let metersPerPixel: Double

    private var barMeters: Int {
        let options = [50, 100, 200, 300, 500, 1000, 2000, 3000]
        let targetPixels = 80.0
        var best = options[0]
        var bestDiff = Double.greatestFiniteMagnitude
        for m in options {
            let px = Double(m) / max(metersPerPixel, 0.001)
            let diff = abs(px - targetPixels)
            if diff < bestDiff { bestDiff = diff; best = m }
        }
        return best
    }

    private var pixelWidth: CGFloat {
        CGFloat(Double(barMeters) / max(metersPerPixel, 0.001))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(barMeters >= 1000
                 ? String(format: "%.1f km", Double(barMeters) / 1000)
                 : "\(barMeters) m")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color(red: 0.22, green: 0.26, blue: 0.32))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.85))
                    .frame(width: pixelWidth, height: 4)
                Capsule().fill(Color(red: 0.22, green: 0.28, blue: 0.36))
                    .frame(width: pixelWidth, height: 2)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - 雪道列表（Sheet）

struct PisteListView: View {
    let pkg: ResortPackage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("雪道 \(pkg.pistes.count)") {
                    ForEach(pkg.pistes.filter { $0.name != nil }
                        .sorted { $0.lengthM > $1.lengthM }) { p in
                        HStack {
                            Circle()
                                .fill(PisteDifficulty.from(p.difficulty).color)
                                .frame(width: 10, height: 10)
                            Text(p.name ?? p.id)
                            Spacer()
                            Text(String(format: "%.1f km", p.lengthM / 1000))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Section("缆车 \(pkg.lifts.count)") {
                    ForEach(pkg.lifts) { l in
                        HStack {
                            Image(systemName: "cablecar")
                            Text(l.name ?? l.id)
                            Spacer()
                            Text(MapHitTester.liftTypeName(l.type))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let pois = pkg.pois, !pois.isEmpty {
                    Section("地标 \(pois.count)") {
                        ForEach(pois) { poi in
                            HStack {
                                Text(PoiCategory.from(poi.category).glyph)
                                Text(poi.name)
                                Spacer()
                                if let e = poi.elevation {
                                    Text(String(format: "%.0f m", e))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if let w = pkg.warnings, !w.isEmpty {
                    Section("数据警示 \(w.count)") {
                        ForEach(w, id: \.code) { item in
                            Label(item.code == "UNNAMED_PISTE"
                                  ? "\(item.count ?? 0) 条无名道（不播报）"
                                  : item.code,
                                  systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.yellow)
                        }
                    }
                }
            }
            .navigationTitle(pkg.resort.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
