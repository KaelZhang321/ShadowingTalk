import Foundation

/// 「完整开始 / 全部模式」整课连练纯逻辑规划器：
/// 严格按课程目录原数组顺序依次衔接全部有字幕小节（不因已完成或难易交替而跳节），
/// 与单节模式下 `findNextSectionInFull` 的「难易交替 + 跳过已完成」规则区分开。
public enum FullCoursePlanner {

    /// 可纳入全课连练的小节：有逐句字幕的非空小节，保持课程目录原始顺序。
    public static func playableSections(in sections: [CourseSection]) -> [CourseSection] {
        sections.filter { $0.hasSentences }
    }

    /// 当前小节之后的下一小节（严格按目录顺序，不跳过已完成小节）。
    public static func nextSection(afterN currentN: Int, in sections: [CourseSection]) -> CourseSection? {
        let list = playableSections(in: sections)
        guard let idx = list.firstIndex(where: { $0.n == currentN }), idx + 1 < list.count else { return nil }
        return list[idx + 1]
    }

    /// 当前小节之前的上一小节。
    public static func previousSection(beforeN currentN: Int, in sections: [CourseSection]) -> CourseSection? {
        let list = playableSections(in: sections)
        guard let idx = list.firstIndex(where: { $0.n == currentN }), idx > 0 else { return nil }
        return list[idx - 1]
    }

    /// 当前小节在全部可连练小节中的 1 起始序号与总节数（找不到时序号取 0）。
    public static func position(currentN: Int, in sections: [CourseSection]) -> (index: Int, total: Int) {
        let list = playableSections(in: sections)
        guard let idx = list.firstIndex(where: { $0.n == currentN }) else { return (0, list.count) }
        return (idx + 1, list.count)
    }

    public static func positionText(currentN: Int, in sections: [CourseSection]) -> String {
        let p = position(currentN: currentN, in: sections)
        guard p.index > 0 else { return "全课共 \(p.total) 节" }
        return "全课第 \(p.index)/\(p.total) 节"
    }

    public static func isLastSection(currentN: Int, in sections: [CourseSection]) -> Bool {
        nextSection(afterN: currentN, in: sections) == nil
    }

    /// 全课连练中按「下一句」是否应跨到下一小节（当前已是本节最后一句或本节为空）。
    public static func nextSentenceShouldCrossSection(s: Int, sentenceCount: Int) -> Bool {
        sentenceCount <= 0 || s >= sentenceCount - 1
    }

    /// 全课连练中按「上一句」是否应跨回上一小节最后一句（当前已是本节第一句）。
    public static func prevSentenceShouldCrossSection(s: Int) -> Bool {
        s <= 0
    }
}
