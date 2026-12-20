import Foundation

/// 导航播报文本生成（纯函数，Swift/测试共享文案口径）
public enum AnnounceText {

    /// D1 确认版文案：进入 <名称>，<难度>，全长 <x> 公里
    /// 无名道返回 nil（不播报，详细设计 §4.7）
    public static func enter(piste: ResortPackage.Piste) -> String? {
        guard let name = piste.name, !name.isEmpty else { return nil }
        let diff = difficultyLabel(piste.difficulty)
        let km = piste.lengthM / 1000
        if km >= 1.0 {
            return "进入\(name)，\(diff)，全长\(String(format: "%.1f", km))公里"
        } else {
            return "进入\(name)，\(diff)，全长\(Int(piste.lengthM))米"
        }
    }

    public static func difficultyLabel(_ d: String) -> String {
        switch d {
        case "beginner": return "初级"
        case "intermediate": return "中级"
        case "advanced": return "高级"
        case "expert": return "黑钻级"
        case "freeride": return "野雪"
        default: return ""
        }
    }
}
