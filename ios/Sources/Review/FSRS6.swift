import Combine
import Foundation

// MARK: - 公开数学规范 FSRS-6（21 参数，与 Mac / Server srs_store.py 完全对齐）

enum SrsRating: Int, Codable, CaseIterable {
    case again = 1 // 不认识
    case hard = 2  // 模糊
    case good = 3  // 认识

    var title: String {
        switch self {
        case .again: return "不认识"
        case .hard: return "模糊"
        case .good: return "认识"
        }
    }

    init(from reviewRating: ReviewRating) {
        switch reviewRating {
        case .again: self = .again
        case .hard: self = .hard
        case .good: self = .good
        }
    }
}

struct FSRSReviewResult: Equatable {
    var stability: Double
    var difficulty: Double
    var dueDay: Int
    var intervalSeconds: Double
    var retrievabilityBefore: Double
}

struct FSRS6Engine {
    static let defaultParameters: [Double] = [
        0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796,
        1.4835, 0.0614, 0.2629, 1.6483, 0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542
    ]
    static let stabilityMin = 0.001

    var w: [Double]
    var desiredRetention: Double
    var maximumIntervalDays: Int

    init(parameters: [Double] = FSRS6Engine.defaultParameters, desiredRetention: Double = 0.9, maximumIntervalDays: Int = 36500) {
        self.w = parameters.count == 21 ? parameters : FSRS6Engine.defaultParameters
        self.desiredRetention = min(0.99, max(0.5, desiredRetention))
        self.maximumIntervalDays = max(1, maximumIntervalDays)
    }

    var decay: Double { -w[20] }
    var factor: Double { pow(0.9, 1.0 / decay) - 1.0 }

    func clampS(_ s: Double) -> Double { max(s, Self.stabilityMin).isFinite ? max(s, Self.stabilityMin) : Self.stabilityMin }
    func clampD(_ d: Double) -> Double { min(10.0, max(1.0, d)) }

    static func epochDay(for date: Date = Date(), calendar: Calendar = .current) -> Int {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let midnight = utc.date(from: comps) ?? date
        return Int(floor(midnight.timeIntervalSince1970 / 86_400.0))
    }

    func retrievability(elapsedDays: Double, stability: Double) -> Double {
        guard stability > 0 else { return 0 }
        return pow(1.0 + factor * max(0, elapsedDays) / stability, decay)
    }

    func initialStability(_ rating: SrsRating) -> Double { clampS(w[rating.rawValue - 1]) }

    func initialDifficulty(_ rating: SrsRating, clamp: Bool = true) -> Double {
        let d = w[4] - exp(w[5] * Double(rating.rawValue - 1)) + 1.0
        return clamp ? clampD(d) : d
    }

    func nextIntervalDaysExact(_ stability: Double) -> Double {
        let days = (clampS(stability) / factor) * (pow(desiredRetention, 1.0 / decay) - 1.0)
        return min(Double(maximumIntervalDays), max(0.0, days))
    }

    func nextIntervalDaysRounded(_ stability: Double) -> Int {
        min(maximumIntervalDays, max(1, Int(nextIntervalDaysExact(stability).rounded())))
    }

    func shortTermStability(_ s: Double, rating: SrsRating) -> Double {
        let increase = exp(w[17] * (Double(rating.rawValue) - 3.0 + w[18])) * pow(clampS(s), -w[19])
        let eff = rating == .again ? increase : max(1.0, increase)
        return clampS(s * eff)
    }

    func nextDifficulty(_ d: Double, rating: SrsRating) -> Double {
        let delta = -w[6] * Double(rating.rawValue - 3)
        let damped = d + (10.0 - d) * delta / 9.0
        let meanReversion = w[7] * initialDifficulty(.good, clamp: false) + (1.0 - w[7]) * damped
        return clampD(meanReversion)
    }

