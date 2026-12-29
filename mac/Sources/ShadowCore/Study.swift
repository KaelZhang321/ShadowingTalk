import Foundation

// MARK: - 明日复习队列（1 → 3 → 7 → 15 天，连续记住 4 轮掌握移出，忘了回退一档今天重练）

public struct ReviewItem: Codable, Equatable {
    public var text: String
    public var vid: String
    public var sec: Int
    public var si: Int
    public var stage: Int
    public var dueDay: Int
    public var addedDay: Int

    public init(text: String, vid: String, sec: Int, si: Int, today: Int) {
        self.text = text.trimmingCharacters(in: .whitespaces)
        self.vid = vid; self.sec = sec; self.si = si
        self.stage = 0; self.addedDay = today; self.dueDay = today + ReviewQueue.stepDays[0]
    }

    enum CodingKeys: String, CodingKey { case text, vid, sec, si, stage, dueDay, addedDay }
}

public final class ReviewQueue {
    public static let stepDays = [1, 3, 7, 15]
    public static let masterStage = 4
    public private(set) var map: [String: ReviewItem] = [:]
    public private(set) var order: [String] = []

    public init() {}
    private static func key(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces).lowercased()
    }

    public var size: Int { map.count }
    public func contains(_ text: String) -> Bool {
        let k = Self.key(text); return !k.isEmpty && map[k] != nil
    }
    public func get(_ text: String) -> ReviewItem? { map[Self.key(text)] }

    public var all: [ReviewItem] { order.compactMap { map[$0] } }
    public func due(_ today: Int) -> [ReviewItem] { all.filter { $0.dueDay <= today } }
    public func dueCount(_ today: Int) -> Int { due(today).count }

    @discardableResult
    public func add(_ text: String, vid: String, sec: Int, si: Int, today: Int) -> Bool {
        let k = Self.key(text)
        if k.isEmpty || map[k] != nil { return false }
        map[k] = ReviewItem(text: text, vid: vid, sec: sec, si: si, today: today)
        order.append(k)
        return true
    }

    @discardableResult
    public func remove(_ text: String) -> Bool {
        let k = Self.key(text)
        guard map.removeValue(forKey: k) != nil else { return false }
        order.removeAll { $0 == k }
        return true
    }

    public func clear() { map.removeAll(); order.removeAll() }

    /// 记住了：推进档位，达到 4 档掌握并移出（返回 true 表示已掌握移出）。
    @discardableResult
    public func markDone(_ text: String, today: Int) -> Bool {
        let k = Self.key(text)
        guard var it = map[k] else { return false }
        it.stage += 1
        if it.stage >= Self.masterStage {
            remove(text)
            return true
        }
        it.dueDay = today + Self.stepDays[min(it.stage, Self.stepDays.count - 1)]
        map[k] = it
        return false
    }

    public func markAgain(_ text: String, today: Int) {
        let k = Self.key(text)
        guard var it = map[k] else { return }
        it.stage = max(0, it.stage - 1)
        it.dueDay = today
        map[k] = it
    }

    public func label(_ text: String, today: Int) -> String {
        guard let it = get(text) else { return "" }
        let d = it.dueDay - today
        if d == 0 { return "今天复习" }
        if d < 0 { return "待复习" }
        if d == 1 { return "明天复习" }
        return "\(d) 天后复习"
    }

    /// 与 TV Progress 中 review 字段兼容的 JSON 对象字符串。
    public func toJSONObject() -> [String: Any] {
        var out: [String: Any] = [:]
        for k in order {
            guard let it = map[k] else { continue }
            out[k] = ["t": it.text, "vid": it.vid, "sec": it.sec, "si": it.si, "st": it.stage, "due": it.dueDay, "add": it.addedDay]
        }
        return out
    }

    public func load(from obj: [String: Any]) {
        clear()
        for (_, v) in obj {
            guard let d = v as? [String: Any], let t = d["t"] as? String, !t.isEmpty else { continue }
            let item = ReviewItem(text: t, vid: (d["vid"] as? String) ?? "", sec: (d["sec"] as? Int) ?? 0,
                                  si: (d["si"] as? Int) ?? 0, today: (d["add"] as? Int) ?? 0)
            var it = item
            it.stage = (d["st"] as? Int) ?? 0
            it.dueDay = (d["due"] as? Int) ?? 0
            it.addedDay = (d["add"] as? Int) ?? 0
            let key = Self.key(it.text)
            if map[key] == nil { order.append(key) }
            map[key] = it
        }
    }

    // Codable 包装（保持插入顺序持久化）
    struct Wrapper: Codable {
        var order: [String]
        var map: [String: ReviewItem]
    }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(Wrapper(order: order, map: map))
    }

    public func restore(from data: Data) {
        guard let w = try? JSONDecoder().decode(Wrapper.self, from: data) else { return }
        order = w.order.filter { w.map[$0] != nil }
        map = w.map.filter { order.contains($0.key) }
    }

    public func replaceAll(_ rows: [ReviewItem]) {
        order = rows.map { Self.key($0.text) }
        map = [:]
        for r in rows { map[Self.key(r.text)] = r }
    }
}

