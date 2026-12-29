import Foundation

/// 单门课程的「收藏 / 正在学章节标记 / 最近学习记录」聚合条目。
public struct CourseLibraryEntry: Codable, Equatable, Identifiable {
    public var id: String                 // 课程 vid
    public var favorite: Bool             // 是否已收藏
    public var favoriteAt: Double         // 最近一次收藏时间戳（秒）
    public var markedSection: Int?        // 手动标记「我现在在学」的小节号；nil 表示未做手动标记
    public var markedAt: Double           // 最近一次标记在学的时间戳
    public var lastStudiedAt: Double      // 最近一次实际学习（进入练习/切句/切节）时间戳
    public var lastStudiedSec: Int        // 最近实际学习到的小节号
    public var lastStudiedSentence: Int   // 最近实际学习到的句索引（0 基）

    public init(id: String,
                favorite: Bool = false,
                favoriteAt: Double = 0,
                markedSection: Int? = nil,
                markedAt: Double = 0,
                lastStudiedAt: Double = 0,
                lastStudiedSec: Int = 0,
                lastStudiedSentence: Int = 0) {
        self.id = id
        self.favorite = favorite
        self.favoriteAt = favoriteAt
        self.markedSection = (markedSection ?? 0) > 0 ? markedSection : nil
        self.markedAt = markedAt
        self.lastStudiedAt = lastStudiedAt
        self.lastStudiedSec = lastStudiedSec
        self.lastStudiedSentence = lastStudiedSentence
    }

    private enum CodingKeys: String, CodingKey {
        case id, favorite, favoriteAt, markedSection, markedAt, lastStudiedAt, lastStudiedSec, lastStudiedSentence
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        favorite = (try? c.decode(Bool.self, forKey: .favorite)) ?? false
        favoriteAt = (try? c.decode(Double.self, forKey: .favoriteAt)) ?? 0
        markedSection = (try? c.decode(Int.self, forKey: .markedSection)).flatMap { $0 > 0 ? $0 : nil }
        markedAt = (try? c.decode(Double.self, forKey: .markedAt)) ?? 0
        lastStudiedAt = (try? c.decode(Double.self, forKey: .lastStudiedAt)) ?? 0
        lastStudiedSec = (try? c.decode(Int.self, forKey: .lastStudiedSec)) ?? 0
        lastStudiedSentence = (try? c.decode(Int.self, forKey: .lastStudiedSentence)) ?? 0
    }

    /// 是否拥有显式「我在学」章节标记
    public var isMarked: Bool { (markedSection ?? 0) > 0 }
}

/// 课程收藏与在学标记集合（Codable 值类型，挂在 AppState @Published 上驱动界面刷新）。
public struct CourseLibraryData: Codable, Equatable {
    public var entries: [String: CourseLibraryEntry]

    public init(entries: [String: CourseLibraryEntry] = [:]) {
        self.entries = entries
    }

    public func entry(for vid: String) -> CourseLibraryEntry? { entries[vid] }
    public func isFavorite(_ vid: String) -> Bool { entries[vid]?.favorite ?? false }
    public func markedSection(for vid: String) -> Int? { entries[vid]?.markedSection }

    @discardableResult
    public mutating func setFavorite(_ fav: Bool, vid: String, now: Double = Date().timeIntervalSince1970) -> Bool {
        guard !vid.isEmpty else { return false }
        var e = entries[vid] ?? CourseLibraryEntry(id: vid)
        e.favorite = fav
        if fav { e.favoriteAt = now }
        entries[vid] = pruneIfEmpty(e)
        return fav
    }

    @discardableResult
    public mutating func toggleFavorite(vid: String, now: Double = Date().timeIntervalSince1970) -> Bool {
        setFavorite(!isFavorite(vid), vid: vid, now: now)
    }

    /// 标记某门课的某一小节为「我现在在学」。
    public mutating func markStudying(vid: String, section: Int, now: Double = Date().timeIntervalSince1970) {
        guard !vid.isEmpty, section > 0 else { return }
        var e = entries[vid] ?? CourseLibraryEntry(id: vid)
        e.markedSection = section
        e.markedAt = now
        entries[vid] = e
    }

    /// 只取消「正在学」标记，不影响收藏与最近学习历史。
    public mutating func clearMark(vid: String) {
        guard var e = entries[vid] else { return }
        e.markedSection = nil
        e.markedAt = 0
        entries[vid] = pruneIfEmpty(e)
    }

    /// 实际学习时自动更新「最近学习」记录（不改变手动标记的章节）。
    public mutating func recordStudy(vid: String, sec: Int, sentence: Int, now: Double = Date().timeIntervalSince1970) {
        guard !vid.isEmpty, sec > 0 else { return }
        var e = entries[vid] ?? CourseLibraryEntry(id: vid)
        e.lastStudiedAt = max(e.lastStudiedAt, now)
        e.lastStudiedSec = sec
        e.lastStudiedSentence = max(0, sentence)
        entries[vid] = e
    }

