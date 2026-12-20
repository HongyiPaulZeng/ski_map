import XCTest
@testable import SkiMapCore

final class FixAndAnnounceTests: XCTestCase {

    func testFixFilterDropsBadAccuracy() {
        var f = FixFilter()
        let bad = LocationFix(lat: 47.1, lon: 90.1, alt: 0, speed: 5,
                              course: nil, t: 100, acc: 50)
        XCTAssertNil(f.process(bad))
        let good = LocationFix(lat: 47.1, lon: 90.1, alt: 0, speed: 5,
                               course: 90, t: 101, acc: 8)
        XCTAssertNotNil(f.process(good))
    }

    func testAnnounceTextNamedPiste() {
        let p = ResortPackage.Piste(id: "p1", name: "宝石大道", ref: nil,
                                    difficulty: "beginner",
                                    sourceWayIds: nil, lengthM: 8_100,
                                    dropM: nil, avgSlopeDeg: nil, status: nil,
                                    polyline: [])
        let t = AnnounceText.enter(piste: p)
        XCTAssertEqual(t, "进入宝石大道，初级，全长8.1公里")
    }

    func testAnnounceTextUnnamedSkipped() {
        let p = ResortPackage.Piste(id: "p2", name: nil, ref: nil,
                                    difficulty: "expert",
                                    sourceWayIds: nil, lengthM: 500,
                                    dropM: nil, avgSlopeDeg: nil, status: nil,
                                    polyline: [])
        XCTAssertNil(AnnounceText.enter(piste: p))
    }

    func testAnnounceShortPisteUsesMeters() {
        let p = ResortPackage.Piste(id: "p3", name: "金丝玉道", ref: nil,
                                    difficulty: "intermediate",
                                    sourceWayIds: nil, lengthM: 410,
                                    dropM: nil, avgSlopeDeg: nil, status: nil,
                                    polyline: [])
        XCTAssertEqual(AnnounceText.enter(piste: p), "进入金丝玉道，中级，全长410米")
    }

    /// 端到端：合成定位流 → 过滤 → 投影 → 引擎 → ENTER 事件
    func testLocatePipelineEndToEnd() throws {
        let pkg = ResortPackage(
            schemaVersion: 1,
            resort: .init(id: "t", name: "t", bbox: [47, 90, 47.2, 90.2],
                          origin: [90.1, 47.1]),
            generatedAt: nil,
            pistes: [
                .init(id: "pA", name: "A道", ref: nil, difficulty: "advanced",
                      sourceWayIds: nil, lengthM: 1000, dropM: nil,
                      avgSlopeDeg: nil, status: nil,
                      polyline: [[0, 0], [0, 1000]]),
                .init(id: "pN", name: nil, ref: nil, difficulty: "beginner",
                      sourceWayIds: nil, lengthM: 1200, dropM: nil,
                      avgSlopeDeg: nil, status: nil,
                      polyline: [[50, 0], [50, 1200]]),
            ],
            lifts: [],
            graph: .init(nodes: [.init(id: "n1", xy: [0, 0]),
                                 .init(id: "n2", xy: [0, 1000]),
                                 .init(id: "n3", xy: [50, 0]),
                                 .init(id: "n4", xy: [50, 1200])],
                         edges: [.init(id: "e1", u: "n1", v: "n2", type: "piste",
                                       lengthM: 1000, pisteId: "pA"),
                                 .init(id: "e2", u: "n3", v: "n4", type: "piste",
                                       lengthM: 1200, pisteId: "pN")]),
            warnings: nil)

        let index = GeoIndex(pistes: pkg.pistes)
        var filter = FixFilter(projector: FixProjector(originLon: 90.1, originLat: 47.1))

        // 沿 A 道（x=0）从南往北滑：经度不变=0 线，纬度从 47.1-40m 到 47.1+80m
        let mPerLat = GeoMath.mPerDegLat
        var events: [String] = []
        var engine = EngineHarness()
        for i in 0..<15 {
            let y = -40.0 + Double(i) * 12
            let lat = 47.1 + y / mPerLat
            let fix = LocationFix(lat: lat, lon: 90.1, alt: 0, speed: 6,
                                  course: 0, t: 1000 + Double(i), acc: 5)
            guard let f2 = filter.process(fix) else { continue }
            events.append(contentsOf: engine.step(fix: f2, package: pkg, index: index))
        }
        XCTAssertEqual(events, ["ENTER:pA"])
    }
}

/// 测试用轻量引擎壳：投影 + 候选 + LocateEngine（与 LocateController 同口径）
struct EngineHarness {
    private var engine = LocateEngine()
    private var projectorCache: (Double, Double)?

    mutating func step(fix: LocationFix, package: ResortPackage, index: GeoIndex) -> [String] {
        let o = package.resort.origin
        let (x, y) = GeoMath.llToXY(originLon: o[0], originLat: o[1],
                                    lon: fix.lon, lat: fix.lat)
        var segs: [Seg] = []
        for p in index.query(x: x, y: y, r: 25) {
            guard p.polyline.count >= 2 else { continue }
            for i in 0..<(p.polyline.count - 1) {
                let a = p.polyline[i], b = p.polyline[i + 1]
                segs.append(Seg(p.id, a[0], a[1], b[0], b[1]))
            }
        }
        let f = Fix(x: x, y: y, t: fix.t, speed: fix.speed,
                    course: fix.course, alt: fix.alt)
        return engine.step(f, segs: segs).map { "\($0.kind.rawValue):\($0.pisteID)" }
    }
}