// MARK: - 生词本（0 今天 / 1–4 间隔档位 / 5 已掌握）

public struct VocabEntry: Codable {
    public var st: Int
    public var at: String
    public var word: String
    public var addedTs: Double
}

public final class VocabBook {
    public static let dueLabels = ["今天", "1 天后", "3 天后", "7 天后", "15 天后", "已掌握"]
    public private(set) var items: [String: VocabEntry] = [:]

    public init() {}
    public static func dueLabel(_ st: Int) -> String { dueLabels[max(0, min(5, st))] }
    public func contains(_ key: String) -> Bool { items[key] != nil }
    public var size: Int { items.count }
    public var newCount: Int { items.values.filter { $0.st <= 0 }.count }
    public var dueCount: Int { items.values.filter { $0.st >= 1 && $0.st <= 4 }.count }

    @discardableResult
    public func toggle(_ key: String, atLabel: String) -> Bool {
        if items[key] != nil { items.removeValue(forKey: key); return false }
        items[key] = VocabEntry(st: 0, at: atLabel.isEmpty ? "今天" : atLabel, word: key, addedTs: Date().timeIntervalSince1970)
        return true
    }

    public func advance(_ key: String) {
        guard var v = items[key] else { return }
        v.st = min(5, v.st + 1)
        items[key] = v
    }

    public func remove(_ key: String) { items.removeValue(forKey: key) }

    public func encoded() -> Data? { try? JSONEncoder().encode(items) }
    public func restore(from data: Data) {
        if let m = try? JSONDecoder().decode([String: VocabEntry].self, from: data) { items = m }
    }

    public func replaceAll(_ dict: [String: VocabEntry]) {
        items = dict
    }
}

// MARK: - 学习进度与统计

public struct LastSession: Codable, Equatable {
    public var vid: String = ""
    public var sec: Int = 0
    public var s: Int = 0
    public var step: Int = 0
    public var quick: Bool = false
    public var isRest: Bool = false // true = 区间泛听小节（restSections）
    public var restIndex: Int = 0

    public init(vid: String = "", sec: Int = 0, s: Int = 0, step: Int = 0, quick: Bool = false, isRest: Bool = false, restIndex: Int = 0) {
        self.vid = vid; self.sec = sec; self.s = s; self.step = step
        self.quick = quick; self.isRest = isRest; self.restIndex = restIndex
    }
}

public struct ScoreRecord: Codable {
    public var date: String
    public var vid: String
    public var sentence: String
    public var total: Int
    public var grade: String
    public var rhythm: Int
    public var complete: Int
    public var fluency: Int
    public var volume: Int
    public var onset: Int

