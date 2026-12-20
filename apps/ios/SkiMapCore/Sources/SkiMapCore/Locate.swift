import Foundation

// MARK: - 配置（字段名与 specs/golden-events.md 的 locate_config 一致）

public struct LocateConfig: Codable, Equatable, Sendable {
    public var enterDistM: Double = 8.0
    public var leaveDistM: Double = 25.0
    public var headingTolDeg: Double = 45.0
    public var confirmFrames: Int = 4
    public var junctionEnterDistM: Double = 6.0
    public var junctionConfirmFrames: Int = 6
    public var junctionRadiusM: Double = 30.0
    public var speedGateMps: Double = 1.5
    public var stillSpeedMps: Double = 0.8
    public var stillSec: Double = 30.0
    public var cooldownSec: Double = 90.0
    public var stickyDeltaM: Double = 5.0
    public var angleWeight: Double = 0.15

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case enterDistM = "enter_dist_m"
        case leaveDistM = "leave_dist_m"
        case headingTolDeg = "heading_tol_deg"
        case confirmFrames = "confirm_frames"
        case junctionEnterDistM = "junction_enter_dist_m"
        case junctionConfirmFrames = "junction_confirm_frames"
        case junctionRadiusM = "junction_radius_m"
        case speedGateMps = "speed_gate_mps"
        case stillSpeedMps = "still_speed_mps"
        case stillSec = "still_sec"
        case cooldownSec = "cooldown_sec"
        case stickyDeltaM = "sticky_delta_m"
        case angleWeight = "angle_weight"
    }
}

// MARK: - 输入

public struct Fix: Sendable {
    public var x: Double
    public var y: Double
    public var t: Double
    public var speed: Double
    public var course: Double?
    public var alt: Double

    public init(x: Double, y: Double, t: Double, speed: Double,
                course: Double?, alt: Double = 0) {
        self.x = x; self.y = y; self.t = t
        self.speed = speed; self.course = course; self.alt = alt
    }
}

public struct Seg: Sendable {
    public var pisteID: String
    public var ax: Double, ay: Double, bx: Double, by: Double

    public init(_ pisteID: String, _ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) {
        self.pisteID = pisteID
        self.ax = ax; self.ay = ay; self.bx = bx; self.by = by
    }
}

public struct Junction: Sendable {
    public var x: Double, y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

// MARK: - 输出

public struct LocateEvent: Equatable, Sendable {
    public enum Kind: String, Sendable { case enter = "ENTER", exit = "EXIT" }
    public var kind: Kind
    public var t: Double
    public var pisteID: String
    public var dM: Double?
    public var angDeg: Double?
    public var frames: Int?
    public var junction: Bool?
    public var reasonCode: String?

    public init(kind: Kind, t: Double, pisteID: String,
                dM: Double? = nil, angDeg: Double? = nil,
                frames: Int? = nil, junction: Bool? = nil,
                reasonCode: String? = nil) {
        self.kind = kind; self.t = t; self.pisteID = pisteID
        self.dM = dM; self.angDeg = angDeg
        self.frames = frames; self.junction = junction
        self.reasonCode = reasonCode
    }
}

// MARK: - 几何工具

public enum LocateMath {
    public static func project(_ s: Seg, _ px: Double, _ py: Double) -> (Double, Double) {
        let dx = s.bx - s.ax
        let dy = s.by - s.ay
        let l2 = dx * dx + dy * dy
        if l2 <= 0 {
            return (hypot(px - s.ax, py - s.ay), 0)
        }
        let t = ((px - s.ax) * dx + (py - s.ay) * dy) / l2
        let tc = min(1, max(0, t))
        let d = hypot(px - (s.ax + tc * dx), py - (s.ay + tc * dy))
        return (d, t)
    }

    /// 双向航向差（0...180）
    public static func angleDiff(_ a: Double?, _ b: Double?) -> Double {
        guard let a, let b else { return 180 }
        var dd = fabs((a - b).truncatingRemainder(dividingBy: 360))
        if dd > 180 { dd = 360 - dd }
        return dd
    }

    public static func bearing(_ s: Seg) -> Double {
        var d = atan2(s.bx - s.ax, s.by - s.ay) * 180 / .pi
        if d < 0 { d += 360 }
        return d
    }
}

// MARK: - 引擎

public final class LocateEngine {
    public let cfg: LocateConfig

    private var onPiste: String?
    private var lastDistM: Double = .infinity
    private var stillSec: Double = 0
    private var lastAnnounce: [String: Double] = [:]
    private var pendingID: String?
    private var pendingFrames: Int = 0
    private var lastCourse: Double?

    public init(config: LocateConfig = LocateConfig()) {
        self.cfg = config
    }

