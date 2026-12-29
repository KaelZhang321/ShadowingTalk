import Foundation

// MARK: - 统一 SRS 卡片模型（合并 ReviewQueue 句块、PhraseBook 短语、VocabBook 单词与精讲生词星标）

public enum SrsCardKind: String, Codable, CaseIterable {
    case word, phrase, sentence

    /// 收藏入口的统一分类规则：一个空白分隔单元是单词，多词表达才是短语。
    /// 所有 UI 入口必须共用此规则，避免单词被写进 phrases.json。
    public static func classify(front: String) -> SrsCardKind {
        let clean = front.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = clean.split(whereSeparator: { $0.isWhitespace })
        return parts.count <= 1 ? .word : .phrase
    }

    public var title: String {
        switch self {
        case .word: return "单词"
        case .phrase: return "短语"
        case .sentence: return "句块"
        }
    }
}

public struct SrsCard: Codable, Equatable, Identifiable {
    public var id: String
    public var kind: String
    public var front: String       // 单词 / 短语 / 句块英文
    public var back: String        // 释义 / 中文翻译
    public var ipa: String
    public var note: String
    public var sourceSentence: String
    public var sourceZh: String
    public var contextBefore: String
    public var contextAfter: String
    public var vid: String
    public var courseTitle: String
    public var sec: Int
    public var si: Int
    public var startMs: Int
    public var endMs: Int
    // FSRS 字段
    public var stability: Double
    public var difficulty: Double
    public var dueDay: Int
    public var reps: Int
    public var lapses: Int
    public var lastReviewDay: Int
    public var createdDay: Int
    public var updatedAt: Double
    public var originDevice: String

    public init(id: String, kind: String, front: String, back: String = "", ipa: String = "", note: String = "",
                sourceSentence: String = "", sourceZh: String = "", contextBefore: String = "", contextAfter: String = "",
                vid: String = "", courseTitle: String = "", sec: Int = 0, si: Int = 0, startMs: Int = 0, endMs: Int = 0,
                stability: Double = 0, difficulty: Double = 5, dueDay: Int, reps: Int = 0, lapses: Int = 0,
                lastReviewDay: Int = 0, createdDay: Int? = nil, updatedAt: Double = Date().timeIntervalSince1970,
                originDevice: String = "mac") {
        self.id = id; self.kind = kind; self.front = front; self.back = back; self.ipa = ipa; self.note = note
        self.sourceSentence = sourceSentence; self.sourceZh = sourceZh
        self.contextBefore = contextBefore; self.contextAfter = contextAfter
        self.vid = vid; self.courseTitle = courseTitle; self.sec = sec; self.si = si
        self.startMs = startMs; self.endMs = endMs
        self.stability = stability; self.difficulty = difficulty; self.dueDay = dueDay
        self.reps = reps; self.lapses = lapses; self.lastReviewDay = lastReviewDay
        self.createdDay = createdDay ?? dueDay; self.updatedAt = updatedAt; self.originDevice = originDevice
    }

    public var cardKind: SrsCardKind { SrsCardKind(rawValue: kind) ?? .phrase }
    public var hasSourceAudio: Bool { !vid.isEmpty && endMs > startMs }

