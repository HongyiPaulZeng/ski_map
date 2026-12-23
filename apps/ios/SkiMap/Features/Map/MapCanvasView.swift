import SwiftUI
import SkiMapCore

/// 雪道配色（难度）
enum DifficultyPalette {
    static func color(for d: String) -> Color {
        switch d {
        case "beginner": return .green
        case "intermediate": return .red
        case "advanced": return .black
        case "expert": return .orange
        case "freeride": return .brown
        default: return .gray
        }
    }

    static func label(for d: String) -> String {
        switch d {
        case "beginner": return "初级"
        case "intermediate": return "中级"
        case "advanced": return "高级"
        case "expert": return "黑钻"
        case "freeride": return "野雪"
        default: return "未知"
        }
    }
}

/// 地图状态：中心/缩放（局部米制），北向固定
@Observable
final class MapCamera {
    var centerX: Double = 0
    var centerY: Double = 0
    var scale: Double = 0.15   // 像素/米；0.15 ≈ 1:6600

    func pan(_ dxPixels: Double, _ dyPixels: Double) {
        centerX += dxPixels / scale
        centerY -= dyPixels / scale
    }

    func zoom(factor: Double) {
        scale = min(2.0, max(0.02, scale * factor))
    }

    /// 围绕屏幕锚点缩放（捏合中心不动）
    func zoom(factor: Double, anchorScreen: CGPoint, viewSize: CGSize) {
        let old = scale
        scale = min(2.0, max(0.02, scale * factor))
        let f = scale / old
        // 保持锚点地理坐标对应的屏幕位置不变
        let anchorMx = centerX + Double(anchorScreen.x - viewSize.width / 2) / old
        let anchorMy = centerY - Double(anchorScreen.y - viewSize.height / 2) / old
        centerX = anchorMx - Double(anchorScreen.x - viewSize.width / 2) / scale
        centerY = anchorMy + Double(anchorScreen.y - viewSize.height / 2) / scale
    }

    /// 途经点居中（用于路线总览）
    func focus(x: Double, y: Double) {
        centerX = x
        centerY = y
    }
}

/// 地图点选命中结果（卡片数据）
struct MapHit {
    let kind: String        // piste | lift
    let id: String
    let name: String
    let sub: String         // 难度&长度 / 类型
    let color: Color
    let xy: (Double, Double)
}

enum MapHitTester {
    /// 屏幕点 → 最近雪道/缆车（阈值内）
    static func hit(at screen: CGPoint, size: CGSize, camera: MapCamera,
                    pkg: ResortPackage) -> MapHit? {
        // 屏幕 → 局部米制
        let mx = camera.centerX + Double(screen.x - size.width / 2) / camera.scale
        let my = camera.centerY - Double(screen.y - size.height / 2) / camera.scale
        let thresholdM = 25.0 / camera.scale   // 25 像素命中容差

        var best: (d: Double, hit: MapHit)?
        for p in pkg.pistes {
            guard p.polyline.count >= 2 else { continue }
            for i in 0..<(p.polyline.count - 1) {
                let a = p.polyline[i], b = p.polyline[i + 1]
                let d = distPointToSeg(px: mx, py: my, ax: a[0], ay: a[1],
                                       bx: b[0], by: b[1])
                if d < thresholdM && (best == nil || d < best!.d) {
                    let sub = "\(DifficultyPalette.label(for: p.difficulty)) · " +
                              (p.name == nil ? "无名道" : km(p.lengthM))
                    best = (d, MapHit(kind: "piste", id: p.id,
                                      name: p.name ?? p.id,
                                      sub: sub,
                                      color: DifficultyPalette.color(for: p.difficulty),
                                      xy: nearestOnSeg(px: mx, py: my, ax: a[0], ay: a[1],
                                                       bx: b[0], by: b[1])))
                }
            }
        }
        for l in pkg.lifts {
            let d = distPointToSeg(px: mx, py: my, ax: l.from[0], ay: l.from[1],
                                   bx: l.to[0], by: l.to[1])
            if d < thresholdM && (best == nil || d < best!.d) {
                best = (d, MapHit(kind: "lift", id: l.id,
                                  name: l.name ?? l.id,
                                  sub: "缆车 · \(lkm(l.type))",
                                  color: .cyan,
                                  xy: nearestOnSeg(px: mx, py: my, ax: l.from[0], ay: l.from[1],
                                                   bx: l.to[0], by: l.to[1])))
            }
        }
        return best?.hit
    }

