import Foundation

// MARK: - 学习成长体系（参考 TideSparrow/shadowing-english 的 XP 封顶日奖、10 级称号与成就徽章）
// 适配点：专注分钟 XP 直接取 ProgressStore.focus（按日封顶 30 分钟），生词/短语数直接取收藏日期，
// 不重复累计历史专注；称号文案沿用 MIT 开源项目的能力阶段命名，经验曲线改为桌面用户可达的 120+60*(lv-1)。

public struct DailyPracticeCount: Codable, Equatable {
    public var date: String // yyyy-MM-dd
    public var sentenceKeys: [String]
    public init(date: String, sentenceKeys: [String] = []) { self.date = date; self.sentenceKeys = sentenceKeys }
}

public struct GrowthLedger: Codable, Equatable {
    public var extraSentenceDays: [String: [String]] // ymd -> 本版本新练习的句子 key（含未出分的跟读句）
    public init(extraSentenceDays: [String: [String]] = [:]) { self.extraSentenceDays = extraSentenceDays }

    public mutating func recordPracticedSentence(_ key: String, today: Int = Dates.today()) {
        guard !key.isEmpty else { return }
        let d = Dates.ymd(today)
        var arr = extraSentenceDays[d] ?? []
        if !arr.contains(key) { arr.append(key) }
        extraSentenceDays[d] = arr
    }
}

public struct LevelProfile: Equatable {
    public let level: Int
    public let title: String
    public let englishTitle: String
    public let ability: String
    public let hexA: UInt32
    public let hexB: UInt32
}

public struct AchievementItem: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let detail: String
    public let icon: String
    public let progress: Int
    public let target: Int
    public let rewardXP: Int
    public var unlocked: Bool { progress >= target }
}

public struct GrowthSummary {
    public let totalXP: Int
    public let level: Int
    public let currentLevelXP: Int
    public let nextLevelXP: Int
    public let profile: LevelProfile
    public let todayXP: Int
    public let todayCheckedIn: Bool
    public let totalMinutes: Int
    public let practicedSentences: Int
    public let phraseCount: Int
    public let doneSections: Int
    public let lessonCount: Int
    public let achievements: [AchievementItem]

    public var levelProgress: Double {
        guard nextLevelXP > 0 else { return 1 }
        return min(1, max(0, Double(currentLevelXP) / Double(nextLevelXP)))
    }
    public var remainingXP: Int { max(0, nextLevelXP - currentLevelXP) }

    public static let profiles: [LevelProfile] = [
        LevelProfile(level: 1, title: "英语启程者", englishTitle: "English Starter", ability: "听懂高频单词与基础短句", hexA: 0x2A1E5C, hexB: 0x6B3FA0),
        LevelProfile(level: 2, title: "基础学习者", englishTitle: "Foundation Learner", ability: "掌握高频词汇与常用短句", hexA: 0x1D3F66, hexB: 0x2F7EC2),
        LevelProfile(level: 3, title: "基础表达者", englishTitle: "Basic Speaker", ability: "能使用简单句型表达需求", hexA: 0x14525C, hexB: 0x1A9BA1),
        LevelProfile(level: 4, title: "生活场景者", englishTitle: "Everyday Learner", ability: "理解常见生活场景中的英语", hexA: 0x1F4A6E, hexB: 0x4D86C2),
        LevelProfile(level: 5, title: "场景应答者", englishTitle: "Situation Responder", ability: "能在熟悉场景作出简短回应", hexA: 0x4B2060, hexB: 0x9A47A8),
        LevelProfile(level: 6, title: "简单交流者", englishTitle: "Simple Communicator", ability: "可完成简短的日常对话", hexA: 0x63323E, hexB: 0xC26E45),
        LevelProfile(level: 7, title: "对话参与者", englishTitle: "Conversation Participant", ability: "能跟上熟悉话题的基础对话", hexA: 0x1E4A6E, hexB: 0x35A2C0),
        LevelProfile(level: 8, title: "稳定交流者", englishTitle: "Steady Communicator", ability: "能围绕熟悉话题持续交流", hexA: 0x3D2B6E, hexB: 0x7E62CC),
        LevelProfile(level: 9, title: "自信沟通者", englishTitle: "Confident Communicator", ability: "可清晰表达经历、计划与观点", hexA: 0x644419, hexB: 0xCC963B),
        LevelProfile(level: 10, title: "日常沟通者", englishTitle: "Daily Communicator", ability: "能够理解并完成大多数日常沟通", hexA: 0x30333E, hexB: 0x9A8456)
    ]

    public static func xpNeededForLevel(_ level: Int) -> Int {
        guard level >= 1 else { return 120 }
        return 120 + (level - 1) * 60
    }

