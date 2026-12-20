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
}

/// 地图画布：底图 + 雪道 + 缆车（Core Graphics 自绘，暂不做手势拖动—I1.5）
struct MapCanvasView: View {
    let pkg: ResortPackage
    let geo: GeoJSON?
    let basemap: UIImage?
    @State private var camera = MapCamera()

    var body: some View {
        GeometryReader { gm in
            Canvas { ctx, size in
                drawBasemap(ctx: ctx, size: size)
                drawPistes(ctx: ctx, size: size)
                drawLifts(ctx: ctx, size: size)
            }
        }
    }

    // MARK: 坐标转换（局部米制 → 屏幕）
    private func toScreen(_ xy: [Double], size: CGSize) -> CGPoint {
        // bbox 从 geo.json（Mercator 角点）转局部米制，让底图与矢量同坐标系
        let sx = size.width / 2 + (CGFloat(xy[0] - camera.centerX)) * camera.scale
        let sy = size.height / 2 - (CGFloat(xy[1] - camera.centerY)) * camera.scale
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
