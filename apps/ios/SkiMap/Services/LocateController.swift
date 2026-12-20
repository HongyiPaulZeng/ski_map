import Foundation
import SkiMapCore
import SwiftUI // @Observable 宏展开需要

/// 判定引擎的 App 侧装配：定位流 → 过滤 → 投影 → 引擎 → 事件
/// 事件双出口：AnnounceService（ENTER→TTS）+ UI 状态
@Observable
final class LocateController {

    // MARK: 状态（UI 绑定）
    var currentPisteName: String?
    var currentPisteColor: SwiftUI.Color = .gray
    var speed: Double = 0
    var lastAnnounced: String?
    var isRunning = false

    private let package: ResortPackage
    private let index: GeoIndex
    private let projector: FixProjector
    private var filter = FixFilter()

    private var segCache: [String: [Seg]] = [:]   // piste_id → 投影后段
    private var junctions: [Junction] = []

    public private(set) var engine = LocateEngine()

    public init(loaded: PackageStore.LoadedPackage) {
        self.init(pkg: loaded.package, index: loaded.index,
                  projectorOrigin: loaded.package.resort.origin)
    }

    public convenience init(pkg: ResortPackage, index: GeoIndex) {
        self.init(pkg: pkg, index: index, projectorOrigin: pkg.resort.origin)
    }

    private convenience init(pkg: ResortPackage, index: GeoIndex,
                             projectorOrigin: [Double]) {
        self.init(direct: pkg, index: index, origin: projectorOrigin)
    }

    /// 指定构造器
    private init(direct pkg: ResortPackage, index: GeoIndex, origin: [Double]) {
        self.package = pkg
        self.index = index
        self.projector = FixProjector(originLon: origin[0], originLat: origin[1])
        self.filter = FixFilter(projector: projector)
        self.engine = LocateEngine()
        buildSegments()
    }

    private func buildSegments() {
        // 折线 → Seg list（每相邻两点一段）；分叉/合并都已在引擎层处理
        for p in package.pistes {
            var segs: [Seg] = []
            guard p.polyline.count >= 2 else { continue }
            for i in 0..<(p.polyline.count - 1) {
                let a = p.polyline[i], b = p.polyline[i + 1]
                segs.append(Seg(p.id, a[0], a[1], b[0], b[1]))
            }
            segCache[p.id] = segs
        }
        // 图上度≥3 的节点作为路口（一次构建）
        var degree: [String: Int] = [:]
        for e in package.graph.edges {
            degree[e.u, default: 0] += 1
            degree[e.v, default: 0] += 1
        }
        let nodeXY = Dictionary(uniqueKeysWithValues:
            package.graph.nodes.map { ($0.id, $0.xy) })
        junctions = degree.compactMap { id, d in
            guard d >= 3, let xy = nodeXY[id] else { return nil }
            return Junction(x: xy[0], y: xy[1])
        }
    }

    /// 主循环（由 UI 以 Task 启动；测试直接调 handle 不起 Task）
    func run(stream: AsyncStream<LocationFix>,
             onEnter: @escaping (ResortPackage.Piste, String) -> Void) async {
        isRunning = true
        defer { isRunning = false }
        for await raw in stream {
            guard let fix = filter.process(raw) else { continue }
            await MainActor.run { self.speed = fix.speed }
            handle(fix: fix, onEnter: onEnter)
        }
    }

    /// 单帧处理（可测入口）
    func handle(fix: LocationFix,
                onEnter: @escaping (ResortPackage.Piste, String) -> Void) {
        let (x, y) = projector.project(fix)
        // 候选：25m 半径内的雪道段
        var segs: [Seg] = []
        for p in index.query(x: x, y: y, r: 25) {
            segs.append(contentsOf: segCache[p.id] ?? [])
        }
        let engineFix = Fix(x: x, y: y,
                            t: fix.t,
                            speed: fix.speed,
                            course: fix.course,
                            alt: fix.alt)
        let events = engine.step(engineFix, segs: segs, junctions: junctions)
        for ev in events where ev.kind == .enter {
            if let piste = package.pistes.first(where: { $0.id == ev.pisteID }),
               let text = AnnounceText.enter(piste: piste) {
                currentPisteName = piste.name
                currentPisteColor = DifficultyStyle(piste.difficulty).c
                lastAnnounced = text
                onEnter(piste, text)
            }
        }
    }
}

import SwiftUI

/// 难度样式（App 层呈现口径）
struct DifficultyStyle {
    enum DiffColor { case beginner, intermediate, advanced, expert, freeride, unknown }
    var c: Color
    var raw: DiffColor

    init(_ raw: String) {
        switch raw {
        case "beginner": c = .green; self.raw = .beginner
        case "intermediate": c = .red; self.raw = .intermediate
        case "advanced": c = .black; self.raw = .advanced
        case "expert": c = .orange; self.raw = .expert
        case "freeride": c = .brown; self.raw = .freeride
        default: c = .gray; self.raw = .unknown
        }
    }
}