    public func step(_ fix: Fix, segs: [Seg], junctions: [Junction] = []) -> [LocateEvent] {
        var out: [LocateEvent] = []

        // 静止检测
        if fix.speed < cfg.stillSpeedMps {
            stillSec += 1.0
            if stillSec >= cfg.stillSec {
                if let cur = onPiste {
                    out.append(LocateEvent(kind: .exit, t: fix.t, pisteID: cur,
                                           dM: round1(lastDistM), reasonCode: "SUSPENDED"))
                    onPiste = nil
                }
                if let c = fix.course { lastCourse = c }
                return out
            }
        } else {
            stillSec = 0
        }

        if let c = fix.course { lastCourse = c }

        let nearJunction = junctions.contains {
            hypot(fix.x - $0.x, fix.y - $0.y) <= cfg.junctionRadiusM
        }
        let enterD = nearJunction ? cfg.junctionEnterDistM : cfg.enterDistM
        let need = nearJunction ? cfg.junctionConfirmFrames : cfg.confirmFrames

        // 候选（段内 + 方向 + 打分）
        var cands: [(Seg, Double, Double, Double)] = []
        for s in segs {
            let (d, t) = LocateMath.project(s, fix.x, fix.y)
            if !(t > 0 && t < 1) { continue }
            let course = fix.course ?? lastCourse
            let ang = min(LocateMath.angleDiff(course, LocateMath.bearing(s)),
                          LocateMath.angleDiff(course, LocateMath.bearing(s) + 180))
            if ang > cfg.headingTolDeg { continue }
            cands.append((s, d, ang, d + cfg.angleWeight * ang))
        }
        guard let best = cands.min(by: { $0.3 < $1.3 }) else {
            if let cur = onPiste, lastDistM > cfg.leaveDistM {
                out.append(LocateEvent(kind: .exit, t: fix.t, pisteID: cur, dM: round1(lastDistM)))
                onPiste = nil
                pendingID = nil; pendingFrames = 0
            }
            return out
        }
        let bestID = best.0.pisteID
        let bestD = best.1
        let bestAng = best.2

        // 待定帧计数
        if pendingID == bestID {
            pendingFrames += 1
        } else {
            pendingID = bestID; pendingFrames = 1
        }

        if bestID == onPiste {
            lastDistM = bestD
            return out
        }

        // 粘性
        if let cur = onPiste {
            let curDists = cands.filter { $0.0.pisteID == cur }.map(\.1)
            if let curD = curDists.min() {
                let keep = curD <= cfg.leaveDistM
                let clearlyBetter = (curD - bestD) >= cfg.stickyDeltaM
                if keep || !clearlyBetter {
                    lastDistM = curD
                    pendingID = nil; pendingFrames = 0
                    return out
                }
            }
        }

        // 进入
        if bestD < enterD, pendingFrames >= need, fix.speed > cfg.speedGateMps {
            let last = lastAnnounce[bestID] ?? -.infinity
            if fix.t - last >= cfg.cooldownSec {
                if let cur = onPiste {
                    out.append(LocateEvent(kind: .exit, t: fix.t, pisteID: cur,
                                           dM: round1(lastDistM)))
                }
                out.append(LocateEvent(kind: .enter, t: fix.t, pisteID: bestID,
                                       dM: round1(bestD), angDeg: round1(bestAng),
                                       frames: pendingFrames, junction: nearJunction))
                lastAnnounce[bestID] = fix.t
                onPiste = bestID
                lastDistM = bestD
                pendingID = bestID; pendingFrames = 0
                return out
            }
        }

        if let cur = onPiste {
            let curDists = cands.filter { $0.0.pisteID == cur }.map(\.1)
            if let curD = curDists.min() { lastDistM = curD }
        }
        return out
    }

    private func round1(_ v: Double) -> Double {
        (v * 10).rounded() / 10
    }
}

// MARK: - Golden 解码

public struct GoldenCase: Codable, Sendable {
    public struct Event: Codable, Sendable {
        public var kind: String
        public var t: Double
        public var pisteID: String
        public var reason: [String: GoldenValue]?

        enum CodingKeys: String, CodingKey {
            case kind, t, reason
            case pisteID = "piste_id"
        }
    }

    public var schemaVersion: Int
    public var locateConfig: LocateConfig
    public var events: [Event]

    enum CodingKeys: String, CodingKey {
        case events
        case schemaVersion = "schema_version"
        case locateConfig = "locate_config"
    }
}

/// reason 字段值是多类型（数字/布尔/字符串），用统一包装
public enum GoldenValue: Codable, Sendable {
    case num(Double)
    case bool(Bool)
    case str(String)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let d = try? c.decode(Double.self) { self = .num(d); return }
        if let s = try? c.decode(String.self) { self = .str(s); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "unsupported reason value")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .num(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .str(let v): try c.encode(v)
        }
    }
}
