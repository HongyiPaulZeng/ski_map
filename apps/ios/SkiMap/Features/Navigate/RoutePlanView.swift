import SwiftUI
import SkiMapCore

/// 路线规划视图（详细设计 §4.13）：搜索目标 → 腿序列表
struct RoutePlanView: View {
    let pkg: ResortPackage
    let startPos: (Double, Double)?

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var result: Result<Router.RouteResult, Router.RouteError>?
    @State private var selectedName: String?

    /// 可选目标：雪道 + 缆车合并搜索
    private var matches: [(kind: String, id: String, name: String, sub: String)] {
        let p = pkg.pistes.filter { $0.name != nil }
            .map { (kind: "piste", id: $0.id, name: $0.name ?? "",
                    sub: "雪道 · \(km($0.lengthM))") }
        let l = pkg.lifts
            .map { (kind: "lift", id: $0.id, name: $0.name ?? $0.id,
                    sub: "缆车 · \($0.type)") }
        let all = p + l
        guard !query.isEmpty else { return Array(all.prefix(30)) }
        return all.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("搜索目标（雪道 / 缆车）") {
                    TextField("名称", text: $query)
                        .textFieldStyle(.plain)
                }
                Section("候选") {
                    ForEach(matches, id: \.id) { m in
                        Button {
                            run(kind: m.kind, id: m.id, name: m.name)
                        } label: {
                            HStack {
                                Image(systemName: m.kind == "lift"
                                      ? "cablecar" : "point.topleft.down.curvedto.point.bottomright.up")
                                    Text(m.name)
                                Spacer()
                                Text(m.sub)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tint(.primary)
                    }
                }
                if let result {
                    Section("路线") {
                        switch result {
                        case .success(let r):
                            Text(String(format: "总程 %.0f m · 约 %.0f 分钟",
                                        r.totalM, r.totalSec / 60))
                                .font(.headline)
                            ForEach(Array(r.legs.enumerated()), id: \.offset) { _, leg in
                                HStack {
                                    Image(systemName: leg.type == "lift"
                                          ? "cablecar.fill" : "arrow.down.right")
                                        .foregroundStyle(leg.type == "lift" ? .cyan : .green)
                                    Text(leg.name ?? (leg.type == "link" ? "连接段" : leg.refID))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(String(format: "%.1f km · %.0f 分钟",
                                                leg.lengthM / 1000, leg.sec / 60))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        case .failure(let e):
                            Label(errText(e), systemImage: "xmark.circle")
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .navigationTitle("路线规划")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func run(kind: String, id: String, name: String) {
        selectedName = name
        let r = Router(pkg: pkg)
        let start = startPos ?? (pkg.graph.nodes.first?.xy[0] ?? 0,
                                 pkg.graph.nodes.first?.xy[1] ?? 0)
        result = r.route(from: start, target: (kind, id))
    }

    private func errText(_ e: Router.RouteError) -> String {
        switch e {
        case .noPath: return "无法到达（图不连通）"
        case .targetOffGraph: return "目标不在路网上"
        case .alreadyThere: return "已在目标上"
        case .emptyGraph: return "空图"
        }
    }

    private func km(_ m: Double) -> String {
        m >= 1000 ? String(format: "%.1f km", m / 1000) : String(format: "%.0f m", m)
    }
}
