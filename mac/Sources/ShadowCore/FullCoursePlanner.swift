import Foundation

/// 「完整开始 / 全课完整模式」纯逻辑规划器：
/// 整门课不分小节，合并为一个完整学习单元：一条覆盖完整视频的时间轴、一份合并后的完整字幕句子列表、
/// 一个独立的虚拟小节编号（-1），绝不与任何真实小节的进度/100LS 记录混淆。
public enum FullCoursePlanner {

    /// 整课虚拟单元编号（存入 `done` / `LastSession.sec` 作为「整课完整模式」标识，不对应任何真实小节）。
    public static let fullCourseSectionN = -1

    /// 把课程全部有字幕小节合并成唯一一个完整学习大节：
    /// - 句子 = 全部真实小节的句子按发声时间 `startMs` 升序合并（原字幕字段逐字保留，不改写文本/时间）；
    /// - 时间范围 = `0` 到完整视频总时长（`courseDurationSec * 1000`，若字幕末尾更长则取字幕末尾），保证时间轴是整条完整视频；
    /// - `n = -1`，`sentenceCount` 为合并后总句数。
    public static func mergedSection(in sections: [CourseSection], courseDurationSec: Int = 0) -> CourseSection? {
        let baseSections = sections.filter { $0.hasSentences }
        let all = baseSections.flatMap(\.sentences)
        guard !all.isEmpty else { return nil }
        let merged = all.sorted { lhs, rhs in
            lhs.startMs != rhs.startMs ? lhs.startMs < rhs.startMs : lhs.endMs < rhs.endMs
        }
        let lastSentEnd = merged.map(\.endMs).max() ?? 0
        let secEnd = baseSections.map(\.endMs).max() ?? 0
        let endMs = max(0, max(courseDurationSec * 1000, max(secEnd, lastSentEnd)))
        let first = baseSections[0]
        let wpmValues = baseSections.map(\.wpm).filter { $0 > 0 }
        let avgWpm = wpmValues.isEmpty ? 0 : wpmValues.reduce(0, +) / wpmValues.count
        let changes = Array(Set(baseSections.flatMap(\.changes))).sorted()
        return CourseSection(
            id: "full_course_\(fullCourseSectionN)",
            n: fullCourseSectionN,
            startMs: 0,
            endMs: max(1000, endMs),
            startLabel: formatClock(0),
            endLabel: formatClock(max(1000, endMs)),
            durationSec: Double(max(1000, endMs)) / 1000.0,
            sentenceCount: merged.count,
            wpm: avgWpm > 0 ? avgWpm : first.wpm,
            level: first.level,
            levelBasis: first.levelBasis,
            difficulty: first.difficulty,
            changes: changes,
            sentences: merged
        )
    }

    /// 「从未完成小节继续」：首个未完成真实小节第一句在合并句子列表中的下标（找不到回退 0）。
    public static func resumeIndexForFirstUnfinished(in sections: [CourseSection],
                                                     mergedSentences: [Sentence],
                                                     isDone: (Int) -> Bool) -> Int {
        for sec in sections where sec.hasSentences && !isDone(sec.n) {
            if let target = sec.sentences.first(where: { s in s.startMs >= 0 }) {
                // 用 startMs/endMs 精确定位到合并列表
                if let idx = mergedSentences.firstIndex(where: { $0.startMs == target.startMs && $0.endMs == target.endMs }) {
                    return idx
                }
            }
        }
        return 0
    }

    /// 在真实小节列表中查找包含指定起始时刻句子的真实小节（用于退出整课模式时回到对应单节）。
    public static func containingSection(forStartMs startMs: Int, in sections: [CourseSection]) -> CourseSection? {
        for sec in sections where sec.hasSentences {
            if sec.sentences.contains(where: { $0.startMs == startMs }) { return sec }
        }
        return sections.first(where: { $0.hasSentences && $0.startMs <= startMs && startMs <= $0.endMs })
    }

    public static func formatClock(_ ms: Int) -> String {
        let totalSec = max(0, ms / 1000)
        return String(format: "%02d:%02d", totalSec / 60, totalSec % 60)
    }
}