    public func retrievability(today: Int, engine: FSRS6Engine = FSRS6Engine()) -> Double {
        guard lastReviewDay > 0, stability > 0 else { return 1.0 }
        return engine.retrievability(elapsedDays: Double(max(0, today - lastReviewDay)), stability: stability)
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, front, back, ipa, note, sourceSentence, sourceZh, contextBefore, contextAfter
        case vid, courseTitle, sec, si, startMs, endMs
        case stability, difficulty, dueDay, reps, lapses, lastReviewDay, createdDay, updatedAt, originDevice
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        front = (try? c.decode(String.self, forKey: .front)) ?? ""
        id = (try? c.decode(String.self, forKey: .id)) ?? SrsDeck.makeID(kind: SrsCardKind.phrase, front: front)
        kind = (try? c.decode(String.self, forKey: .kind)) ?? SrsCardKind.phrase.rawValue
        back = (try? c.decode(String.self, forKey: .back)) ?? ""
        ipa = (try? c.decode(String.self, forKey: .ipa)) ?? ""
        note = (try? c.decode(String.self, forKey: .note)) ?? ""
        sourceSentence = (try? c.decode(String.self, forKey: .sourceSentence)) ?? ""
        sourceZh = (try? c.decode(String.self, forKey: .sourceZh)) ?? ""
        contextBefore = (try? c.decode(String.self, forKey: .contextBefore)) ?? ""
        contextAfter = (try? c.decode(String.self, forKey: .contextAfter)) ?? ""
        vid = (try? c.decode(String.self, forKey: .vid)) ?? ""
        courseTitle = (try? c.decode(String.self, forKey: .courseTitle)) ?? ""
        sec = (try? c.decode(Int.self, forKey: .sec)) ?? 0
        si = (try? c.decode(Int.self, forKey: .si)) ?? 0
        startMs = (try? c.decode(Int.self, forKey: .startMs)) ?? 0
        endMs = (try? c.decode(Int.self, forKey: .endMs)) ?? startMs
        stability = (try? c.decode(Double.self, forKey: .stability)) ?? 0
        difficulty = (try? c.decode(Double.self, forKey: .difficulty)) ?? 5
        dueDay = (try? c.decode(Int.self, forKey: .dueDay)) ?? Dates.today()
        reps = (try? c.decode(Int.self, forKey: .reps)) ?? 0
        lapses = (try? c.decode(Int.self, forKey: .lapses)) ?? 0
        lastReviewDay = (try? c.decode(Int.self, forKey: .lastReviewDay)) ?? 0
        createdDay = (try? c.decode(Int.self, forKey: .createdDay)) ?? dueDay
        updatedAt = (try? c.decode(Double.self, forKey: .updatedAt)) ?? 0
        originDevice = (try? c.decode(String.self, forKey: .originDevice)) ?? "mac"
    }
}

public final class SrsDeck {
    public private(set) var items: [String: SrsCard] = [:]
    public private(set) var order: [String] = []
    public static let engine = FSRS6Engine()

    public init() {}

