import Foundation

/// Swift version of engine/route.py (same input, same output; golden from Python)
public struct Router {

    public struct Leg: Equatable, Sendable {
        public var type: String          // piste | lift | link
        public var name: String?
        public var refID: String
        public var lengthM: Double
        public var sec: Double
        public var turn: String
        /// 腿几何（节点链，局部米制）：供地图高亮渲染；合并段累积拼接
        public var nodesXY: [(Double, Double)] = []

        public init(type: String, name: String?, refID: String,
                    lengthM: Double, sec: Double, turn: String = "continue",
                    nodesXY: [(Double, Double)] = []) {
            self.type = type; self.name = name; self.refID = refID
            self.lengthM = lengthM; self.sec = sec; self.turn = turn
            self.nodesXY = nodesXY
        }

        /// Equatable：nodesXY 是元组数组，手写比较
        public static func == (l: Leg, r: Leg) -> Bool {
            l.type == r.type && l.name == r.name && l.refID == r.refID
                && l.lengthM == r.lengthM && l.sec == r.sec && l.turn == r.turn
                && l.nodesXY.count == r.nodesXY.count
                && zip(l.nodesXY, r.nodesXY).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        }
    }

    public enum RouteError: Error, Equatable, Sendable {
        case noPath, targetOffGraph, alreadyThere, emptyGraph
    }

    public struct RouteResult: Equatable, Sendable {
        public var totalSec: Double
        public var totalM: Double
        public var legs: [Leg]
    }

    // 速度模型（与 Python 一致）
    static let speedByDiff: [String: Double] = [
        "beginner": 5.0, "intermediate": 7.0, "advanced": 9.0,
        "expert": 11.0, "freeride": 8.0, "unknown": 5.0,
    ]
    static let liftSpeed = 2.5
    static let liftBoardingSec = 60.0
    static let maxSpeed = 11.0

    private let pkg: ResortPackage
    private let nodes: [String: (Double, Double)]
    private let pistesByID: [String: ResortPackage.Piste]
    private let liftsByWay: [Int: ResortPackage.Lift]
    private let liftsByID: [String: ResortPackage.Lift]
    private var adj: [String: [(String, ResortPackage.GraphJSON.Edge, Double)]] = [:]

    public init(pkg: ResortPackage) {
        self.pkg = pkg
        self.nodes = Dictionary(uniqueKeysWithValues:
            pkg.graph.nodes.map { ($0.id, ($0.xy[0], $0.xy[1])) })
        self.pistesByID = Dictionary(uniqueKeysWithValues:
            pkg.pistes.map { ($0.id, $0) })
        self.liftsByID = Dictionary(uniqueKeysWithValues:
            pkg.lifts.map { ($0.id, $0) })
        self.liftsByWay = Dictionary(
            pkg.lifts.compactMap { l in
                guard let way = l.sourceWayID else { return nil }
                return (way, l)
            }, uniquingKeysWith: { a, _ in a })
        for n in pkg.graph.nodes { adj[n.id] = [] }
        for e in pkg.graph.edges {
            let w = Router.edgeSeconds(e, pistes: pistesByID, liftsByWay: liftsByWay)
            adj[e.u]?.append((e.v, e, w))
            adj[e.v]?.append((e.u, e, w))
        }
    }

    static func edgeSeconds(_ e: ResortPackage.GraphJSON.Edge,
                            pistes: [String: ResortPackage.Piste],
                            liftsByWay: [Int: ResortPackage.Lift]) -> Double {
        switch e.type {
        case "lift":
            if let way = e.wayId, let l = liftsByWay[way], let est = l.estSec {
                return est
            }
            return (e.lengthM ?? 0) / liftSpeed + liftBoardingSec
        case "link":
            return (e.lengthM ?? 0) / 3.0
        default:
            let p = e.pisteId.flatMap { pistes[$0] }
            let diff = p?.difficulty ?? "unknown"
            return (e.lengthM ?? 0) / (speedByDiff[diff] ?? 5.0)
        }
    }