    private static func lkm(_ t: String) -> String {
        switch t {
        case "chairlift": return "吊椅"
        case "gondola": return "吊箱"
        case "t-bar": return "T型拖牵"
        case "j-bar": return "J型拖牵"
        case "rope_tow": return "魔毯/拖牵"
        case "platter": return "碟式拖牵"
        default: return t
        }
    }

    private static func km(_ m: Double) -> String {
        m >= 1000 ? String(format: "%.1f km", m / 1000)
                  : String(format: "%.0f m", m)
    }

    private static func distPointToSeg(px: Double, py: Double,
                                       ax: Double, ay: Double,
                                       bx: Double, by: Double) -> Double {
        let vx = bx - ax, vy = by - ay
        let wx = px - ax, wy = py - ay
        let c1 = vx * wx + vy * wy
        if c1 <= 0 { return hypot(px - ax, py - ay) }
        let c2 = vx * vx + vy * vy
        if c2 <= c1 { return hypot(px - bx, py - by) }
        let t = c1 / c2
        return hypot(px - (ax + t * vx), py - (ay + t * vy))
    }

    private static func nearestOnSeg(px: Double, py: Double,
                                     ax: Double, ay: Double,
                                     bx: Double, by: Double) -> (Double, Double) {
        let vx = bx - ax, vy = by - ay
        let wx = px - ax, wy = py - ay
        let c2 = vx * vx + vy * vy
        guard c2 > 0 else { return (ax, ay) }
        var t = (vx * wx + vy * wy) / c2
        t = min(1, max(0, t))
        return (ax + t * vx, ay + t * vy)
    }
}

/// 地图画布：底图 + 雪道 + 缆车 + 路线高亮（拖动/捏合/双击/点选）
struct MapCanvasView: View {
    let pkg: ResortPackage
    let geo: GeoJSON?
    let basemap: UIImage?
    var route: Router.RouteResult?      // 上图路线（nil = 规划态不渲染）
    var onHit: ((MapHit) -> Void)?      // 点选回调（nil = 不处理点选）

    @State private var camera = MapCamera()

    var body: some View {
        GeometryReader { gm in
            Canvas { ctx, size in
                drawBasemap(ctx: ctx, size: size)
                drawPistes(ctx: ctx, size: size)
                drawLifts(ctx: ctx, size: size)
                drawRoute(ctx: ctx, size: size)
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                if let onHit {
                    if let h = MapHitTester.hit(at: location, size: gm.size,
                                                camera: camera, pkg: pkg) {
                        onHit(h)
                    }
                }
            }
            .onTapGesture(count: 2) { location in
                camera.zoom(factor: 2, anchorScreen: location, viewSize: gm.size)
            }
            .gesture(drag.simultaneously(with: magnify(anchoredIn: gm)))
        }
    }

