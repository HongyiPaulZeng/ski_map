import Foundation
import CoreLocation

/// 定位流服务（详细设计 §4.6）
/// 协议化：测试用 Mock，真机用 CoreLocation 实现。
public protocol LocationStreaming: AnyObject {
    var stream: AsyncStream<LocationFix> { get }
    func start()
    func stop()
}

/// 引擎无关的定位帧（SkiMapCore 口径；t 为 Unix 秒）
public struct LocationFix: Sendable, Equatable {
    public var lat: Double
    public var lon: Double
    public var alt: Double
    public var speed: Double      // m/s（水平）
    public var course: Double?    // deg
    public var t: TimeInterval
    public var acc: Double        // 水平精度 m

    public init(lat: Double, lon: Double, alt: Double,
                speed: Double, course: Double?, t: TimeInterval, acc: Double) {
        self.lat = lat; self.lon = lon; self.alt = alt
        self.speed = speed; self.course = course
        self.t = t; self.acc = acc
    }
}

/// fix → 引擎坐标（局部米制）转换
public struct FixProjector {
    public let originLon: Double
    public let originLat: Double

    public init(originLon: Double, originLat: Double) {
        self.originLon = originLon
        self.originLat = originLat
    }

    public func project(_ f: LocationFix) -> (x: Double, y: Double) {
        GeoMath.llToXY(originLon: originLon, originLat: originLat,
                       lon: f.lon, lat: f.lat)
    }
}

/// 质量过滤 + 差分航向兜底（详细设计 §4.6）
public struct FixFilter {
    public var maxAcc: Double = 30.0        // 精度差于此直接丢弃
    public var minSpeedForCourse: Double = 1.0

    private var last: (x: Double, y: Double, t: TimeInterval)?
    private var lastCourse: Double?
    private let projector: FixProjector?

    /// 传入 projector 启用相邻帧差分航向；nil 则仅透传 lastCourse
    public init(projector: FixProjector? = nil) {
        self.projector = projector
    }

    /// 返回 nil 表示丢弃
    public mutating func process(_ f: LocationFix) -> LocationFix? {
        guard f.acc <= maxAcc else { return nil }
        var out = f
        if out.course == nil || out.course == nil {
            var derived: Double? = out.course
            if let p = projector, let last = self.last, out.t > last.t {
                let (x, y) = p.project(out)
                let dx = x - last.x, dy = y - last.y
                let v = hypot(dx, dy) / (out.t - last.t)
                if v > minSpeedForCourse {
                    var deg = atan2(dx, dy) * 180 / .pi
                    if deg < 0 { deg += 360 }
                    derived = deg
                } else {
                    derived = out.course ?? lastCourse
                }
            }
            if let p = projector {
                if out.course == nil { out.course = derived }
                let (x, y) = p.project(out)
                self.last = (x, y, out.t)
            }
        }
        lastCourse = out.course
        return out
    }
}
