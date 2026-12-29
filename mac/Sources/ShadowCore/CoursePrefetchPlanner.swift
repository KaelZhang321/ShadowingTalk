import Foundation

/// 学习预取的纯逻辑规划器（不依赖网络与 UI，供单元测试覆盖）。
public enum CoursePrefetchPlanner {
    public static let autoPrefetchEnabledKey = "shadow.autoPrefetchEnabled"
    public static let prefetchNextCoursesKey = "shadow.prefetchNextCourses"
    public static let prefetchCountKey = "shadow.prefetchNextCount"

    public static let defaultPrefetchCount = 2

    public static func normalizedCount(_ raw: Int) -> Int {
        min(5, max(0, raw))
    }

    /// 在已按「我在学 → 我收藏 → 其他」排序的目录中，计算当前课之后建议预取的后续课程。
    /// 顺序：优先当前课在排序表后面的可播放课程，不足时回绕到前面尚未学/未排到的可播放课程；排除当前课与重复 ID。
    public static func upNextPlayable(currentID: String, ordered: [Video], limit: Int) -> [Video] {
        let n = normalizedCount(limit)
        if n == 0 { return [] }
        var seen: Set<String> = [currentID]
        var out: [Video] = []
        let curIdx = ordered.firstIndex(where: { $0.id == currentID }) ?? -1
        // 先遍历当前位置之后的部分，再回绕遍历前面的部分
        let after: [Video] = curIdx >= 0 && curIdx + 1 < ordered.count ? Array(ordered[(curIdx + 1)...]) : []
        let before: [Video] = curIdx > 0 ? Array(ordered[0..<curIdx]) : (curIdx < 0 ? ordered : [])
        for v in after + before {
            guard !seen.contains(v.id) else { continue }
            guard v.audioPlayable else { continue }
            seen.insert(v.id)
            out.append(v)
            if out.count >= n { break }
        }
        return out
    }

    public static func zhStatusLabel(done: Int, total: Int, running: Bool) -> String {
        if total <= 0 { return "中文待字幕装配" }
        if done >= total { return "中文字幕已就绪（\(total)/\(total)）" }
        if running { return "中文字幕后台补齐中（\(done)/\(total)）" }
        return "中文字幕 \(done)/\(total)（未全部就绪）"
    }
}
