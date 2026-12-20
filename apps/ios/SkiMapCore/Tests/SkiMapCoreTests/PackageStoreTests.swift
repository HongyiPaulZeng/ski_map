import XCTest
@testable import SkiMapCore

final class PackageStoreTests: XCTestCase {

    /// 构造一个临时 Bundle 目录结构 packages/testresort/{package.json, geo.json}
    private func makeFixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("pkgs-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("packages/testresort", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let pkg: [String: Any] = [
            "schema_version": 1,
            "resort": ["id": "testresort", "name": "测试场",
                       "bbox": [47.0, 90.0, 47.2, 90.2],
                       "origin": [90.1, 47.1]],
            "generated_at": "2026-12-20T00:00:00Z",
            "sources": [ ["name": "OpenStreetMap contributors", "license": "ODbL-1.0"] ],
            "pistes": [
                ["id": "p1", "name": "A道", "ref": nil, "difficulty": "beginner",
                 "length_m": 1200.0, "polyline": [[0, 0], [0, 1000]]],
                ["id": "p2", "name": nil, "difficulty": "expert",
                 "length_m": 800.0, "polyline": [[10, 0], [10, 800]]],
            ],
            "lifts": [
                ["id": "l1", "name": "T1", "type": "chairlift", "from": [0, 0], "to": [0, 500]],
            ],
            "graph": [
                "nodes": [ ["id": "n1", "xy": [0, 0]], ["id": "n2", "xy": [0, 500]] ],
                "edges": [ ["id": "e1", "u": "n1", "v": "n2", "type": "lift", "length_m": 500] ],
            ],
            "warnings": [ ["code": "UNNAMED_PISTE", "count": 1] ],
        ]
        let geo: [String: Any] = [
            "image": "basemap.png", "width": 4096, "height": 4096,
            "top_left": [90.0, 47.2], "bottom_right": [90.2, 47.0],
        ]

        let pkgData = try JSONSerialization.data(withJSONObject: pkg)
        try pkgData.write(to: dir.appendingPathComponent("package.json"))
        let geoData = try JSONSerialization.data(withJSONObject: geo)
        try geoData.write(to: dir.appendingPathComponent("geo.json"))
        return root
    }

    private func fixtureStore() throws -> (PackageStore, URL) {
        let root = try makeFixture()
        let b = Bundle(url: root)!
        return (PackageStore(bundle: b), root)
    }

    func testLoadAndFields() throws {
        let (store, _) = try fixtureStore()
        XCTAssertEqual(try store.available(), ["testresort"])
        let pkg = try store.load(resortID: "testresort")
        XCTAssertEqual(pkg.resort.name, "测试场")
        XCTAssertEqual(pkg.schemaVersion, 1)
        XCTAssertEqual(pkg.pistes.count, 2)
        XCTAssertEqual(pkg.lifts.first?.type, "chairlift")
        // 具名/无名
        XCTAssertEqual(pkg.pistes.filter { $0.name != nil }.count, 1)
        XCTAssertEqual(pkg.warnings?.first?.code, "UNNAMED_PISTE")
        // 具名字段映射
        XCTAssertEqual(pkg.pistes[0].lengthM, 1200.0)
        XCTAssertEqual(pkg.pistes[1].name, nil)
    }

    func testBadSchemaRejected() throws {
        let root = try makeFixture()
        let dir = root.appendingPathComponent("packages/testresort")
        var pkg = try JSONSerialization.jsonObject(
            with: Data(contentsOf: dir.appendingPathComponent("package.json"))) as! [String: Any]
        pkg["schema_version"] = 99
        try JSONSerialization.data(withJSONObject: pkg)
            .write(to: dir.appendingPathComponent("package.json"))
        let store = PackageStore(bundle: Bundle(url: root)!)
        XCTAssertThrowsError(try store.loadFull(resortID: "testresort")) { e in
            guard case PackageStore.StoreError.badSchema(99) = e else {
                return XCTFail("期望 badSchema，实际 \(e)")
            }
        }
    }

    func testGeoIndexQuery() throws {
        let (store, _) = try fixtureStore()
        let loaded = try store.loadFull(resortID: "testresort")
        // (0,0) 附近 30m 应命中两条道（p1 在 0 线，p2 在 10 偏移）
        let near = loaded.index.query(x: 2, y: 5, r: 30)
        XCTAssertTrue(near.contains { $0.id == "p1" })
        XCTAssertTrue(near.contains { $0.id == "p2" })
        // 远离（1000,1000）不命中
        XCTAssertTrue(loaded.index.query(x: 1000, y: 1000, r: 30).isEmpty)
    }

    func testGeoMathRoundtrip() {
        let (lon, lat) = GeoMath.xyToLL(originLon: 90.1, originLat: 47.1, x: 500, y: -800)
        let (x, y) = GeoMath.llToXY(originLon: 90.1, originLat: 47.1, lon: lon, lat: lat)
        XCTAssertEqual(x, 500, accuracy: 0.001)
        XCTAssertEqual(y, -800, accuracy: 0.001)
    }

    func testMissingPackageThrowsNotFound() throws {
        let root = try makeFixture()
        let store = PackageStore(bundle: Bundle(url: root)!)
        XCTAssertThrowsError(try store.load(resortID: "nope")) { e in
            guard case PackageStore.StoreError.notFound = e else {
                return XCTFail("期望 notFound，实际 \(e)")
            }
        }
    }
}
