import Foundation

/// 课程详情「逐句精听目录」纯逻辑筛选与统计（供 UI 与单元测试共用）。
public enum CourseDirectory {
    /// filterRaw: 0 全部 / 1 未练 / 2 已完成；query 支持节号（12 / P12 / 第12节）、时间点（2:06）、英文句或中文译文。
    public static func filterSections(_ sections: [CourseSection],
                                      query: String,
                                      filterRaw: Int,
                                      isDone: (Int) -> Bool) -> [CourseSection] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sections.filter { sec in
            let done = isDone(sec.n)
            if filterRaw == 1 && done { return false }
            if filterRaw == 2 && !done { return false }
            if q.isEmpty { return true }
            return matches(sec, query: q)
        }
    }

    public static func matches(_ sec: CourseSection, query qLower: String) -> Bool {
        if qLower.isEmpty { return true }
        let compact = qLower.replacingOccurrences(of: " ", with: "")
        if compact == "第\(sec.n)节" || compact == "p\(sec.n)" || compact == "\(sec.n)" { return true }
        if sec.startLabel.lowercased().contains(qLower) || sec.endLabel.lowercased().contains(qLower) { return true }
        return sec.sentences.contains { s in
            s.text.lowercased().contains(qLower) || s.zh.lowercased().contains(qLower)
        }
    }

    public static func zhReadyCount(_ sections: [CourseSection]) -> Int {
        sections.reduce(0) { acc, sec in
            acc + sec.sentences.filter { !$0.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        }
    }

    public static func sentenceCount(_ sections: [CourseSection]) -> Int {
        sections.reduce(0) { $0 + $1.sentences.count }
    }

    /// 全文小节完整性校验：所有小节均带非空句子与词级时间轴。
    public static func isFullTextSubtitled(_ sections: [CourseSection]) -> Bool {
        !sections.isEmpty && sections.allSatisfy { sec in
            !sec.sentences.isEmpty && sec.sentences.allSatisfy { !$0.text.isEmpty && !$0.words.isEmpty }
        }
    }
}