    public static func totalXPToReach(_ level: Int) -> Int {
        guard level > 1 else { return 0 }
        var sum = 0
        for l in 1..<(min(10, level)) { sum += xpNeededForLevel(l) }
        return sum
    }

    public static func compute(progress: ProgressStore, ledger: GrowthLedger,
                               phrases: PhraseBook, lessons: LessonStore,
                               today: Int = Dates.today()) -> GrowthSummary {
        // 1) 专注分钟 XP（按日封顶 30 分钟）+ 学习打卡 5 XP
        let allDays = Set(progress.focus.keys)
        var studyAndCheckXP = 0
        var todayXP = 0
        for ymd in allDays {
            let sec = progress.focus[ymd] ?? 0
            let mins = min(30, max(0, sec / 60))
            let dayXP = mins + (sec > 0 ? 5 : 0)
            studyAndCheckXP += dayXP
            if ymd == Dates.ymd(today) { todayXP += dayXP }
        }
        let todayCheckedIn = (progress.focus[Dates.ymd(today)] ?? 0) > 0

        // 2) 句子练习 XP：合并历史评分记录中当日去重句子与账本记录，按日封顶 20 句，每句 2 XP
        var sentenceDays: [String: Set<String>] = [:]
        for r in progress.scores where r.grade != "未检测到人声" || !r.sentence.isEmpty {
            let key = r.sentence.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !key.isEmpty { sentenceDays[r.date, default: []].insert(key) }
        }
        for (d, arr) in ledger.extraSentenceDays {
            for k in arr { sentenceDays[d, default: []].insert(k.lowercased()) }
        }
        var practicedUnique = Set<String>()
        var sentenceXP = 0
        for (d, set) in sentenceDays {
            practicedUnique.formUnion(set)
            let dayXP = min(20, set.count) * 2
            sentenceXP += dayXP
            if d == Dates.ymd(today) { todayXP += dayXP }
        }

        // 3) 短语收藏 XP：按收藏日期统计，每日封顶 5 条，每条 2 XP
        var phraseDays: [Int: Int] = [:]
        for p in phrases.items.values { phraseDays[p.collectedDay, default: 0] += 1 }
        var phraseXP = 0
        for (day, cnt) in phraseDays {
            let dayXP = min(5, cnt) * 2
            phraseXP += dayXP
            if day == today { todayXP += dayXP }
        }

        let totalXP = studyAndCheckXP + sentenceXP + phraseXP
        var level = 1
        var used = 0
        var next = xpNeededForLevel(level)
        while level < 10 && totalXP >= used + next {
            used += next
            level += 1
            next = xpNeededForLevel(level)
        }
        let profile = profiles[level - 1]
        let currentLevelXP = level == 10 ? max(0, totalXP - used) : max(0, totalXP - used)

        let streak = progress.streak(todayDays: today)
        let minsTotal = progress.totalFocusSec / 60
        let doneSections = progress.totalDoneSections
        let phraseCount = phrases.size
        let lessonCount = lessons.count

        let achievements: [AchievementItem] = [
            AchievementItem(id: "first_voice", title: "初次开口", detail: "完成第 1 次跟读录音练习", icon: "mic.fill",
                            progress: min(1, progress.scores.count), target: 1, rewardXP: 10),
            AchievementItem(id: "streak_3", title: "三日不断", detail: "连续学习满 3 天", icon: "flame.fill",
                            progress: min(3, streak), target: 3, rewardXP: 30),
            AchievementItem(id: "focus_120", title: "专注两小时", detail: "累计专注时长达到 120 分钟", icon: "clock.badge.checkmark",
                            progress: min(120, minsTotal), target: 120, rewardXP: 40),
            AchievementItem(id: "phrase_10", title: "语块收藏家", detail: "短语库收藏满 10 个表达", icon: "text.quote",
                            progress: min(10, phraseCount), target: 10, rewardXP: 25),
            AchievementItem(id: "sec_10", title: "十节精练", detail: "完成 10 个小节练习", icon: "checkmark.seal.fill",
                            progress: min(10, doneSections), target: 10, rewardXP: 50),
            AchievementItem(id: "lesson_5", title: "吃透句子", detail: "积累 5 组三卡精讲", icon: "sparkles",
                            progress: min(5, lessonCount), target: 5, rewardXP: 30)
        ]

        return GrowthSummary(totalXP: totalXP, level: level, currentLevelXP: currentLevelXP,
                             nextLevelXP: next, profile: profile, todayXP: todayXP,
                             todayCheckedIn: todayCheckedIn, totalMinutes: minsTotal,
                             practicedSentences: practicedUnique.count, phraseCount: phraseCount,
                             doneSections: doneSections, lessonCount: lessonCount, achievements: achievements)
    }
}
