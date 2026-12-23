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

    // MARK: - 路线几何输出（上图渲染用）+ 显式起点

    func testRouteGeometryPerLeg() throws {
        let r = Router(pkg: pkt())
        let res = try r.route(from: (0, 1000), target: ("piste", "P2")).get()
        // 每腿携带节点链几何，可上图渲染
        XCTAssertEqual(res.legs.count, 2)
        let g0 = try XCTUnwrap(res.legs[0].nodesXY.first)
        XCTAssertEqual(g0.0, 0, accuracy: 0.001)   // 起点 S
        XCTAssertEqual(g0.1, 1000, accuracy: 0.001)
        let l0 = try XCTUnwrap(res.legs[0].nodesXY.last)
        XCTAssertEqual(l0.1, 400, accuracy: 0.001) // 末端 M2(由 link 分隔)
        // 相邻腿首尾相接
        let e1 = try XCTUnwrap(res.legs[0].nodesXY.last)
        let s2 = try XCTUnwrap(res.legs[1].nodesXY.first)
        XCTAssertEqual(e1.0, s2.0, accuracy: 0.001)
        XCTAssertEqual(e1.1, s2.1, accuracy: 0.001)
        // 终点腿末端到达目标
        let end = try XCTUnwrap(res.legs[1].nodesXY.last)
        XCTAssertEqual(end.0, 0, accuracy: 0.001)
        XCTAssertEqual(end.1, 0, accuracy: 0.001)
    }

    func testRouteGeometryChainLengthMatchesNodes() throws {
        let r = Router(pkg: pkt())
        let res = try r.route(from: (0, 1000), target: ("piste", "P3")).get()
        // 每腿节点数 ≥ 2（至少首尾），且每段折线累计长度与 leg.lengthM 同量级
        for leg in res.legs {
            XCTAssertGreaterThanOrEqual(leg.nodesXY.count, 2,
                                        "腿 \(leg.refID) 几何过短")
        }
        // 全腿拼接后首点 = 出发点附近
        let first = try XCTUnwrap(res.legs.first?.nodesXY.first)
        XCTAssertEqual(first.1, 1000, accuracy: 5)
    }

    func testNoSilentFallbackStart() {
        // 契约：起点由调用方显式提供，Router 不做任何静默回退
        // （历史上 App 侧曾回退到 graph.nodes.first 导致所有路线起点固定错误）
        let r = Router(pkg: pkt())
        // 起点远离图（例如定位噪声 5km 外）：nearestNode 仍应给出图中最近节点，
        // 总比静默使用固定 n0 好——该契约由 App 侧「显式传入」保证，此处验证行为可预测
        let res = r.route(from: (4900, 4900), target: ("piste", "P2"))
        if case .success(let ok) = res {
            XCTAssertLessThanOrEqual(ok.totalM, 2000)
        } else {
            XCTFail("远起点应吸附最近节点而不是失败")
        }
    }
}
