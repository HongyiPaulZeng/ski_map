import SwiftUI

/// 地图相机：局部米制 ↔ 屏幕像素（北向固定）。
///
/// 约定：`centerX/centerY` 是屏幕中心对应的局部米制坐标，`scale` 是像素/米。
/// 屏幕 x 向东、y 向南（与像素坐标系一致），所以 y 方向需要取反。
public struct CameraState: Equatable, Sendable {
    public static let minScale: Double = 0.02
    public static let maxScale: Double = 2.0

    public var centerX: Double
    public var centerY: Double
    public var scale: Double

    public init(centerX: Double = 0, centerY: Double = 0, scale: Double = 0.15) {
        self.centerX = centerX
        self.centerY = centerY
        self.scale = min(Self.maxScale, max(Self.minScale, scale))
    }

    public var metersPerPixel: Double { scale > 0 ? 1.0 / scale : 0 }

    // MARK: - 坐标转换

    public func screenPoint(x: Double, y: Double, size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + CGFloat(x - centerX) * scale,
                y: size.height / 2 - CGFloat(y - centerY) * scale)
    }

    public func screenPoint(_ xy: [Double], size: CGSize) -> CGPoint {
        guard xy.count >= 2 else { return .zero }
        return screenPoint(x: xy[0], y: xy[1], size: size)
    }

    public func worldPoint(_ p: CGPoint, size: CGSize) -> (x: Double, y: Double) {
        (centerX + Double(p.x - size.width / 2) / scale,
         centerY - Double(p.y - size.height / 2) / scale)
    }

    // MARK: - 手势

    /// 拖动：内容跟手（手指向右 → 地图向右，手指向下 → 地图向下）
    public mutating func pan(dxPixels: Double, dyPixels: Double) {
        centerX -= dxPixels / scale
        centerY += dyPixels / scale
    }

    /// 以屏幕锚点为不动点缩放（捏合中心保持不动）
    public mutating func zoom(factor: Double, anchor: CGPoint, size: CGSize) {
        guard factor > 0, factor.isFinite else { return }
        let world = worldPoint(anchor, size: size)
        let next = min(Self.maxScale, max(Self.minScale, scale * factor))
        scale = next
        centerX = world.x - Double(anchor.x - size.width / 2) / scale
        centerY = world.y + Double(anchor.y - size.height / 2) / scale
    }

    public mutating func focus(x: Double, y: Double, scale newScale: Double? = nil) {
        centerX = x
        centerY = y
        if let newScale, newScale.isFinite, newScale > 0 {
            scale = min(Self.maxScale, max(Self.minScale, newScale))
        }
    }

    /// 让局部米制包围盒适配视图（留边距，按需放大到上限）
    public mutating func fit(minX: Double, maxX: Double,
                             minY: Double, maxY: Double,
                             size: CGSize, padding: CGFloat = 28) {
        let w = max(maxX - minX, 1)
        let h = max(maxY - minY, 1)
        centerX = (minX + maxX) / 2
        centerY = (minY + maxY) / 2
        let availW = max(Double(size.width - padding * 2), 1)
        let availH = max(Double(size.height - padding * 2), 1)
        let s = min(availW / w, availH / h)
        scale = min(Self.maxScale, max(Self.minScale, s))
    }
}