    private func pruneIfEmpty(_ e: CourseLibraryEntry) -> CourseLibraryEntry? {
        if !e.favorite && !e.isMarked && e.lastStudiedAt <= 0 { return nil }
        return e
    }

    // MARK: - 排序与集合（首页规则：我在学 → 我收藏 → 其他）

    public func priorityTier(for vid: String) -> Int {
        guard let e = entries[vid] else { return 2 }
        if e.isMarked { return 0 }
        if e.favorite { return 1 }
        return 2
    }

    private func tierSortTimestamp(_ e: CourseLibraryEntry) -> Double {
        switch priorityTier(for: e.id) {
        case 0: return max(e.markedAt, e.lastStudiedAt)
        case 1: return max(e.favoriteAt, e.lastStudiedAt)
        default: return e.lastStudiedAt
        }
    }

    /// 稳定排序：Tier 0「我在学」按最近活跃倒序 → Tier 1「我收藏」按收藏/学习最近倒序 → Tier 2 保持原目录顺序。
    public static func sortedVideos(_ videos: [Video], using lib: CourseLibraryData) -> [Video] {
        var originalIdx: [String: Int] = [:]
        for (i, v) in videos.enumerated() where originalIdx[v.id] == nil { originalIdx[v.id] = i }
        return videos.sorted { a, b in
            let ta = lib.priorityTier(for: a.id)
            let tb = lib.priorityTier(for: b.id)
            if ta != tb { return ta < tb }
            if ta == 2 { return (originalIdx[a.id] ?? 0) < (originalIdx[b.id] ?? 0) }
            let ea = lib.entries[a.id] ?? CourseLibraryEntry(id: a.id)
            let eb = lib.entries[b.id] ?? CourseLibraryEntry(id: b.id)
            let ka = lib.tierSortTimestamp(ea)
            let kb = lib.tierSortTimestamp(eb)
            if abs(ka - kb) > 0.001 { return ka > kb }
            return (originalIdx[a.id] ?? 0) < (originalIdx[b.id] ?? 0)
        }
    }

    /// 手动标记「正在学」的课程 ID，按最近标记/最近学习倒序。
    public func markedIDsSorted() -> [String] {
        entries.values.filter { $0.isMarked }.sorted {
            let ka = max($0.markedAt, $0.lastStudiedAt)
            let kb = max($1.markedAt, $1.lastStudiedAt)
            return ka > kb
        }.map { $0.id }
    }

    /// 收藏课程 ID，按最近收藏/最近学习倒序。
    public func favoriteIDsSorted() -> [String] {
        entries.values.filter { $0.favorite }.sorted {
            let ka = max($0.favoriteAt, $0.lastStudiedAt)
            let kb = max($1.favoriteAt, $1.lastStudiedAt)
            return ka > kb
        }.map { $0.id }
    }

    /// 首页「我的学习书架」默认聚合：正在学在前，其余收藏在后（去重）。
    public func focusShelfIDs() -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for vid in markedIDsSorted() + favoriteIDsSorted() where seen.insert(vid).inserted {
            out.append(vid)
        }
        return out
    }

    /// 最近学习过的课程 ID（按 lastStudiedAt 倒序）。
    public func recentStudiedIDs(limit: Int = 12) -> [String] {
        Array(entries.values.filter { $0.lastStudiedAt > 0 }.sorted {
            if abs($0.lastStudiedAt - $1.lastStudiedAt) > 0.001 { return $0.lastStudiedAt > $1.lastStudiedAt }
            return $0.id < $1.id
        }.prefix(max(1, limit)).map { $0.id })
    }

    // MARK: - 时间展示

    public static func relativeTimeLabel(_ ts: Double, now: Double = Date().timeIntervalSince1970) -> String {
        guard ts > 0 else { return "" }
        let diff = max(0, now - ts)
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(max(1, Int(diff / 60))) 分钟前" }
        let cal = Calendar.current
        let tDate = Date(timeIntervalSince1970: ts)
        let nowDate = Date(timeIntervalSince1970: now)
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "HH:mm"
        let hm = fmt.string(from: tDate)
        if cal.isDate(tDate, inSameDayAs: nowDate) { return "今天 \(hm)" }
        if let y = cal.date(byAdding: .day, value: -1, to: nowDate), cal.isDate(tDate, inSameDayAs: y) { return "昨天 \(hm)" }
        fmt.dateFormat = "M月d日"
        return fmt.string(from: tDate)
    }
}
