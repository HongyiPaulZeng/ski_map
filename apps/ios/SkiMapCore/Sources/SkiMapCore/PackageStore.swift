import Foundation

/// 雪场包仓库：从 Bundle 根目录加载平铺资源 <id>.package.json / <id>.geo.json / <id>.basemap.png
/// （侧载安装链路不支持 .app 内子目录，资源平铺到根，详细设计 §4.4 + 平铺规约）
public final class PackageStore {

    public struct ResortMeta: Identifiable, Sendable {
        public var id: String { resort.id }
        public var resort: ResortPackage.Resort
        public var pisteCount: Int
        public var liftCount: Int
        public var namedCount: Int
        public var warningCount: Int
    }

    public enum StoreError: LocalizedError {
        case notFound(String)
        case badJSON(String, underlying: String)
        case badSchema(Int)

        public var errorDescription: String? {
            switch self {
            case .notFound(let id): return "雪场包不存在: \(id)"
            case .badJSON(let id, let e): return "包解析失败 \(id): \(e)"
            case .badSchema(let v): return "schema_version \(v) 不支持"
            }
        }
    }

    private let bundle: Bundle

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
    }

    /// Bundle 根目录全部雪场 id（扫描 *.package.json 取前缀）
    public func available() throws -> [String] {
        guard let root = bundle.resourceURL,
              FileManager.default.fileExists(atPath: root.path) else {
            return []
        }
        return try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasSuffix(".package.json") }
            .map { String($0.lastPathComponent.dropLast(".package.json".count)) }
            .sorted()
    }

    public func meta(resortID: String) throws -> ResortMeta {
        let pkg = try load(resortID: resortID)
        return ResortMeta(
            resort: pkg.resort,
            pisteCount: pkg.pistes.count,
            liftCount: pkg.lifts.count,
            namedCount: pkg.pistes.filter { $0.name != nil }.count,
            warningCount: pkg.warnings?.count ?? 0)
    }

    public struct LoadedPackage {
        public let package: ResortPackage
        public let basemapURL: URL?
        public let geo: GeoJSON?
        public let index: GeoIndex
    }

    /// 解析 package.json + geo.json + 空间索引
    public func load(resortID: String) throws -> ResortPackage {
        _ = try loadFull(resortID: resortID).package
        return try loadFull(resortID: resortID).package
    }

    public func loadFull(resortID: String) throws -> LoadedPackage {
        let pkg = try decodePackage(resortID: resortID)
        guard (1...2).contains(pkg.schemaVersion) else {
            throw StoreError.badSchema(pkg.schemaVersion)
        }
        let geo = try? decodeGeo(resortID: resortID)
        let basemapURL = bundle.resourceURL?
            .appendingPathComponent("\(resortID).basemap.png")
        return LoadedPackage(package: pkg,
                             basemapURL: basemapURL,
                             geo: geo,
                             index: GeoIndex(pistes: pkg.pistes))
    }

    // MARK: - 解析

    private func packageURL(resortID: String) throws -> URL {
        let u = bundle.resourceURL?
            .appendingPathComponent("\(resortID).package.json")
        guard let u, FileManager.default.fileExists(atPath: u.path) else {
            throw StoreError.notFound(resortID)
        }
        return u
    }

    private func decodePackage(resortID: String) throws -> ResortPackage {
        let url = try packageURL(resortID: resortID)
        do {
            return try JSONDecoder().decode(ResortPackage.self,
                                            from: Data(contentsOf: url))
        } catch {
            throw StoreError.badJSON(resortID, underlying: "\(error)")
        }
    }

    private func decodeGeo(resortID: String) throws -> GeoJSON? {
        let u = bundle.resourceURL?
            .appendingPathComponent("\(resortID).geo.json")
        guard let u, FileManager.default.fileExists(atPath: u.path) else { return nil }
        return try? JSONDecoder().decode(GeoJSON.self, from: Data(contentsOf: u))
    }
}

/// basemap 伴生的 geo.json 四角映射
public struct GeoJSON: Codable, Sendable {
    public var image: String
    public var width: Int
    public var height: Int
    public var topLeft: [Double]
    public var bottomRight: [Double]

    enum CodingKeys: String, CodingKey {
        case image, width, height
        case topLeft = "top_left"
        case bottomRight = "bottom_right"
    }
}
