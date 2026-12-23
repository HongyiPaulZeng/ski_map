import SwiftUI
import SkiMapCore

/// 规划状态机：从地图点选/搜索收集起终点 → Router → 展示 + 开始导航
@Observable
final class RoutePlanner {
    private let pkg: ResortPackage
    var startHit: MapSelection?
    var endHit: MapSelection?
    var result: Result<Router.RouteResult, Router.RouteError>?

    init(pkg: ResortPackage) {
        self.pkg = pkg
    }

    var hasStart: Bool { startHit != nil }
    var hasEnd: Bool { endHit != nil }

    var failText: String? {
        guard case .failure(let e) = result else { return nil }
        switch e {
        case .noPath: return "无法到达（图不连通）"
        case .targetOffGraph: return "目标不在路网上"
        case .alreadyThere: return "已在目标上"
        case .emptyGraph: return "空图"
        }
    }

    /// 起点 xy（规划用）；起点不存在时返回 nil，调用方不得静默回退
    var startXY: (Double, Double)? {
        guard let xy = startHit?.xy else { return nil }
        return (xy.x, xy.y)
    }

    func setPoint(_ hit: MapSelection, asStart: Bool) {
        if asStart { startHit = hit } else { endHit = hit }
        recompute()
    }

    func setPoint(_ entry: SearchEntry, asStart: Bool) {
        setPoint(MapSelection(kind: entry.kind, id: entry.id,
                              name: entry.name, subtitle: entry.subtitle,
                              difficulty: entry.difficulty,
                              xy: entry.xy), asStart: asStart)
    }

    func recompute() {
        guard let start = startHit, let end = endHit, let sxy = start.xy else { return }
        let router = Router(pkg: pkg)
        result = router.route(from: (sxy.x, sxy.y),
                              target: (kind: end.kind, id: end.id))
    }

    func clear() {
        startHit = nil; endHit = nil; result = nil
    }
}

/// 地图点选卡片：设起点/终点/关闭
struct MapHitCard: View {
    let hit: MapSelection
    let isStart: Bool
    let isEnd: Bool
    let onSetStart: () -> Void
    let onSetEnd: () -> Void
    let onDismiss: () -> Void

    private var color: Color {
        if hit.kind == "lift" { return Color(red: 0.90, green: 0.47, blue: 0.10) }
        return PisteDifficulty.from(hit.difficulty).color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(color)
                    .frame(width: 5, height: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.name).font(.headline)
                    Text(hit.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                Button {
                    onSetStart()
                } label: {
                    Label(isStart ? "起点 ✓" : "设为起点",
                          systemImage: "smallcircle.filled.circle")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(isStart ? .green : .blue)

                Button {
                    onSetEnd()
                } label: {
                    Label(isEnd ? "终点 ✓" : "设为终点",
                          systemImage: "mappin.and.ellipse")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(isEnd ? .green : .orange)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
    }
}

/// 路线结果底部卡片：总览 + 腿列表 + 开始导航
struct RouteResultCard: View {
    let result: Router.RouteResult
    let onNavigate: () -> Void
    let onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("路线已规划").font(.headline)
                    if let s = summaryText {
                        Text(s).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("清除", role: .destructive) { onClear() }
                    .font(.subheadline)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let total = result.legs.count
                    ForEach(Array(result.legs.enumerated()), id: \.offset) { i, leg in
                        legChip(leg, index: i, total: total)
                    }
                }
            }
            Button {
                onNavigate()
            } label: {
                Label("开始导航", systemImage: "location.north.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
    }

    private var summaryText: String? {
        String(format: "%.1f km · 约 %.0f 分钟",
               result.totalM / 1000, result.totalSec / 60)
    }

    private func legChip(_ leg: Router.Leg, index: Int, total: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: leg.type == "lift" ? "cablecar.fill" : "arrow.down.right")
                .foregroundStyle(leg.type == "lift" ? .orange
                                 : (leg.type == "link" ? .yellow : .green))
                .font(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Text(leg.name ?? (leg.type == "link" ? "连接段" : "雪道"))
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Text(String(format: "%.1fkm·%.0f分", leg.lengthM / 1000, leg.sec / 60))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(white: 0.15, opacity: 0.35),
                    in: RoundedRectangle(cornerRadius: 10))
    }
}