    public static func normalize(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    public static func makeID(kind: SrsCardKind, front: String) -> String {
        "\(kind.rawValue):\(shortHash(normalize(front)))"
    }

    public var all: [SrsCard] { order.compactMap { items[$0] } }
    public var size: Int { items.count }
    public func get(id: String) -> SrsCard? { items[id] }
    public func find(kind: SrsCardKind, front: String) -> SrsCard? { items[Self.makeID(kind: kind, front: front)] }

    public func due(_ today: Int) -> [SrsCard] {
        all.filter { $0.dueDay <= today }.sorted { $0.dueDay < $1.dueDay }
    }
    public func dueCount(_ today: Int) -> Int { due(today).count }

    /// 新增或补全卡片；已存在时只补空字段，不覆盖已有 FSRS 进度与到期日。
    @discardableResult
    public func upsert(_ card: SrsCard) -> (id: String, isNew: Bool) {
        let cleanFront = card.front.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanFront.isEmpty else { return ("", false) }
        var c = card
        c.front = cleanFront
        let id = Self.makeID(kind: c.cardKind, front: cleanFront)
        c.id = id
        if var ex = items[id] {
            if ex.back.isEmpty && !c.back.isEmpty { ex.back = c.back }
            if ex.ipa.isEmpty && !c.ipa.isEmpty { ex.ipa = c.ipa }
            if ex.sourceSentence.isEmpty && !c.sourceSentence.isEmpty {
                ex.sourceSentence = c.sourceSentence; ex.sourceZh = c.sourceZh
                ex.contextBefore = c.contextBefore; ex.contextAfter = c.contextAfter
            }
            if ex.vid.isEmpty && !c.vid.isEmpty {
                ex.vid = c.vid; ex.courseTitle = c.courseTitle; ex.sec = c.sec; ex.si = c.si
                ex.startMs = c.startMs; ex.endMs = c.endMs
            }
            if ex.stability <= 0 && c.stability > 0 { ex.stability = c.stability; ex.difficulty = c.difficulty }
            ex.updatedAt = max(ex.updatedAt, c.updatedAt)
            items[id] = ex
            return (id, false)
        }
        items[id] = c
        order.append(id)
        return (id, true)
    }

    public func remove(id: String) {
        items.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    /// 记录一次 FSRS 评分（保留在牌组中，绝不删词）。
    @discardableResult
    public func grade(id: String, rating: SrsRating, today: Int = Dates.today(), originDevice: String = "mac", updatedAt: Double = Date().timeIntervalSince1970) -> SrsCard? {
        guard var c = items[id] else { return nil }
        let res = Self.engine.review(stability: c.stability, difficulty: c.difficulty,
                                     lastReviewDay: c.lastReviewDay, today: today, rating: rating)
        c.stability = res.stability; c.difficulty = res.difficulty
        c.dueDay = rating == .good ? res.dueDay : today // 不认识/模糊未学会，退出再进仍在今日队列
        c.reps += 1
        if rating == .again { c.lapses += 1 }
        c.lastReviewDay = today
        c.updatedAt = updatedAt
        c.originDevice = originDevice
        items[id] = c
        return c
    }

    /// 接收来自其他设备（TV / 服务端）的新卡片或更新：按 updatedAt 最后写入胜出，旧状态不覆盖新打分。
    @discardableResult
    public func mergeRemote(_ remote: [SrsCard], today: Int = Dates.today()) -> Int {
        var changed = 0
        for r in remote {
            // 墓碑卡（服务端删除标记：front 为空但 id/updatedAt 保留）：同步清理本地已删卡片，避免删除后复活
            if r.front.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let tid = r.id
                if let local = items[tid], r.updatedAt + 0.001 >= local.updatedAt {
                    items.removeValue(forKey: tid)
                    order.removeAll { $0 == tid }
                    changed += 1
                }
                continue
            }
            let rid = Self.makeID(kind: r.cardKind, front: r.front)
            if var local = items[rid] {
                if r.updatedAt > local.updatedAt + 0.001 {
                    var updated = r
                    updated.id = rid
                    // 保留本地可能更完整的补充说明
                    if updated.ipa.isEmpty { updated.ipa = local.ipa }
                    if updated.back.isEmpty { updated.back = local.back }
                    items[rid] = updated
                    changed += 1
                } else if local.ipa.isEmpty && !r.ipa.isEmpty {
                    local.ipa = r.ipa; items[rid] = local
                }
            } else {
                var fresh = r; fresh.id = rid
                items[rid] = fresh
                if !order.contains(rid) { order.append(rid) }
                changed += 1
            }
        }
        _ = today
        return changed
    }

    public static func cleanSurfaceToken(_ token: String) -> String {
        normalize(token).trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:\"'()[]"))
    }

    public func containsWordToken(_ token: String) -> Bool {
        let norm = Self.cleanSurfaceToken(token)
        return collectedSurfaceForms.contains(norm)
    }

    public var collectedSurfaceForms: Set<String> {
        var s = Set<String>()
        for c in items.values {
            for tok in c.front.lowercased().components(separatedBy: .whitespaces) {
                let clean = Self.cleanSurfaceToken(tok)
                if clean.count >= 2 { s.insert(clean) }
            }
        }
        return s
    }

    /// 把旧三轨（ReviewQueue / PhraseBook / VocabBook）一次性并入 FSRS：保留原 dueDay，seed 初始 S/D，不删除旧文件。
    @discardableResult
    public func migrateLegacy(review: ReviewQueue, phrases: PhraseBook, vocab: VocabBook, today: Int = Dates.today()) -> Int {
        var imported = 0
        let seedS = [0.8, 2.2, 5.0, 11.0, 28.0]
        let seedD = [6.2, 5.6, 5.0, 4.4, 3.8]
        for it in review.all {
            let stage = min(4, max(0, it.stage))
            let (id, isNew) = upsert(SrsCard(
                id: Self.makeID(kind: .phrase, front: it.text), kind: SrsCardKind.phrase.rawValue,
                front: it.text, back: "", sourceSentence: it.text, vid: it.vid, sec: it.sec, si: it.si,
                stability: seedS[stage], difficulty: seedD[stage], dueDay: it.dueDay,
                reps: it.stage, lastReviewDay: max(it.addedDay, it.dueDay - ReviewQueue.stepDays[min(stage, 3)]),
                createdDay: it.addedDay, updatedAt: Double(it.addedDay) * 86_400))
            if isNew { imported += 1 }
            _ = id
        }
        for p in phrases.all {
            let rating = min(5, max(0, p.rating))
            let sSeed = rating == 0 ? 1.2 : pow(2.2, Double(rating))
            let (id, isNew) = upsert(SrsCard(
                id: Self.makeID(kind: .phrase, front: p.english), kind: SrsCardKind.phrase.rawValue,
                front: p.english, back: p.chinese, note: p.note,
                sourceSentence: p.english, vid: p.vid, courseTitle: p.courseTitle, sec: p.sec, si: p.si,
                startMs: p.startMs, endMs: p.endMs, stability: sSeed, difficulty: 5.0 - 0.3 * Double(rating),
                dueDay: p.nextReviewDay, reps: p.reviewCount, lapses: p.lapseCount,
                lastReviewDay: p.reviewCount > 0 ? max(p.collectedDay, p.nextReviewDay - 1) : 0,
                createdDay: p.collectedDay, updatedAt: Double(p.collectedDay) * 86_400 + 1))
            if isNew { imported += 1 }
            _ = id
        }
        for (key, v) in vocab.items {
            let st = min(5, max(0, v.st))
            let (id, isNew) = upsert(SrsCard(
                id: Self.makeID(kind: .word, front: v.word.isEmpty ? key : v.word), kind: SrsCardKind.word.rawValue,
                front: v.word.isEmpty ? key : v.word, back: "", note: v.at,
                dueDay: st == 0 ? today : today + max(0, st == 1 ? 1 : st == 2 ? 3 : st == 3 ? 7 : st == 4 ? 15 : 30),
                reps: st, lastReviewDay: st > 0 ? today - 1 : 0,
                createdDay: Int(v.addedTs / 86_400.0), updatedAt: v.addedTs))
            if isNew { imported += 1 }
            _ = id
        }
        return imported
    }

    struct Wrapper: Codable { var version: Int; var order: [String]; var items: [String: SrsCard] }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(Wrapper(version: 2, order: order, items: items))
    }

    public func restore(from data: Data) {
        if let w = try? JSONDecoder().decode(Wrapper.self, from: data) {
            items = w.items
            var ord = w.order.filter { items[$0] != nil }
            for k in items.keys where !ord.contains(k) { ord.append(k) }
            order = ord
        } else if let arr = try? JSONDecoder().decode([SrsCard].self, from: data) {
            items = [:]; order = []
            for c in arr { upsert(c) }
        }
    }

    public func replaceAll(order newOrder: [String], items newItems: [String: SrsCard]) {
        items = newItems
        var ord = newOrder.filter { items[$0] != nil }
        for k in items.keys where !ord.contains(k) { ord.append(k) }
        order = ord
    }

    public func toServerPayload() -> [[String: Any]] {
        all.map { c in
            [
                "id": c.id, "kind": c.kind, "front": c.front, "back": c.back, "ipa": c.ipa, "note": c.note,
                "sourceSentence": c.sourceSentence, "sourceZh": c.sourceZh,
                "contextBefore": c.contextBefore, "contextAfter": c.contextAfter,
                "vid": c.vid, "courseTitle": c.courseTitle, "sec": c.sec, "si": c.si,
                "startMs": c.startMs, "endMs": c.endMs,
                "stability": c.stability, "difficulty": c.difficulty, "dueDay": c.dueDay,
                "reps": c.reps, "lapses": c.lapses, "lastReviewDay": c.lastReviewDay,
                "createdDay": c.createdDay, "updatedAt": c.updatedAt, "originDevice": c.originDevice
            ] as [String: Any]
        }
    }

    public static func card(fromServerDict d: [String: Any]) -> SrsCard? {
        guard let front = d["front"] as? String, !front.isEmpty else { return nil }
        let kind = (d["kind"] as? String) ?? "phrase"
        func num(_ k: String, _ def: Double) -> Double { (d[k] as? NSNumber)?.doubleValue ?? (d[k] as? Double) ?? def }
        func int(_ k: String, _ def: Int) -> Int { Int(num(k, Double(def))) }
        let id = (d["id"] as? String) ?? makeID(kind: SrsCardKind(rawValue: kind) ?? .phrase, front: front)
        return SrsCard(
            id: id, kind: kind, front: front, back: (d["back"] as? String) ?? "",
            ipa: (d["ipa"] as? String) ?? "", note: (d["note"] as? String) ?? "",
            sourceSentence: (d["sourceSentence"] as? String) ?? "", sourceZh: (d["sourceZh"] as? String) ?? "",
            contextBefore: (d["contextBefore"] as? String) ?? "", contextAfter: (d["contextAfter"] as? String) ?? "",
            vid: (d["vid"] as? String) ?? "", courseTitle: (d["courseTitle"] as? String) ?? "",
            sec: int("sec", 0), si: int("si", 0), startMs: int("startMs", 0), endMs: int("endMs", 0),
            stability: num("stability", 0), difficulty: num("difficulty", 5), dueDay: int("dueDay", Dates.today()),
            reps: int("reps", 0), lapses: int("lapses", 0), lastReviewDay: int("lastReviewDay", 0),
            createdDay: int("createdDay", Dates.today()), updatedAt: num("updatedAt", 0),
            originDevice: (d["originDevice"] as? String) ?? "server")
    }
}

