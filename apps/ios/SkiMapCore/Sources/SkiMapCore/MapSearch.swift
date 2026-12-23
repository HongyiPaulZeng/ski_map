import Foundation

/// 搜索条目（雪道 / 缆车 / 地标统一结构）
public struct SearchEntry: Identifiable, Sendable, Equatable {
    public var id: String
    public var kind: String          // piste | lift | poi
    public var name: String
    public var subtitle: String
    public var difficulty: String?
    public var category: String?
    public var xy: CGPointDouble

    public init(id: String, kind: String, name: String, subtitle: String,
                difficulty: String? = nil, category: String? = nil,
                xy: CGPointDouble) {
        self.id = id
        self.kind = kind
        self.name = name
        self.subtitle = subtitle
        self.difficulty = difficulty
        self.category = category
        self.xy = xy
    }
}

/// 雪场包 → 搜索索引；支持按名称/编号模糊匹配（大小写不敏感）。
public enum MapSearch {

    public static func entries(pkg: ResortPackage) -> [SearchEntry] {
        var out: [SearchEntry] = []

        for p in pkg.pistes {
            let difficulty = PisteDifficulty.from(p.difficulty)
            let length = p.lengthM >= 1000
                ? String(format: "%.1f km", p.lengthM / 1000)
                : String(format: "%.0f m", p.lengthM)
            let mid = midpoint(p.polyline)
            out.append(SearchEntry(id: "piste:\(p.id)", kind: "piste",
                                   name: p.name ?? p.id,
                                   subtitle: "\(difficulty.title) · \(length)",
                                   difficulty: p.difficulty,
                                   xy: CGPointDouble(mid.x, mid.y)))
        }

        for l in pkg.lifts {
            let mid = ((l.from.count >= 2 ? l.from[0] : 0) + (l.to.count >= 2 ? l.to[0] : 0)) / 2
            let midY = ((l.from.count >= 2 ? l.from[1] : 0) + (l.to.count >= 2 ? l.to[1] : 0)) / 2
            out.append(SearchEntry(id: "lift:\(l.id)", kind: "lift",
                                   name: l.name ?? l.id,
                                   subtitle: "缆车 · \(MapHitTester.liftTypeName(l.type))",
                                   xy: CGPointDouble(mid, midY)))
        }

        for p in (pkg.pois ?? []) {
            let cat = PoiCategory.from(p.category)
            let elev = p.elevation.map { String(format: " · %.0f m", $0) } ?? ""
            out.append(SearchEntry(id: "poi:\(p.id)", kind: "poi",
                                   name: p.name,
                                   subtitle: "\(cat.title)\(elev)",
                                   category: p.category,
                                   xy: CGPointDouble(p.xy.count >= 2 ? p.xy[0] : 0,
                                                     p.xy.count >= 2 ? p.xy[1] : 0)))
        }

        return out.sorted { $0.name < $1.name }
    }

    /// 名称包含 + 前缀优先；空查询返回精选（雪道按长度？这里按名称序前 limit 条）
    public static func match(_ query: String, entries: [SearchEntry],
                             limit: Int = 30) -> [SearchEntry] {
        let q = normalized(query)
        guard !q.isEmpty else { return Array(entries.prefix(limit)) }

        var scored: [(score: Int, index: Int, entry: SearchEntry)] = []
        for (i, e) in entries.enumerated() {
            let name = normalized(e.name)
            let sub = normalized(e.subtitle)
            if name == q {
                scored.append((0, i, e))
            } else if name.hasPrefix(q) {
                scored.append((1, i, e))
            } else if name.contains(q) {
                scored.append((2, i, e))
            } else if sub.contains(q) {
                scored.append((3, i, e))
            }
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score < b.score }
            if a.entry.name.count != b.entry.name.count {
                return a.entry.name.count < b.entry.name.count
            }
            return a.index < b.index
        }
        return scored.prefix(limit).map(\.entry)
    }

    private static func normalized(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func midpoint(_ polyline: [[Double]]) -> (x: Double, y: Double) {
        let pts = polyline.filter { $0.count >= 2 }
        guard !pts.isEmpty else { return (0, 0) }
        let sumX = pts.reduce(0.0) { $0 + $1[0] }
        let sumY = pts.reduce(0.0) { $0 + $1[1] }
        return (sumX / Double(pts.count), sumY / Double(pts.count))
    }
}
