import SwiftUI

/// 雪道难度（国际惯例：绿/蓝/红/黑，野雪橙）。
public enum PisteDifficulty: String, CaseIterable, Sendable {
    case beginner
    case intermediate
    case advanced
    case expert
    case freeride
    case unknown

    public static func from(_ raw: String?) -> PisteDifficulty {
        guard let raw else { return .unknown }
        return PisteDifficulty(rawValue: raw.lowercased()) ?? .unknown
    }

    public var title: String {
        switch self {
        case .beginner: return "初级"
        case .intermediate: return "中级"
        case .advanced: return "高级"
        case .expert: return "黑钻"
        case .freeride: return "野雪"
        case .unknown: return "未知"
        }
    }

    /// 图例顺序 / 标注优先级（越小越靠前）
    public var order: Int {
        switch self {
        case .beginner: return 0
        case .intermediate: return 1
        case .advanced: return 2
        case .expert: return 3
        case .freeride: return 4
        case .unknown: return 5
        }
    }

    public var color: Color {
        switch self {
        case .beginner: return Color(red: 0.13, green: 0.72, blue: 0.33)   // 绿
        case .intermediate: return Color(red: 0.16, green: 0.40, blue: 0.94) // 蓝
        case .advanced: return Color(red: 0.93, green: 0.27, blue: 0.27)    // 红
        case .expert: return Color(red: 0.10, green: 0.11, blue: 0.14)      // 黑
        case .freeride: return Color(red: 0.96, green: 0.62, blue: 0.04)    // 橙
        case .unknown: return Color(white: 0.55)
        }
    }

    /// 线宽（像素）：难度越高越粗，便于快速识别
    public var lineWidth: CGFloat {
        switch self {
        case .beginner: return 3.0
        case .intermediate: return 3.4
        case .advanced: return 3.8
        case .expert: return 4.2
        case .freeride: return 2.6
        case .unknown: return 2.0
        }
    }
}

/// 地标类别（OSM 派生）
public enum PoiCategory: String, Sendable {
    case peak
    case station
    case lodge
    case hotel
    case food
    case parking
    case other

    public static func from(_ raw: String?) -> PoiCategory {
        guard let raw else { return .other }
        return PoiCategory(rawValue: raw.lowercased()) ?? .other
    }

    public var title: String {
        switch self {
        case .peak: return "峰顶"
        case .station: return "缆车站"
        case .lodge: return "雪具/服务"
        case .hotel: return "住宿"
        case .food: return "餐饮"
        case .parking: return "停车场"
        case .other: return "地标"
        }
    }

    /// 图上图标（Canvas 里用 emoji 绘制，避免符号缩放问题）
    public var glyph: String {
        switch self {
        case .peak: return "⛰️"
        case .station: return "🚡"
        case .lodge: return "🏠"
        case .hotel: return "🏨"
        case .food: return "🍜"
        case .parking: return "🅿️"
        case .other: return "📍"
        }
    }

    public var tint: Color {
        switch self {
        case .peak: return Color(red: 0.42, green: 0.36, blue: 0.56)
        case .station: return Color(red: 0.10, green: 0.45, blue: 0.55)
        case .lodge: return Color(red: 0.16, green: 0.44, blue: 0.62)
        case .hotel: return Color(red: 0.56, green: 0.30, blue: 0.62)
        case .food: return Color(red: 0.78, green: 0.42, blue: 0.15)
        case .parking: return Color(red: 0.30, green: 0.36, blue: 0.42)
        case .other: return Color(white: 0.45)
        }
    }

    /// 标注优先级（越小越容易被优先放置）
    public var labelPriority: Int {
        switch self {
        case .peak: return 0
        case .lodge: return 1
        case .station: return 2
        case .hotel: return 3
        case .food: return 5
        case .parking: return 6
        case .other: return 7
        }
    }

    /// 该类地标在多大缩放下才显示（px/m）：越小越早出现
    public var minScale: Double {
        switch self {
        case .peak, .lodge: return 0.03
        case .station: return 0.045
        case .hotel: return 0.05
        case .food, .parking, .other: return 0.08
        }
    }
}