// MARK: - 当轮复习会话：不认识隔 3 张、模糊隔 8 张插回，直到点「认识」才出队

public final class SrsSession {
    public private(set) var queue: [String] = []
    public private(set) var answeredCount = 0
    public private(set) var initialCount = 0
    public var revealed = false

    public init(cardIDs: [String]) {
        var seen = Set<String>()
        self.queue = cardIDs.filter { seen.insert($0).inserted }
        self.initialCount = queue.count
    }

    public var currentID: String? { queue.first }
    public var isFinished: Bool { queue.isEmpty }
    public var progressText: String {
        guard !isFinished else { return "本轮完成 \(initialCount) 张" }
        return "剩余 \(queue.count) 张 · 已认识 \(answeredCount) 次"
    }

    public func reveal() { revealed = true }

    /// 评分并推进队列；返回插回位置偏移（Good 出队返回 0）。同时写回 SrsDeck 的 FSRS 字段。
    @discardableResult
    public func grade(_ rating: SrsRating, in deck: SrsDeck, today: Int = Dates.today()) -> Int {
        guard !queue.isEmpty else { return 0 }
        let id = queue.removeFirst()
        deck.grade(id: id, rating: rating, today: today)
        revealed = false
        if rating == .good {
            answeredCount += 1
            return 0
        }
        let gap = rating == .again ? 3 : 8
        let insertAt = min(queue.count, gap) // 移除当前卡后第 gap 个位置（后面有 gap 张卡时正好隔 gap 张）
        queue.insert(id, at: insertAt)
        return insertAt
    }
}
