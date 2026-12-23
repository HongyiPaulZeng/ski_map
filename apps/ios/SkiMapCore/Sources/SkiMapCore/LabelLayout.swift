import CoreGraphics
import Foundation

/// 标注候选：一个待放置的标签（屏幕坐标 + 估算尺寸 + 优先级）
public struct LabelCandidate: Sendable, Equatable {
    public var text: String
    public var point: CGPoint
    public var size: CGSize
    public var priority: Int

    public init(text: String, point: CGPoint, size: CGSize, priority: Int) {
        self.text = text
        self.point = point
        self.size = size
        self.priority = priority
    }
}

/// 已放置标签（矩形用于命中/撞检测）
public struct PlacedLabel: Sendable, Equatable {
    public var text: String
    public var rect: CGRect
    public var point: CGPoint
}

/// 标注布局：按优先级贪心放置，重叠则跳过（保证首屏不糊成一团）
public enum LabelLayout {

    /// 中文按 1 em、西文按 0.56 em 估宽；高度按 1.35 倍字号
    public static func estimateSize(text: String, fontSize: CGFloat,
                                    horizontalPadding: CGFloat = 10) -> CGSize {
        var em: CGFloat = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            let wide = (v >= 0x2E80 && v <= 0x9FFF)      // CJK
                || (v >= 0xF900 && v <= 0xFAFF)
                || (v >= 0xFF00 && v <= 0xFFEF)          // 全角
                || (v >= 0x1F300 && v <= 0x1FAFF)         // emoji
            em += wide ? 1.0 : 0.56
        }
        return CGSize(width: max(em * fontSize + horizontalPadding, fontSize + 6),
                      height: fontSize * 1.35)
    }

    public static func place(_ candidates: [LabelCandidate],
                             bounds: CGRect,
                             padding: CGFloat = 2,
                             maxCount: Int = 80) -> [PlacedLabel] {
        let sorted = candidates.enumerated().sorted { a, b in
            if a.element.priority != b.element.priority {
                return a.element.priority < b.element.priority
            }
            return a.offset < b.offset
        }.map(\.element)

        var placed: [PlacedLabel] = []
        placed.reserveCapacity(min(maxCount, sorted.count))
        for c in sorted {
            if placed.count >= maxCount { break }
            let rect = CGRect(x: c.point.x - c.size.width / 2,
                              y: c.point.y - c.size.height / 2,
                              width: c.size.width, height: c.size.height)
            guard bounds.contains(CGPoint(x: rect.minX, y: rect.minY)),
                  bounds.contains(CGPoint(x: rect.maxX, y: rect.maxY)) else { continue }
            let probe = rect.insetBy(dx: -padding, dy: -padding)
            if placed.contains(where: { $0.rect.insetBy(dx: -padding, dy: -padding)
                .intersects(probe) }) { continue }
            placed.append(PlacedLabel(text: c.text, rect: rect, point: c.point))
        }
        return placed
    }
}