    func nextForgetStability(d: Double, s: Double, r: Double) -> Double {
        let longTerm = w[11] * pow(d, -w[12]) * (pow(s + 1.0, w[13]) - 1.0) * exp((1.0 - r) * w[14])
        return clampS(min(clampS(s), longTerm))
    }

    func nextRecallStability(d: Double, s: Double, r: Double, rating: SrsRating) -> Double {
        let hardPenalty = rating == .hard ? w[15] : 1.0
        let easyBonus = rating == .good ? w[16] : 1.0
        return clampS(s * (1.0 + exp(w[8]) * (11.0 - d) * pow(s, -w[9]) * (exp((1.0 - r) * w[10]) - 1.0) * hardPenalty * easyBonus))
    }

    func review(stability: Double, difficulty: Double, lastReviewDay: Int, today: Int, rating: SrsRating) -> FSRSReviewResult {
        let isNew = lastReviewDay <= 0 || stability <= 0
        let elapsed = isNew ? 0 : max(0, today - lastReviewDay)
        let r = isNew ? 1.0 : retrievability(elapsedDays: Double(elapsed), stability: stability)
        let s: Double
        let d: Double
        if isNew {
            s = initialStability(rating)
            d = initialDifficulty(rating)
        } else if elapsed < 1 {
            s = shortTermStability(stability, rating: rating)
            d = nextDifficulty(difficulty, rating: rating)
        } else {
            s = rating == .again
                ? nextForgetStability(d: difficulty, s: stability, r: r)
                : nextRecallStability(d: difficulty, s: stability, r: r, rating: rating)
            d = nextDifficulty(difficulty, rating: rating)
        }
        let intervalSec: Double
        let dueDay: Int
        if rating == .again {
            intervalSec = 600
            dueDay = today
        } else {
            let exactDays = nextIntervalDaysExact(s)
            intervalSec = max(3600, exactDays * 86_400.0)
            dueDay = today + nextIntervalDaysRounded(s)
        }
        return FSRSReviewResult(stability: s, difficulty: d, dueDay: dueDay, intervalSeconds: intervalSec, retrievabilityBefore: r)
    }

    func previewAll(stability: Double, difficulty: Double, lastReviewDay: Int, today: Int) -> [SrsRating: FSRSReviewResult] {
        let a = review(stability: stability, difficulty: difficulty, lastReviewDay: lastReviewDay, today: today, rating: .again)
        var h = review(stability: stability, difficulty: difficulty, lastReviewDay: lastReviewDay, today: today, rating: .hard)
        var g = review(stability: stability, difficulty: difficulty, lastReviewDay: lastReviewDay, today: today, rating: .good)
        if h.intervalSeconds <= a.intervalSeconds { h.intervalSeconds = a.intervalSeconds + 3600 }
        if g.intervalSeconds <= h.intervalSeconds { g.intervalSeconds = h.intervalSeconds + 3600 }
        return [.again: a, .hard: h, .good: g]
    }

    static func intervalLabel(seconds: Double) -> String {
        if seconds < 3600 { return "\(max(1, Int(seconds / 60))) 分钟" }
        let days = seconds / 86_400.0
        if days < 1.0 { return String(format: "%.1f 小时", seconds / 3600.0) }
        if abs(days.rounded() - days) < 0.06 { return "\(Int(days.rounded())) 天" }
        return String(format: "%.1f 天", days)
    }
}

// MARK: - Cross-Device Compatible FSRS Card & Pure Sync Bridge

struct SrsCard: Codable, Identifiable, Equatable {
    var id: String // normalizedKey: "kind:lowercase text"
    var kind: SavedExpression.Kind
    var text: String
    var translation: String?
    var sourceTitle: String?
    var stability: Double
    var difficulty: Double
    var reps: Int
    var lapses: Int
    var lastReviewDay: Int
    var dueDay: Int
    var updatedAt: Double

