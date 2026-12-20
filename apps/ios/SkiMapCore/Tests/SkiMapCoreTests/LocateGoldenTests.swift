import XCTest
@testable import SkiMapCore

/// Golden 对照测试：与 Python 引擎（specs/golden/*.json）逐事件比对。
/// 一致性断言精度见 specs/golden-events.md。
final class LocateGoldenTests: XCTestCase {

    struct Fixture: Decodable {
        struct FixDTO: Decodable {
            let x: Double, y: Double, t: Double, speed: Double
            let course: Double?
            let alt: Double?
        }
        struct SegDTO: Decodable {
            let pisteID: String
            let ax: Double, ay: Double, bx: Double, by: Double
            enum CodingKeys: String, CodingKey {
                case pisteID = "piste_id", ax, ay, bx, by
            }
        }
        struct JunctionDTO: Decodable { let x: Double, y: Double }

        let fixes: [FixDTO]
        let segs: [SegDTO]
        let junctions: [JunctionDTO]
    }

    struct CaseFile: Decodable {
        let schemaVersion: Int
        let locateConfig: LocateConfig
        let fixture: Fixture
        let events: [GoldenCase.Event]

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version"
            case locateConfig = "locate_config"
            case fixture, events
        }
    }

    private func loadCases() throws -> [(String, CaseFile)] {
        let bundle = Bundle.module
        let dir = bundle.resourceURL!.appendingPathComponent("Golden")
        let files = try FileManager.default.contentsOfDirectory(at: dir,
                                                               includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var out: [(String, CaseFile)] = []
        for f in files {
            let data = try Data(contentsOf: f)
            let c = try JSONDecoder().decode(CaseFile.self, from: data)
            out.append((f.deletingPathExtension().lastPathComponent, c))
        }
        XCTAssertFalse(out.isEmpty, "缺少 golden 夹具")
        return out
    }

    func testGoldenCases() throws {
        let cases = try loadCases()
        for (name, c) in cases {
            let engine = LocateEngine(config: c.locateConfig)
            let segs = c.fixture.segs.map { Seg($0.pisteID, $0.ax, $0.ay, $0.bx, $0.by) }
            let junctions = c.fixture.junctions.map { Junction(x: $0.x, y: $0.y) }
            var events: [LocateEvent] = []
            for f in c.fixture.fixes {
                let fix = Fix(x: f.x, y: f.y, t: f.t, speed: f.speed,
                              course: f.course, alt: f.alt ?? 0)
                events.append(contentsOf: engine.step(fix, segs: segs, junctions: junctions))
            }

            XCTAssertEqual(events.count, c.events.count,
                           "[\(name)] 事件数量不一致")
            for (got, want) in zip(events, c.events) {
                XCTAssertEqual(got.kind.rawValue, want.kind, "[\(name)] kind")
                XCTAssertEqual(got.pisteID, want.pisteID, "[\(name)] piste")
                XCTAssertEqual(got.t, want.t, accuracy: 0.25, "[\(name)] t")
                if let w = want.reason?["d_m"], case .num(let v) = w {
                    XCTAssertEqual(got.dM ?? .nan, v, accuracy: 0.05, "[\(name)] d_m")
                }
                if let w = want.reason?["ang_deg"], case .num(let v) = w {
                    XCTAssertEqual(got.angDeg ?? .nan, v, accuracy: 0.05, "[\(name)] ang")
                }
                if let w = want.reason?["frames"], case .num(let v) = w {
                    XCTAssertEqual(got.frames, Int(v), "[\(name)] frames")
                }
                if let w = want.reason?["junction"], case .bool(let v) = w {
                    XCTAssertEqual(got.junction, v, "[\(name)] junction")
                }
                if let w = want.reason?["reason_code"], case .str(let v) = w {
                    XCTAssertEqual(got.reasonCode, v, "[\(name)] reason_code")
                }
            }
        }
    }
}
