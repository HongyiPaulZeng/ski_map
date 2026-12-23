import SwiftUI

// MARK: - 雪场包模型（specs/resort-package.schema.json v1）

public struct ResortPackage: Codable, Sendable {
    public struct Resort: Codable, Sendable {
        public var id: String
        public var name: String
        public var bbox: [Double]
        public var origin: [Double]
        public var elevation: Elevation?
        public struct Elevation: Codable, Sendable {
            public var min: Double?
            public var max: Double?
        }
    }

    public struct Piste: Codable, Sendable, Identifiable {
        public var id: String
        public var name: String?
        public var ref: String?
        public var difficulty: String   // beginner/intermediate/advanced/expert/freeride/unknown
        public var sourceWayIds: [Int]?
        public var lengthM: Double
        public var dropM: Double?
        public var avgSlopeDeg: Double?
        public var status: String?
        public var polyline: [[Double]]

        enum CodingKeys: String, CodingKey {
            case id, name, ref, difficulty, status, polyline
            case lengthM = "length_m"
            case dropM = "drop_m"
            case avgSlopeDeg = "avg_slope_deg"
            case sourceWayIds = "source_way_ids"
        }
    }

    public struct Lift: Codable, Sendable, Identifiable {
        public var id: String
        public var name: String?
        public var type: String
        public var lengthM: Double?
        public var estSec: Double?
        public var sourceWayID: Int?
        public var from: [Double]
        public var to: [Double]

        enum CodingKeys: String, CodingKey {
            case id, name, type, from, to
            case lengthM = "length_m"
            case estSec = "est_sec"
            case sourceWayID = "source_way_id"
        }
    }

    public struct GraphJSON: Codable, Sendable {
        public var nodes: [Node]
        public var edges: [Edge]
        public struct Node: Codable, Sendable {
            public var id: String
            public var xy: [Double]
        }
        public struct Edge: Codable, Sendable {
            public var id: String
            public var u: String
            public var v: String
            public var type: String
            public var lengthM: Double?
            public var pisteId: String?
            public var wayId: Int?
            enum CodingKeys: String, CodingKey {
                case id, u, v, type
                case lengthM = "length_m"
                case pisteId = "piste_id"
                case wayId = "way_id"
            }
        }
    }

    public struct Warning: Codable, Sendable {
        public var code: String
        public var count: Int?
    }

    /// 地标（峰顶/缆车站/雪具大厅/酒店/餐饮/停车场），schema v2 起
    public struct Poi: Codable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var category: String
        public var xy: [Double]
        public var elevation: Double?

        public init(id: String, name: String, category: String,
                    xy: [Double], elevation: Double? = nil) {
            self.id = id
            self.name = name
            self.category = category
            self.xy = xy
            self.elevation = elevation
        }
    }

    public var schemaVersion: Int
    public var resort: Resort
    public var generatedAt: String?
    public var pistes: [Piste]
    public var lifts: [Lift]
    public var pois: [Poi]?
    public var graph: GraphJSON
    public var warnings: [Warning]?

    enum CodingKeys: String, CodingKey {
        case resort, pistes, lifts, pois, graph, warnings
        case schemaVersion = "schema_version"
        case generatedAt = "generated_at"
    }
}

// MARK: - 地理（局部米制 ↔ WGS84）

public enum GeoMath {
    public static let mPerDegLat: Double = 111_320.0

    public static func llToXY(originLon: Double, originLat: Double,
                              lon: Double, lat: Double) -> (Double, Double) {
        let kx = cos(originLat * .pi / 180)
        return ((lon - originLon) * mPerDegLat * kx,
                (lat - originLat) * mPerDegLat)
    }

    public static func xyToLL(originLon: Double, originLat: Double,
                              x: Double, y: Double) -> (Double, Double) {
        let kx = cos(originLat * .pi / 180)
        return (originLon + x / (mPerDegLat * kx),
                originLat + y / mPerDegLat)
    }
}

// MARK: - 局部米制网格索引（PackageStore 附带）

public struct GeoIndex {
    private let cellSize: Double
    private var cells: [String: [ResortPackage.Piste]] = [:]

    /// cellSize 单位米；默认 50 m（详细设计 §4.4）
    public init(pistes: [ResortPackage.Piste], cellSize: Double = 50) {
        self.cellSize = cellSize
        for p in pistes {
            var keys = Set<String>()
            for c in p.polyline {
                keys.insert(Self.key(x: c[0], y: c[1], cell: cellSize))
            }
            for k in keys {
                cells[k, default: []].append(p)
            }
        }
    }

    /// 查询 (x,y) 半径 r 内涉及的雪道（去重；候选集，精度由调用方投影过滤）
    public func query(x: Double, y: Double, r: Double) -> [ResortPackage.Piste] {
        var out: Set<String> = []
        var result: [ResortPackage.Piste] = []
        let rCells = Int(ceil(r / cellSize))
        let cx = Int(floor(x / cellSize))
        let cy = Int(floor(y / cellSize))
        for i in (cx - rCells)...(cx + rCells) {
            for j in (cy - rCells)...(cy + rCells) {
                for p in cells[Self.key(i: i, j: j, cell: cellSize)] ?? [] {
                    if out.insert(p.id).inserted {
                        result.append(p)
                    }
                }
            }
        }
        return result
    }

    private static func key(x: Double, y: Double, cell: Double) -> String {
        key(i: Int(floor(x / cell)), j: Int(floor(y / cell)), cell: cell)
    }
    private static func key(i: Int, j: Int, cell: Double) -> String {
        "\(i):\(j)"
    }
}