    static func new(from expression: SavedExpression, today: Int = FSRS6Engine.epochDay()) -> SrsCard {
        SrsCard(
            id: expression.normalizedKey,
            kind: expression.kind,
            text: expression.text,
            translation: expression.translation,
            sourceTitle: expression.sourceTitle,
            stability: 0,
            difficulty: 0,
            reps: 0,
            lapses: 0,
            lastReviewDay: 0,
            dueDay: today,
            updatedAt: expression.updatedAt.timeIntervalSince1970
        )
    }

    func toReviewCard() -> ReviewCard {
        ReviewCard(id: id, kind: kind, text: text, translation: translation, sourceTitle: sourceTitle, isDemo: false)
    }
}

enum FSRS6SyncBridge {
    /// Merge local cards with remote `LearningProgressSnapshot.srs` JSON array losslessly.
    static func merge(local: [String: SrsCard], remoteJSON: JSONValue, tombstones: [String: Double] = [:]) -> [String: SrsCard] {
        var result = local
        if case .array(let arr) = remoteJSON {
            for item in arr {
                guard let card = parseCard(from: item) else { continue }
                if let deletedAt = tombstones[card.id], deletedAt >= card.updatedAt { continue }
                if let existing = result[card.id] {
                    // Prefer higher rep count or newer updatedAt
                    if card.updatedAt > existing.updatedAt || (card.updatedAt == existing.updatedAt && card.reps > existing.reps) {
                        result[card.id] = card
                    }
                } else {
                    result[card.id] = card
                }
            }
        }
        return result
    }

    static func encodeToJSONValue(_ cards: [SrsCard]) -> JSONValue {
        .array(cards.sorted { $0.id < $1.id }.map { card in
            var obj: [String: JSONValue] = [
                "id": .string(card.id),
                "kind": .string(card.kind.rawValue),
                "text": .string(card.text),
                "stability": .number(card.stability),
                "difficulty": .number(card.difficulty),
                "reps": .number(Double(card.reps)),
                "lapses": .number(Double(card.lapses)),
                "lastReviewDay": .number(Double(card.lastReviewDay)),
                "dueDay": .number(Double(card.dueDay)),
                "updatedAt": .number(card.updatedAt)
            ]
            if let t = card.translation, !t.isEmpty { obj["translation"] = .string(t) }
            if let s = card.sourceTitle, !s.isEmpty { obj["sourceTitle"] = .string(s) }
            return .object(obj)
        })
    }

    private static func parseCard(from value: JSONValue) -> SrsCard? {
        guard case .object(let obj) = value else { return nil }
        guard case .string(let text)? = obj["text"] ?? obj["word"] ?? obj["phrase"], !text.isEmpty else { return nil }
        let kindStr: String
        if case .string(let k)? = obj["kind"] ?? obj["type"] { kindStr = k } else { kindStr = "word" }
        let kind = SavedExpression.Kind(rawValue: kindStr) ?? .word
        let id: String
        if case .string(let rawId)? = obj["id"], !rawId.isEmpty {
            id = rawId
        } else {
            id = "\(kind.rawValue):\(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
        }
        let translation: String?
        if case .string(let t)? = obj["translation"] ?? obj["meaning"] { translation = t } else { translation = nil }
        let sourceTitle: String?
        if case .string(let s)? = obj["sourceTitle"] ?? obj["source"] { sourceTitle = s } else { sourceTitle = nil }

        func num(_ keys: [String], default def: Double = 0) -> Double {
            for k in keys {
                if case .number(let n)? = obj[k] { return n }
            }
            return def
        }
        let today = FSRS6Engine.epochDay()
        return SrsCard(
            id: id,
            kind: kind,
            text: text,
            translation: translation,
            sourceTitle: sourceTitle,
            stability: num(["stability", "s"]),
            difficulty: num(["difficulty", "d"]),
            reps: Int(num(["reps"])),
            lapses: Int(num(["lapses"])),
            lastReviewDay: Int(num(["lastReviewDay", "last_review_day"])),
            dueDay: Int(num(["dueDay", "due_day"], default: Double(today))),
            updatedAt: num(["updatedAt", "updated_at"], default: 0)
        )
    }
}

