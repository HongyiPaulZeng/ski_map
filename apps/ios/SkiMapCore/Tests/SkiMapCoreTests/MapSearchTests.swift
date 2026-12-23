import XCTest
@testable import SkiMapCore

final class MapSearchTests: XCTestCase {

    private func makeEntry(_ name: String, kind: String = "piste",
                           sub: String = "") -> SearchEntry {
        SearchEntry(id: "\(kind):\(name)", kind: kind, name: name, subtitle: sub,
                    xy: CGPointDouble(0, 0))
    }

    func testPrefixRanksBeforeContains() {
        let entries = [makeEntry("雪道-大狼王"), makeEntry("大狼王山脊"), makeEntry("狼王座")]
        let out = MapSearch.match("大狼", entries: entries)
        XCTAssertEqual(out.first?.name, "大狼王山脊")
        XCTAssertEqual(out.count, 2)
    }

    func testExactMatchFirst() {
        let entries = [makeEntry("红缆"), makeEntry("红缆上站"), makeEntry("橙缆")]
        let out = MapSearch.match("红缆", entries: entries)
        XCTAssertEqual(out.first?.name, "红缆")
    }

    func testEmptyQueryReturnsPrefix() {
        let entries = (0..<40).map { makeEntry("雪道\($0)") }
        let out = MapSearch.match("", entries: entries, limit: 5)
        XCTAssertEqual(out.count, 5)
    }

    func testSubtitleMatchedAsFallback() {
        let entries = [makeEntry("西餐厅", kind: "poi", sub: "餐饮 · 2900 m"),
                       makeEntry("东陵玉道", sub: "初级 · 1.2 km")]
        let out = MapSearch.match("餐饮", entries: entries)
        XCTAssertEqual(out.first?.name, "西餐厅")
    }

    func testCaseInsensitive() {
        let entries = [makeEntry("Snowpark A")]
        XCTAssertEqual(MapSearch.match("snowpark", entries: entries).count, 1)
    }

    func testEntriesIncludePistesLiftsAndPois() {
        let pkg = ResortPackage(
            schemaVersion: 2,
            resort: .init(id: "t", name: "测试场", bbox: [0, 0, 1, 1], origin: [0, 0]),
            generatedAt: nil,
            pistes: [.init(id: "p1", name: "东陵玉道", ref: nil, difficulty: "beginner",
                           sourceWayIds: nil, lengthM: 1163.9, dropM: nil,
                           avgSlopeDeg: nil, status: nil,
                           polyline: [[0, 0], [10, 10]])],
            lifts: [.init(id: "l1", name: "1索", type: "gondola", lengthM: 900,
                          estSec: 300, sourceWayID: 1, from: [0, 0], to: [100, 100])],
            pois: [.init(id: "n1", name: "1900 雪具大厅", category: "lodge",
                         xy: [5, 5], elevation: 1877.6)],
            graph: .init(nodes: [], edges: []),
            warnings: nil)

        let entries = MapSearch.entries(pkg: pkg)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(Set(entries.map(\.kind)), ["piste", "lift", "poi"])
    }
}