    public init(date: String, vid: String, sentence: String, total: Int, grade: String, rhythm: Int, complete: Int, fluency: Int, volume: Int, onset: Int) {
        self.date = date; self.vid = vid; self.sentence = sentence; self.total = total; self.grade = grade
        self.rhythm = rhythm; self.complete = complete; self.fluency = fluency; self.volume = volume; self.onset = onset
    }
}

public struct ProgressStore: Codable {
    public var last = LastSession()
    public var done: [String: [Int]] = [:] // vid -> 已练小节序号集合
    public var focus: [String: Int] = [:] // ymd -> 专注秒数
    public var scores: [ScoreRecord] = []
    public var loopCfg = LoopConfig()
    public var targetLevel: String = "" // "" 表示未自测/显示全部

    public static let weekTarget = 4
    public static let dayTargetMin = 10
    public static let planWeeks = 8

    public init() {}

    public mutating func markDone(_ vid: String, _ sec: Int) {
        var arr = done[vid] ?? []
        if !arr.contains(sec) { arr.append(sec); arr.sort() }
        done[vid] = arr
    }

    public func isDone(_ vid: String, _ sec: Int) -> Bool { (done[vid] ?? []).contains(sec) }
    /// 只统计真实小节序号（过滤整课完整模式的虚拟编号 -1，避免虚增已完成小节数）。
    public func doneCount(_ vid: String) -> Int { (done[vid] ?? []).filter { $0 > 0 }.count }
    public var totalDoneSections: Int { done.values.reduce(0) { $0 + $1.filter { $0 > 0 }.count } }

    public mutating func addFocus(seconds: Int, todayDays: Int = Dates.today()) {
        guard seconds > 0 else { return }
        let k = Dates.ymd(todayDays)
        focus[k] = (focus[k] ?? 0) + seconds
    }

    public func focusOn(_ ymd: String) -> Int { focus[ymd] ?? 0 }
    public var totalFocusSec: Int { focus.values.reduce(0, +) }
    public var activeDays: Int { focus.filter { $0.value > 0 }.count }

    public func streak(todayDays: Int = Dates.today()) -> Int {
        var cur = todayDays
        if (focus[Dates.ymd(cur)] ?? 0) == 0 { cur -= 1 }
        var n = 0
        while (focus[Dates.ymd(cur)] ?? 0) > 0 { n += 1; cur -= 1 }
        return n
    }

    /// 最近 7 天（今天在最后，index 6）每日专注分钟
    public func weekMinutes(todayDays: Int = Dates.today()) -> [Int] {
        (0..<7).map { off in
            let d = todayDays - (6 - off)
            return Int(round(Double(focus[Dates.ymd(d)] ?? 0) / 60.0))
        }
    }

    public func todayMinutes(todayDays: Int = Dates.today()) -> Int {
        Int(round(Double(focusOn(Dates.ymd(todayDays))) / 60.0))
    }

    public mutating func recordScore(_ r: ScoreRecord) {
        scores.insert(r, at: 0)
        if scores.count > 100 { scores = Array(scores.prefix(100)) }
    }
}

public enum Plan {
    /// 在可练小节里选「下一节」：距离当前最近、未完成且难度相反（易↔难交替）优先，其次最近未完成。
    public static func nextSection(_ diffs: [String], _ done: [Bool], _ curIdx: Int) -> Int {
        let n = diffs.count
        if n == 0 { return -1 }
        let cur = (0..<n).contains(curIdx) ? curIdx : 0
        let isDone: (Int) -> Bool = { i in i >= 0 && i < done.count ? done[i] : false }
        if n == 1 { return isDone(0) ? -1 : 0 }
        let curDiff = diffs[cur]
        for d in 1..<n {
            let right = cur + d, left = cur - d
            if right < n && !isDone(right) && !curDiff.isEmpty && curDiff != diffs[right] { return right }
            if left >= 0 && !isDone(left) && !curDiff.isEmpty && curDiff != diffs[left] { return left }
        }
        for d in 1..<n {
            let right = cur + d, left = cur - d
            if right < n && !isDone(right) { return right }
            if left >= 0 && !isDone(left) { return left }
        }
        return -1
    }
}