// MARK: - Persistent MainActor Store

@MainActor
final class FSRS6Store: ObservableObject {
    @Published private(set) var cards: [String: SrsCard] = [:]
    let engine = FSRS6Engine()
    var onMutation: (() -> Void)?

    private let fileURL: URL
    private let persistQueue = DispatchQueue(label: "com.shadowingtalk.ios.srs", qos: .utility)

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("ShadowingTalk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("srs_cards.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: SrsCard].self, from: data) {
            cards = decoded
        }
    }

    /// Ensure every locally saved expression has an FSRS card, and drop deleted ones.
    func syncWithSavedExpressions(_ expressions: [SavedExpression], tombstones: [String: Double]) {
        var changed = false
        let today = FSRS6Engine.epochDay()
        var validKeys = Set<String>()
        for expr in expressions {
            let key = expr.normalizedKey
            validKeys.insert(key)
            if var existing = cards[key] {
                if existing.translation != expr.translation || existing.sourceTitle != expr.sourceTitle {
                    existing.translation = expr.translation
                    existing.sourceTitle = expr.sourceTitle
                    cards[key] = existing
                    changed = true
                }
            } else {
                cards[key] = SrsCard.new(from: expr, today: today)
                changed = true
            }
        }
        for key in Array(cards.keys) where !validKeys.contains(key) {
            if tombstones[key] != nil {
                cards.removeValue(forKey: key)
                changed = true
            }
        }
        if changed { persist() }
    }

    func dueCards(today: Int = FSRS6Engine.epochDay()) -> [SrsCard] {
        cards.values
            .filter { $0.dueDay <= today }
            .sorted { lhs, rhs in
                if lhs.dueDay != rhs.dueDay { return lhs.dueDay < rhs.dueDay }
                return lhs.updatedAt < rhs.updatedAt
            }
    }

    var dueCount: Int {
        let today = FSRS6Engine.epochDay()
        return cards.values.reduce(0) { $0 + ($1.dueDay <= today ? 1 : 0) }
    }

    func previewIntervals(for cardKey: String, today: Int = FSRS6Engine.epochDay()) -> [SrsRating: String] {
        let card = cards[cardKey]
        let previews = engine.previewAll(
            stability: card?.stability ?? 0,
            difficulty: card?.difficulty ?? 0,
            lastReviewDay: card?.lastReviewDay ?? 0,
            today: today
        )
        var labels: [SrsRating: String] = [:]
        for (rating, res) in previews {
            labels[rating] = FSRS6Engine.intervalLabel(seconds: res.intervalSeconds)
        }
        return labels
    }

    @discardableResult
    func rate(cardKey: String, rating: SrsRating, today: Int = FSRS6Engine.epochDay()) -> FSRSReviewResult? {
        guard var card = cards[cardKey] else { return nil }
        let res = engine.review(
            stability: card.stability,
            difficulty: card.difficulty,
            lastReviewDay: card.lastReviewDay,
            today: today,
            rating: rating
        )
        card.stability = res.stability
        card.difficulty = res.difficulty
        card.lastReviewDay = today
        card.dueDay = res.dueDay
        card.reps += 1
        if rating == .again { card.lapses += 1 }
        card.updatedAt = Date().timeIntervalSince1970
        cards[cardKey] = card
        persist()
        onMutation?()
        return res
    }

    func applyRemoteSRS(_ json: JSONValue, tombstones: [String: Double]) {
        let merged = FSRS6SyncBridge.merge(local: cards, remoteJSON: json, tombstones: tombstones)
        if merged != cards {
            cards = merged
            persist()
        }
    }

    func exportSRSJSON() -> JSONValue {
        FSRS6SyncBridge.encodeToJSONValue(Array(cards.values))
    }

    private func persist() {
        let snapshot = cards
        let target = fileURL
        persistQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: target, options: .atomic)
            }
        }
    }
}