    // MARK: - 手势

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                camera.pan(Double(v.translation.width - lastDrag.width),
                           Double(v.translation.height - lastDrag.height))
                lastDrag = v.translation
            }
            .onEnded { _ in lastDrag = .zero }
    }
    @State private var lastDrag: CGSize = .zero

    private func magnify(anchoredIn gm: GeometryProxy) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                // 增量缩放：每次回调相对上次的比例
                if lastPinch != 0 {
                    camera.zoom(factor: v.magnification / lastPinch,
                                anchorScreen: CGPoint(x: gm.size.width / 2,
                                                      y: gm.size.height / 2),
                                viewSize: gm.size)
                }
                lastPinch = v.magnification
            }
            .onEnded { _ in lastPinch = 1 }
    }
    @State private var lastPinch: Double = 1

    // MARK: - 坐标转换（局部米制 → 屏幕）

    private func toScreen(_ xy: [Double], size: CGSize) -> CGPoint {
        let sx = size.width / 2 + (CGFloat(xy[0] - camera.centerX)) * camera.scale
        let sy = size.height / 2 - (CGFloat(xy[1] - camera.centerY)) * camera.scale
        return CGPoint(x: sx, y: sy)
    }

    private func toScreenXY(_ xy: (Double, Double), size: CGSize) -> CGPoint {
        let sx = size.width / 2 + (CGFloat(xy.0 - camera.centerX)) * camera.scale
        let sy = size.height / 2 - (CGFloat(xy.1 - camera.centerY)) * camera.scale
        return CGPoint(x: sx, y: sy)
    }

    private func drawBasemap(ctx: GraphicsContext, size: CGSize) {
        guard let basemap else {
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .color(Color(white: 0.07)))
            return
        }
        let rect = basemapRect(size: size)
        ctx.draw(Image(uiImage: basemap), in: rect)
    }

    /// 底图像素框覆盖的局部米制范围 → 屏幕
    private func basemapRect(size: CGSize) -> CGRect {
        guard let geo else { return .zero }
        let o = pkg.resort.origin
        let tl = GeoMath.llToXY(originLon: o[0], originLat: o[1],
                                lon: geo.topLeft[0], lat: geo.topLeft[1])
        let br = GeoMath.llToXY(originLon: o[0], originLat: o[1],
                                lon: geo.bottomRight[0], lat: geo.bottomRight[1])
        let p0 = toScreen([tl.0, tl.1], size: size)
        let p1 = toScreen([br.0, br.1], size: size)
        return CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
                      width: abs(p1.x - p0.x), height: abs(p1.y - p0.y))
    }

    private func drawPistes(ctx: GraphicsContext, size: CGSize) {
        for p in pkg.pistes {
            var path = Path()
            var first = true
            for c in p.polyline {
                let pt = toScreen(c, size: size)
                if first { path.move(to: pt); first = false }
                else { path.addLine(to: pt) }
            }
            let color = DifficultyPalette.color(for: p.difficulty)
            ctx.stroke(path, with: .color(color.opacity(0.9)),
                       style: StrokeStyle(lineWidth: p.name == nil ? 1.5 : 2.5,
                                          lineCap: .round, lineJoin: .round))
        }
    }

    private func drawLifts(ctx: GraphicsContext, size: CGSize) {
        for l in pkg.lifts {
            let a = toScreen(l.from, size: size)
            let b = toScreen(l.to, size: size)
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            ctx.stroke(path, with: .color(.gray.opacity(0.6)),
                       style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
        }
    }

    // MARK: - 路线高亮

    private func drawRoute(ctx: GraphicsContext, size: CGSize) {
        guard let route else { return }
        // 底衬粗线（白）
        var under = Path()
        var first = true
        var startPt: CGPoint?
        for (i, leg) in route.legs.enumerated() {
            for (j, xy) in leg.nodesXY.enumerated() {
                let pt = toScreenXY(xy, size: size)
                if i == 0 && j == 0 { startPt = pt }
                if first { under.move(to: pt); first = false }
                else { under.addLine(to: pt) }
            }
        }
        ctx.stroke(under, with: .color(.white.opacity(0.9)),
                   style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))

        // 各腿着色：piste=荧光绿 / lift=青 / link=黄
        for leg in route.legs {
            guard leg.nodesXY.count >= 2 else { continue }
            var path = Path()
            var f = true
            for xy in leg.nodesXY {
                let pt = toScreenXY(xy, size: size)
                if f { path.move(to: pt); f = false }
                else { path.addLine(to: pt) }
            }
            let color: Color = leg.type == "lift" ? .cyan
                : (leg.type == "link" ? .yellow : .green)
            ctx.stroke(path, with: .color(color.opacity(0.95)),
                       style: StrokeStyle(lineWidth: 4.5,
                                          lineCap: .round, lineJoin: .round))
        }

        // 起终点标记
        if let s = startPt { drawDot(ctx, at: s, color: .blue, label: "起") }
        if let lastLeg = route.legs.last, let e = lastLeg.nodesXY.last {
            drawDot(ctx, at: toScreenXY(e, size: size), color: .red, label: "终")
        }
    }

    private func drawDot(_ ctx: GraphicsContext, at p: CGPoint,
                         color: Color, label: String) {
        let r: CGFloat = 10
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                 with: .color(color))
        ctx.draw(Text(label).font(.caption2.bold()).foregroundColor(.white), at: p)
    }
}

/// 雪道列表（Sheet）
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
                                .fill(DifficultyPalette.color(for: p.difficulty))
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
                            Text(l.type).foregroundStyle(.secondary)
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
