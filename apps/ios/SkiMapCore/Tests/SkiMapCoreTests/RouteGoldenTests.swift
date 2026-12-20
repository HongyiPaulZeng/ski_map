import XCTest
@testable import SkiMapCore

final class RouteGoldenTests: XCTestCase {

    /// 与 engine/tests/test_route.py 同一拓扑（端口对照）
    private func pkg() -> ResortPackage {
        .init(
            schemaVersion: 1,
            resort: .init(id: "t", name: "t",
                          bbox: [0, 0, 1, 1], origin: [100.0, 40.0]),
            generatedAt: nil,
            pistes: [
                .init(id: "P1", name: "黑道", ref: nil, difficulty: "advanced",
                      sourceWayIds: nil, lengthM: 500, dropM: nil,
                      avgSlopeDeg: nil, status: nil,
                      polyline: [[0, 1000], [0, 500]]),
                .init(id: "P2", name: "蓝道", ref: nil, difficulty: "beginner",
                      sourceWayIds: nil, lengthM: 400, dropM: nil,
                      avgSlopeDeg: nil, status: nil,
                      polyline: [[0, 400], [0, 0]]),
                .init(id: "P3", name: "连通道", ref: nil, difficulty: "beginner",
                      sourceWayIds: nil, lengthM: 400, dropM: nil,
                      avgSlopeDeg: nil, status: nil,
                      polyline: [[0, 0], [400, 0]]),
                .init(id: "P9", name: "孤立", ref: nil, difficulty: "beginner",
                      sourceWayIds: nil, lengthM: 200, dropM: nil,
                      avgSlopeDeg: nil, status: nil,
                      polyline: [[5000, 5000], [5000, 5200]]),
            ],
            lifts: [
                .init(id: "L1", name: "1索", type: "chairlift",
                      lengthM: 500, estSec: nil, sourceWayID: 91,
                      from: [0, 500], to: [0, 1000]),
            ],
            graph: .init(
                nodes: [
                    .init(id: "S", xy: [0, 1000]),
                    .init(id: "M", xy: [0, 500]),
                    .init(id: "M2", xy: [0, 400]),
                    .init(id: "B", xy: [0, 0]),
                    .init(id: "C", xy: [400, 0]),
                    .init(id: "X", xy: [5000, 5000]),
                    .init(id: "Y", xy: [5000, 5200]),
                ],
                edges: [
                    .init(id: "e1", u: "S", v: "M", type: "piste",
                          lengthM: 500, pisteId: "P1", wayId: nil),
                    .init(id: "e2", u: "M", v: "S", type: "lift",
                          lengthM: 500, pisteId: nil, wayId: 91),
                    .init(id: "e6", u: "M", v: "M2", type: "link",
                          lengthM: 100, pisteId: nil, wayId: nil),
                    .init(id: "e3", u: "M2", v: "B", type: "piste",
                          lengthM: 400, pisteId: "P2", wayId: nil),
                    .init(id: "e4", u: "B", v: "C", type: "piste",
                          lengthM: 400, pisteId: "P3", wayId: nil),
                    .init(id: "e5", u: "X", v: "Y", type: "piste",
                          lengthM: 200, pisteId: "P9", wayId: nil),
                ]),
            warnings: nil)
    }

    func testSummitToBasePiste() throws {
        let r = Router(pkg: pkt())
        let res = try r.route(from: (0, 1000), target: ("piste", "P2")).get()
        XCTAssertEqual(res.legs.map(\.type), ["piste", "link"])
        XCTAssertEqual(res.totalM, 600, accuracy: 1)
        // 500/9 + 100/3 ≈ 88.9
        XCTAssertEqual(res.totalSec, 89, accuracy: 3)
        XCTAssertEqual(res.legs[0].name, "黑道")
    }

    func testBaseToLiftStation() throws {
        let r = Router(pkg: pkt())
        let res = try r.route(from: (0, 0), target: ("lift", "L1")).get()
        XCTAssertEqual(res.legs.map(\.type), ["piste", "link"])
        XCTAssertFalse(res.legs.contains { $0.type == "lift" })
    }

    func testCrossArea() throws {
        let r = Router(pkg: pkt())
        let res = try r.route(from: (0, 1000), target: ("piste", "P3")).get()
        XCTAssertGreaterThanOrEqual(res.totalM, 900)
        XCTAssertGreaterThanOrEqual(
            res.legs.filter { $0.type == "piste" }.count, 2)
    }

    func testIsolatedTarget() {
        let r = Router(pkg: pkt())
        XCTAssertEqual(try? r.route(from: (0, 0), target: ("piste", "P9"))
            .map { Result<RouteResult?, Router.RouteError>.success(nil) },
            nil)
        // 直接断言错误形态
        if case .failure(let e) = r.route(from: (0, 0), target: ("piste", "P9")) {
            XCTAssertEqual(e, .noPath)
        } else {
            XCTFail("期望 NO_PATH")
        }
    }

    func testUnknownTarget() {
        let r = Router(pkg: pkt())
        if case .failure(let e) = r.route(from: (0, 0), target: ("piste", "NOPE")) {
            XCTAssertEqual(e, .targetOffGraph)
        } else {
            XCTFail("期望 TARGET_OFF_GRAPH")
        }
    }

    private func pkt() -> ResortPackage { pkg() }
}
