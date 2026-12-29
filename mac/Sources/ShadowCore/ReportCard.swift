import Foundation

// MARK: - 跟读打卡战报卡统计模型（纯计算可单测，渲染层用 AppKit/CoreGraphics 原生绘制）

public struct ReportCardData: Equatable {
    public var dateLabel: String
    public var focusMinutes: Int
    public var streakDays: Int
    public var practicedSentences: Int
    public var scoredCount: Int
    public var averageScore: Int
    public var bestScore: Int
    public var bestSentence: String
    public var bestCourseLabel: String
    public var bestRecordingPath: String?
    public var userTitle: String

    public init(dateLabel: String, focusMinutes: Int, streakDays: Int, practicedSentences: Int, scoredCount: Int,
                averageScore: Int, bestScore: Int, bestSentence: String, bestCourseLabel: String,
                bestRecordingPath: String?, userTitle: String) {
        self.dateLabel = dateLabel; self.focusMinutes = focusMinutes; self.streakDays = streakDays
        self.practicedSentences = practicedSentences; self.scoredCount = scoredCount
        self.averageScore = averageScore; self.bestScore = bestScore; self.bestSentence = bestSentence
        self.bestCourseLabel = bestCourseLabel; self.bestRecordingPath = bestRecordingPath; self.userTitle = userTitle
    }
}

public enum ReportCardBuilder {
    public static func make(progress: ProgressStore, attempts: [AttemptRecord], growth: GrowthSummary, today: Int = Dates.today()) -> ReportCardData {
        let dateStr = Dates.ymd(today)
        let (y, m, d) = Dates.civilFromDays(today)
        let todayScores = progress.scores.filter { $0.date == dateStr }
        let validToday = todayScores.filter { $0.total > 0 }
        let avg = validToday.isEmpty ? 0 : Int(round(Double(validToday.map(\.total).reduce(0, +)) / Double(validToday.count)))
        let validAttempts = attempts.filter { $0.valid && $0.total > 0 }
        let best = validAttempts.max { a, b in
            if a.total != b.total { return a.total < b.total }
            return a.ts < b.ts
        }
        // attempt.ts 为 Unix 秒；用本地日历日比较，避免 UTC/北京差 8 小时误判
        let cal = Calendar.current
        let todayPracticed = Set(attempts.filter { cal.isDateInToday(Date(timeIntervalSince1970: $0.ts)) || cal.startOfDay(for: Date(timeIntervalSince1970: $0.ts)) == cal.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(today) * 86_400 + 57_600)) }.map { "\($0.vid):\($0.startMs)" }).count
        let bestLine = best?.sentence ?? todayScores.first?.sentence ?? "今天开口的每一句，都是进步的声音。"
        let bestCourse = best.map { "课程 \($0.vid) · \($0.timeLabel)" } ?? "ShadowingTalk 影子跟读"
        return ReportCardData(
            dateLabel: "\(y) 年 \(m) 月 \(d) 日",
            focusMinutes: progress.todayMinutes(todayDays: today),
            streakDays: progress.streak(todayDays: today),
            practicedSentences: max(todayPracticed, growth.practicedSentences > 0 && !todayScores.isEmpty ? todayScores.count : 0),
            scoredCount: validToday.count,
            averageScore: avg,
            bestScore: best?.total ?? (validToday.map(\.total).max() ?? 0),
            bestSentence: bestLine,
            bestCourseLabel: bestCourse,
            bestRecordingPath: best?.path,
            userTitle: "Lv.\(growth.level) \(growth.profile.title)")
    }
}
