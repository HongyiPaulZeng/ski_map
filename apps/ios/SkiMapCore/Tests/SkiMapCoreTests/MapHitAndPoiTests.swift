import XCTest
@testable import SkiMapCore

final class MapHitAndPoiTests: XCTestCase {

    private let size = CGSize(width: 400, height: 400)

    func testHitOnPisteReturnsSelection() {
        let cam = CameraState(centerX: 0, centerY: 0, scale: 0.2)
        let piste = ResortPackage.Piste(
            id: "p1", name: "东陵玉道", ref: nil, difficulty: "beginner",
            sourceWayIds: nil, lengthM: 1163.9, dropM: nil, avgSlopeDeg: nil,
            status: nil, polyline: [[-100, 0], [100, 0]])
        // 世界 (0,0) 在屏幕中心
        let hit = MapHitTester.hit(at: CGPoint(x: 200, y: 202), size: size,
                                   camera: cam, pistes: [piste], lifts: [])
        XCTAssertEqual(hit?.kind, "piste")
        XCTAssertEqual(hit?.id, "p1")
        XCTAssertTrue(hit?.subtitle.contains("初级") ?? false)
    }

    func testMissWhenFarFromAnyFeature() {
        let cam = CameraState(centerX: 0, centerY: 0, scale: 0.2)
        let piste = ResortPackage.Piste(
            id: "p1", name: nil, ref: nil, difficulty: "advanced",
            sourceWayIds: nil, lengthM: 500, dropM: nil, avgSlopeDeg: nil,
            status: nil, polyline: [[-100, 0], [100, 0]])
        let hit = MapHitTester.hit(at: CGPoint(x: 30, y: 30), size: size,
                                   camera: cam, pistes: [piste], lifts: [])
        XCTAssertNil(hit)
    }

    func testLiftHit() {
        let cam = CameraState(centerX: 50, centerY: 0, scale: 0.2)
        let lift = ResortPackage.Lift(id: "l1", name: "1索", type: "gondola",
                                      lengthM: nil, estSec: nil, sourceWayID: nil,
                                      from: [0, -100], to: [0, 100])
        let hit = MapHitTester.hit(at: CGPoint(x: 191, y: 200), size: size,
                                   camera: cam, pistes: [], lifts: [lift])
        XCTAssertEqual(hit?.kind, "lift")
        XCTAssertEqual(hit?.subtitle.contains("吊箱") ?? false, true)
    }

    func testPoiDecodingWithSchemaV2() throws {
        let json = """
        {"schema_version": 2,
         "resort": {"id": "t", "name": "测试场", "bbox": [0,0,1,1], "origin": [0,0]},
         "pistes": [], "lifts": [],
         "pois": [{"id": "n1", "name": "1900 雪具大厅", "category": "lodge",
                   "xy": [10.5, -3.2], "elevation": 1877.6},
                  {"id": "w2", "name": "停车场", "category": "parking", "xy": [1, 2]}],
         "graph": {"nodes": [], "edges": []}}
        """
        let pkg = try JSONDecoder().decode(ResortPackage.self,
                                           from: Data(json.utf8))
        XCTAssertEqual(pkg.schemaVersion, 2)
        XCTAssertEqual(pkg.pois?.count, 2)
        XCTAssertEqual(pkg.pois?.first?.symbolNameForTest, "lodge")
        XCTAssertEqual(PoiCategory.from(pkg.pois?.first?.category).title, "雪具/服务")
    }

    func testPoiMissingDecodesAsNil() throws {
        let json = """
        {"schema_version": 1,
         "resort": {"id": "t", "name": "测试场", "bbox": [0,0,1,1], "origin": [0,0]},
         "pistes": [], "lifts": [],
         "graph": {"nodes": [], "edges": []}}
        """
        let pkg = try JSONDecoder().decode(ResortPackage.self, from: Data(json.utf8))
        XCTAssertNil(pkg.pois)
    }

    func testDifficultyMapping() {
        XCTAssertEqual(PisteDifficulty.from("intermediate"), .intermediate)
        XCTAssertEqual(PisteDifficulty.from("EXPERT"), .expert)
        XCTAssertEqual(PisteDifficulty.from("weird"), .unknown)
        XCTAssertEqual(PisteDifficulty.from(nil), .unknown)
        XCTAssertLessThan(PisteDifficulty.beginner.order, PisteDifficulty.expert.order)
    }
}

private extension ResortPackage.Poi {
    var symbolNameForTest: String { category }
}