    /// Target: kind piste|lift, id
    public func route(from startXY: (Double, Double),
                      target: (kind: String, id: String)) -> Result<RouteResult, RouteError> {
        guard !nodes.isEmpty else { return .failure(.emptyGraph) }
        let goals = targetNodes(kind: target.0, id: target.1)
        guard !goals.isEmpty else { return .failure(.targetOffGraph) }
        guard let start = nearestNode(to: startXY) else { return .failure(.emptyGraph) }

        func h(_ n: String) -> Double {
            var best = Double.infinity
            let p = nodes[n]!
            for g in goals {
                let q = nodes[g]!
                let d = hypot(p.0 - q.0, p.1 - q.1) / Router.maxSpeed
                if d < best { best = d }
            }
            return best
        }

        var open: [(Double, Double, String)] = [(h(start), 0, start)]
        var gScore: [String: Double] = [start: 0]
        var came: [String: (String, ResortPackage.GraphJSON.Edge)] = [:]
        var closed: Set<String> = []

        while !open.isEmpty {
            open.sort { $0.0 < $1.0 }      // 小图无需堆
            let (_, g, cur) = open.removeFirst()
            if closed.contains(cur) { continue }
            closed.insert(cur)
            if goals.contains(cur) {
                if cur == start { return .failure(.alreadyThere) }
                return .success(buildLegs(end: cur, came: came))
            }
            for (nxt, e, w) in adj[cur] ?? [] {
                let ng = g + w
                if ng < gScore[nxt] ?? .infinity {
                    gScore[nxt] = ng
                    came[nxt] = (cur, e)
                    open.append((ng + h(nxt), ng, nxt))
                }
            }
        }
        return .failure(.noPath)
    }

    private func nearestNode(to xy: (Double, Double)) -> String? {
        var best: String?
        var bd = Double.infinity
        for (id, n) in nodes {
            let d = hypot(n.0 - xy.0, n.1 - xy.1)
            if d < bd { best = id; bd = d }
        }
        return best
    }

    private func targetNodes(kind: String, id: String) -> Set<String> {
        var out = Set<String>()
        if kind == "piste", let p = pistesByID[id] {
            let pts = p.polyline.map { ($0[0], $0[1]) }
            for (nid, n) in nodes {
                for pt in pts where hypot(n.0 - pt.0, n.1 - pt.1) <= 2.0 {
                    out.insert(nid)
                }
            }
        } else if kind == "lift", let l = liftsByID[id] {
            for (nid, n) in nodes {
                if hypot(n.0 - l.from[0], n.1 - l.from[1]) <= 2.0 ||
                   hypot(n.0 - l.to[0], n.1 - l.to[1]) <= 2.0 {
                    out.insert(nid)
                }
            }
        }
        return out
    }

    private func buildLegs(end: String,
                           came: [String: (String, ResortPackage.GraphJSON.Edge)]) -> RouteResult {
        var chain: [ResortPackage.GraphJSON.Edge] = []
        var nodeChain: [String] = [end]
        var cur = end
        while let (prev, e) = came[cur] {
            chain.append(e)
            nodeChain.append(prev)
            cur = prev
        }
        chain.reverse()
        nodeChain.reverse()

        var legs: [Leg] = []
        for (i, e) in chain.enumerated() {
            let fromXY = nodes[nodeChain[i]]!
            let toXY = nodes[nodeChain[i + 1]]!
            let geo: [(Double, Double)] = [fromXY, toXY]
            switch e.type {
            case "lift":
                let l = e.wayId.flatMap { liftsByWay[$0] }
                legs.append(Leg(type: "lift", name: l?.name,
                                refID: l?.id ?? "lift",
                                lengthM: e.lengthM ?? 0,
                                sec: Router.edgeSeconds(e, pistes: pistesByID, liftsByWay: liftsByWay),
                                turn: "board", nodesXY: geo))
            case "link":
                legs.append(Leg(type: "link", name: nil, refID: "-",
                                lengthM: e.lengthM ?? 0,
                                sec: Router.edgeSeconds(e, pistes: pistesByID, liftsByWay: liftsByWay),
                                nodesXY: geo))
            default:
                let p = e.pisteId.flatMap { pistesByID[$0] }
                legs.append(Leg(type: "piste", name: p?.name,
                                refID: e.pisteId ?? "-",
                                lengthM: e.lengthM ?? 0,
                                sec: Router.edgeSeconds(e, pistes: pistesByID, liftsByWay: liftsByWay),
                                nodesXY: geo))
            }
        }
        // 合并同 piste 相邻段（几何拼接：去重相邻接点）
        var merged: [Leg] = []
        for lg in legs {
            if let last = merged.last, lg.type == "piste", last.type == "piste",
               lg.refID == last.refID {
                var m = merged[merged.count - 1]
                m.lengthM += lg.lengthM
                m.sec += lg.sec
                if let firstOfNew = lg.nodesXY.first,
                   let lastOfOld = m.nodesXY.last,
                   firstOfNew.0 == lastOfOld.0, firstOfNew.1 == lastOfOld.1 {
                    m.nodesXY.append(contentsOf: lg.nodesXY.dropFirst())
                } else {
                    m.nodesXY.append(contentsOf: lg.nodesXY)
                }
                merged[merged.count - 1] = m
            } else {
                merged.append(lg)
            }
        }
        return RouteResult(totalSec: merged.reduce(0) { $0 + $1.sec },
                           totalM: merged.reduce(0) { $0 + $1.lengthM },
                           legs: merged)
    }
}
