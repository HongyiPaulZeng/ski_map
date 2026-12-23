import CoreGraphics
import Foundation

/// 地图点选结果（雪道/缆车）
public struct MapSelection: Sendable, Equatable, Identifiable {
    public var kind: String              // "piste" | "lift"
    public var id: String
    public var name: String
    public var subtitle: String
    public var difficulty: String?
    public var xy: CGPointDouble?        // 命中点（局部米制）

    public init(kind: String, id: String, name: String, subtitle: String,
                difficulty: String? = nil, xy: CGPointDouble? = nil) {
        self.kind = kind
        self.id = id
        self.name = name
        self.subtitle = subtitle
        self.difficulty = difficulty
        self.xy = xy
    }
}

/// 局部米制坐标对（避免到处传元组）
public struct CGPointDouble: Sendable, Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}

public enum MapHitTester {
    /// 屏幕点 → 最近雪道/缆车（阈值内），纯函数便于单测。
    public static func hit(at screen: CGPoint, size: CGSize, camera: CameraState,
                           pistes: [ResortPackage.Piste],
                           lifts: [ResortPackage.Lift],
                           tolerancePixels: CGFloat = 26) -> MapSelection? {
        let world = camera.worldPoint(screen, size: size)
        let tol = Double(tolerancePixels) / max(camera.scale, 0.0001)

        var best: (d: Double, sel: MapSelection)?

        for p in pistes where p.polyline.count >= 2 {
            let difficulty = PisteDifficulty.from(p.difficulty)
            for i in 0..<(p.polyline.count - 1) {
                let a = p.polyline[i], b = p.polyline[i + 1]
                guard a.count >= 2, b.count >= 2 else { continue }
                let d = distanceToSegment(px: world.x, py: world.y,
                                          ax: a[0], ay: a[1], bx: b[0], by: b[1])
                if d <= tol, best == nil || d < best!.d {
                    let sub = "\(difficulty.title) · " +
                        (p.lengthM >= 1000
                         ? String(format: "%.1f km", p.lengthM / 1000)
                         : String(format: "%.0f m", p.lengthM))
                    let near = nearestOnSegment(px: world.x, py: world.y,
                                                ax: a[0], ay: a[1], bx: b[0], by: b[1])
                    best = (d, MapSelection(kind: "piste", id: p.id,
                                            name: p.name ?? p.id,
                                            subtitle: sub,
                                            difficulty: p.difficulty,
                                            xy: CGPointDouble(near.x, near.y)))
                }
            }
        }

        for l in lifts {
            guard l.from.count >= 2, l.to.count >= 2 else { continue }
            let d = distanceToSegment(px: world.x, py: world.y,
                                      ax: l.from[0], ay: l.from[1],
                                      bx: l.to[0], by: l.to[1])
            if d <= tol, best == nil || d < best!.d {
                let near = nearestOnSegment(px: world.x, py: world.y,
                                            ax: l.from[0], ay: l.from[1],
                                            bx: l.to[0], by: l.to[1])
                best = (d, MapSelection(kind: "lift", id: l.id,
                                        name: l.name ?? l.id,
                                        subtitle: "缆车 · \(liftTypeName(l.type))",
                                        xy: CGPointDouble(near.x, near.y)))
            }
        }

        return best?.sel
    }

    public static func liftTypeName(_ type: String) -> String {
        switch type {
        case "chairlift": return "吊椅"
        case "gondola": return "吊箱"
        case "t-bar", "tbar": return "T 型拖牵"
        case "j-bar", "jbar": return "J 型拖牵"
        case "rope_tow", "ropetow": return "拖牵"
        case "platter": return "碟式拖牵"
        case "magic_carpet": return "魔毯"
        default: return type
        }
    }

    // MARK: - 几何

    static func distanceToSegment(px: Double, py: Double,
                                  ax: Double, ay: Double,
                                  bx: Double, by: Double) -> Double {
        let vx = bx - ax, vy = by - ay
        let wx = px - ax, wy = py - ay
        let c1 = vx * wx + vy * wy
        if c1 <= 0 { return hypot(px - ax, py - ay) }
        let c2 = vx * vx + vy * vy
        if c2 <= c1 { return hypot(px - bx, py - by) }
        let t = c1 / c2
        return hypot(px - (ax + t * vx), py - (ay + t * vy))
    }

    static func nearestOnSegment(px: Double, py: Double,
                                 ax: Double, ay: Double,
                                 bx: Double, by: Double) -> (x: Double, y: Double) {
        let vx = bx - ax, vy = by - ay
        let wx = px - ax, wy = py - ay
        let c2 = vx * vx + vy * vy
        guard c2 > 0 else { return (ax, ay) }
        let t = min(1, max(0, (vx * wx + vy * wy) / c2))
        return (ax + t * vx, ay + t * vy)
    }
}
