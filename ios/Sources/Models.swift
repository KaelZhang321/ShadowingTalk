import Foundation
import CryptoKit
import Combine

struct CloudHealth: Decodable { let version: String; let status: String }
struct MaterialList: Decodable { let items: [Material] }
struct Material: Codable, Identifiable, Hashable {
    struct Media: Codable, Hashable {
        let filename: String
        let contentType: String
        let bytes: Int64
        let sha256: String
    }
    struct WordTiming: Codable, Hashable {
        let w: String
        let t: Int
        let e: Int?
    }
    struct PronunciationChange: Codable, Hashable {
        let type: String
        let from: String
        let to: String?
        let hint: String?
    }
    struct Section: Codable, Identifiable, Hashable {
        let id: String
        let title: String
        let sentences: [Sentence]
        var startMs: Int? = nil
        var endMs: Int? = nil
        var startLabel: String? = nil
        var endLabel: String? = nil
        var wpm: Double? = nil
        var level: String? = nil
        var levelBasis: String? = nil
        var difficulty: String? = nil
        var changes: [String]? = nil
        var hasStudyAnnotations: Bool {
            sentences.contains { $0.hasStudyAnnotations }
        }
    }
    struct Sentence: Codable, Identifiable, Hashable {
        let id: String
        let text: String
        let translation: String?
        let startMs: Int
        let endMs: Int
        var durMs: Int? = nil
        var words: [WordTiming]? = nil
        var changes: [PronunciationChange]? = nil
        var chunks: [String]? = nil
        var lessonNote: String? = nil
        var aiSummary: String? = nil
        var bundledNote: String? {
            let note = (lessonNote ?? aiSummary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return note.isEmpty ? nil : note
        }
        var hasStudyAnnotations: Bool {
            !(words ?? []).isEmpty || !(changes ?? []).isEmpty || !(chunks ?? []).isEmpty || bundledNote != nil
        }
        func changes(for word: String) -> [PronunciationChange] {
            let needle = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
            guard !needle.isEmpty else { return [] }
            return (changes ?? []).filter { change in
                let source = change.from.lowercased()
                return source == needle || source.contains(needle) || needle.contains(source)
            }
        }
        func wordIndex(atMilliseconds elapsed: Int) -> Int? {
            guard let words, !words.isEmpty else { return nil }
            return words.lastIndex { $0.t <= elapsed } ?? 0
        }
    }
    let id: String
    let title: String
    let version: Int
    let updatedAt: String
    let media: Media?
    let sections: [Section]
    var sentences: [Sentence] { sections.flatMap(\.sentences) }
    var hasStudyAnnotations: Bool { sentences.contains { $0.hasStudyAnnotations } }
    var annotatedSentenceCount: Int { sentences.filter { $0.hasStudyAnnotations }.count }
    var durationLabel: String {
        let seconds = (sentences.map(\.endMs).max() ?? 0) / 1000
        return seconds > 0 ? "\(seconds / 60):\(String(format: "%02d", seconds % 60))" : "未标注时长"
    }
    var isDemo: Bool {
        media == nil && ["builtin-original-preview", "builtin-daily", "builtin-work", "builtin-travel", "builtin-study", "builtin-nature"].contains(id)
    }
    static let demo = Material(id: "builtin-original-preview", title: "微小改变，长久的力量", version: 1, updatedAt: "", media: nil, sections: [
        Section(id: "original-section", title: "从一小步开始", sentences: [
            Sentence(id: "original-1", text: "Small steps can make a lasting difference.", translation: "小小的行动，也能带来长久的改变。", startMs: 0, endMs: 4500),
            Sentence(id: "original-2", text: "Give yourself a little time to grow.", translation: "给自己一点成长的时间。", startMs: 4500, endMs: 8500),
            Sentence(id: "original-3", text: "A good question can open a new door.", translation: "一个好问题，能打开一扇新的门。", startMs: 8500, endMs: 13000)
        ])
    ])
}

struct OfflineItem: Codable, Identifiable {
    let material: Material
    let serverKey: String
    let relativeFile: String
    let downloadedAt: Date
    var id: String { serverKey + ":" + material.id }
}

enum LearningTrack: String, Codable, CaseIterable, Identifiable {
    case seven, hundred
    var id: String { rawValue }
    var title: String { self == .seven ? "七步跟读" : "100LS" }
    var names: [String] {
        self == .seven
        ? ["盲听", "小声跟读", "同步朗读", "弄懂原文", "不看原文跟读", "单练难点", "录音对比"]
        : ["无字幕盲听", "中文字幕核对", "英文字幕精学", "片段听说循环", "关字幕97遍"]
    }
    var hints: [String] {
        self == .seven
        ? ["完整听一遍，先抓住大意。", "只抓节奏语调，不求每个词都清楚。", "看着原文，与音频同时读。", "弄懂句意与难点，确认后手动继续。", "比原声晚半秒到一秒，紧紧跟上。", "集中单练自己标记的难句，手动继续。", "本批尚未实现录音和评分，可先复诵并自行比较。"]
        : ["不暂停、不查词，完整听完学习单元。", "仅显示中文；译文缺失时默认等待。", "仅显示英文，逐句理解与学习。", "每句听完后跟读，手动确认，默认10遍。", "关闭字幕，听完整个单元并大声复诵，共97遍。"]
    }
}

struct LocalProgress: Codable, Equatable {
    var track: LearningTrack = .seven
    var step = 0
    var sentence = 0
    var sevenLaps = 0
    var drillLaps: [String: Int] = [:]
    var blindRounds = 0
    var lastPosition: Double = 0
    var updatedAt = Date()
}

enum TrainingPolicy {
    static let sevenTargets = [1, 2, 1, 0, 3, 0, 0]
    static let sevenSubtitles = [false, false, true, true, false, true, true]
    static let drillTarget = 10
    static let drillTargetOptions = [10, 20, 30, 40]
    static let blindTarget = 97

    static func sevenAutomatic(track: LearningTrack, step: Int) -> Bool {
        track == .seven && [0, 1, 2, 4].contains(step)
    }
    static func sevenTarget(step: Int) -> Int {
        sevenTargets.indices.contains(step) ? sevenTargets[step] : 0
    }
    static func creditSevenLap(track: LearningTrack, step: Int, completedFullPass: Bool) -> Bool {
        sevenAutomatic(track: track, step: step) && completedFullPass
    }
    static func hundredRequiresFullPass(step: Int) -> Bool { [0, 1, 2, 4].contains(step) }
    static func subtitleVisible(track: LearningTrack, step: Int, reveal: Bool) -> Bool {
        if reveal { return true }
        if track == .seven { return sevenSubtitles.indices.contains(step) ? sevenSubtitles[step] : false }
        return [1, 2, 3].contains(step)
    }
    static func englishAllowed(track: LearningTrack, step: Int, reveal: Bool) -> Bool {
        guard subtitleVisible(track: track, step: step, reveal: reveal) else { return false }
        return !(track == .hundred && step == 1)
    }
}

enum OfflineAvailability: Equatable {
    case textOnly
    case ready
    case stale(offlineVersion: Int)
    case notDownloaded

    var isUsable: Bool {
        switch self {
        case .textOnly, .ready, .stale: return true
        case .notDownloaded: return false
        }
    }
    var offlineVersion: Int? {
        if case let .stale(version) = self { return version }
        return nil
    }
}

enum DownloadPhase: Equatable {
    case downloading(Double)
    case verifying
    case failed(String)
}

struct SavedExpression: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case word, phrase, sentence
        var id: String { rawValue }
        var title: String {
            switch self {
            case .word: return "单词"
            case .phrase: return "短语"
            case .sentence: return "句子"
            }
        }
    }
    let id: UUID
    let kind: Kind
    let text: String
    let translation: String?
    let sourceTitle: String?
    let createdAt: Date
    var updatedAt: Date

    var normalizedKey: String {
        "\(kind.rawValue)|\(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    init(id: UUID = UUID(), kind: Kind, text: String, translation: String? = nil,
         sourceTitle: String? = nil, createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id; self.kind = kind; self.text = text
        self.translation = translation; self.sourceTitle = sourceTitle
        self.createdAt = createdAt; self.updatedAt = updatedAt ?? createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, text, translation, sourceTitle, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        text = try c.decode(String.self, forKey: .text)
        translation = try c.decodeIfPresent(String.self, forKey: .translation)
        sourceTitle = try c.decodeIfPresent(String.self, forKey: .sourceTitle)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }

    static func decodeItems(_ data: Data?) -> [SavedExpression] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([SavedExpression].self, from: data)) ?? []
    }
    static func migrateLegacy(_ text: String) -> [SavedExpression] {
        var seen = Set<String>()
        return text.split(separator: "\n").compactMap { line in
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, seen.insert(value).inserted else { return nil }
            return SavedExpression(kind: .sentence, text: value)
        }
    }
}

@MainActor final class SavedExpressionStore: ObservableObject {
    @Published private(set) var items: [SavedExpression]
    private(set) var deletedTombstones: [String: Double]
    var onMutation: (() -> Void)?
    private let defaults: UserDefaults
    private let storageKey = "local.savedExpressions.v2"
    private let tombstoneKey = "local.savedExpressions.tombstones.v1"
    private let legacyKey = "local.savedExpressions"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let tData = defaults.data(forKey: tombstoneKey),
           let decoded = try? JSONDecoder().decode([String: Double].self, from: tData) {
            let cutoff = Date().timeIntervalSince1970 - 30 * 86_400
            deletedTombstones = decoded.filter { $0.value >= cutoff }
        } else {
            deletedTombstones = [:]
        }
        if let data = defaults.data(forKey: storageKey) {
            items = SavedExpression.decodeItems(data)
        } else if let legacy = defaults.string(forKey: legacyKey) {
            items = SavedExpression.migrateLegacy(legacy)
            persist()
            defaults.removeObject(forKey: legacyKey)
        } else {
            items = []
        }
    }
    var count: Int { items.count }
    @discardableResult func add(kind: SavedExpression.Kind, text: String,
                                translation: String? = nil, sourceTitle: String? = nil) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        let key = "\(kind.rawValue)|\(value.lowercased())"
        guard !items.contains(where: { $0.normalizedKey == key }) else { return false }
        let now = Date()
        deletedTombstones.removeValue(forKey: key)
        items.append(SavedExpression(kind: kind, text: value, translation: translation, sourceTitle: sourceTitle, createdAt: now, updatedAt: now))
        persist()
        onMutation?()
        return true
    }
    func remove(_ item: SavedExpression) {
        deletedTombstones[item.normalizedKey] = Date().timeIntervalSince1970
        items.removeAll { $0.id == item.id }
        persist()
        onMutation?()
    }
    func applySynced(items mergedItems: [SavedExpression], tombstones mergedTombstones: [String: Double]) {
        let cutoff = Date().timeIntervalSince1970 - 30 * 86_400
        let pruned = mergedTombstones.filter { $0.value >= cutoff }
        if mergedItems != items || pruned != deletedTombstones {
            items = mergedItems
            deletedTombstones = pruned
            persist()
        }
    }
    private func persist() {
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: storageKey) }
        if let tData = try? JSONEncoder().encode(deletedTombstones) { defaults.set(tData, forKey: tombstoneKey) }
    }
}

struct ReviewCard: Identifiable, Hashable {
    let id: String
    let kind: SavedExpression.Kind
    let text: String
    let translation: String?
    let sourceTitle: String?
    let isDemo: Bool

    init(expression: SavedExpression) {
        id = expression.id.uuidString
        kind = expression.kind
        text = expression.text
        translation = expression.translation
        sourceTitle = expression.sourceTitle
        isDemo = false
    }
    init(id: String, kind: SavedExpression.Kind, text: String, translation: String?,
         sourceTitle: String?, isDemo: Bool) {
        self.id = id; self.kind = kind; self.text = text
        self.translation = translation; self.sourceTitle = sourceTitle; self.isDemo = isDemo
    }
    static var demo: [ReviewCard] {
        Material.demo.sentences.map {
            ReviewCard(id: "demo-" + $0.id, kind: .sentence, text: $0.text,
                       translation: $0.translation, sourceTitle: Material.demo.title, isDemo: true)
        }
    }
}

enum ReviewRating { case again, hard, good }

struct ReviewSession {
    private(set) var queue: [ReviewCard]
    private(set) var reviewed = 0
    private(set) var reinserted = 0
    var current: ReviewCard? { queue.first }
    var isFinished: Bool { queue.isEmpty && reviewed > 0 }

    init(cards: [ReviewCard]) { queue = cards }
    mutating func rate(_ rating: ReviewRating) {
        guard !queue.isEmpty else { return }
        let card = queue.removeFirst()
        reviewed += 1
        switch rating {
        case .good:
            break
        case .again, .hard:
            reinserted += 1
            queue.insert(card, at: min(2, queue.count))
        }
    }
}

enum LibraryError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(text) = self { return text }; return nil }
}

enum FileIntegrity {
    static func key(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func verify(_ url: URL, media: Material.Media) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard Int64(size) == media.bytes, media.bytes > 0 else {
            throw LibraryError.message("下载长度不匹配，文件未加入离线库。请重试。")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: 1_048_576), !block.isEmpty { hash.update(data: block) }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual.caseInsensitiveCompare(media.sha256) == .orderedSame else {
            throw LibraryError.message("文件校验失败，未保留下载。请重新获取资料。")
        }
    }
}

struct DailyTrendPoint: Identifiable, Equatable {
    let id: String
    let label: String
    let seconds: Int
    let isToday: Bool
}

struct LocalStudyStats: Codable, Equatable {
    var dailySeconds: [String: Int] = [:]
    var dailySentences: [String: Int] = [:]
    var completedCourseIds: [String] = []

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let shortWeekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "E"
        return f
    }()

    static func dayKey(_ date: Date = Date()) -> String {
        dayFormatter.string(from: date)
    }

    var todaySeconds: Int { dailySeconds[Self.dayKey()] ?? 0 }
    var todaySentences: Int { dailySentences[Self.dayKey()] ?? 0 }
    var completedCoursesCount: Int { completedCourseIds.count }

    func last7Days() -> [DailyTrendPoint] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<7).reversed().compactMap { offset -> DailyTrendPoint? in
            guard let date = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let key = Self.dayKey(date)
            let label = offset == 0 ? "今" : Self.shortWeekdayFormatter.string(from: date).replacingOccurrences(of: "周", with: "")
            return DailyTrendPoint(id: key, label: label, seconds: dailySeconds[key] ?? 0, isToday: offset == 0)
        }
    }

    var streakDays: Int {
        let cal = Calendar.current
        var streak = 0
        var cursor = cal.startOfDay(for: Date())
        let todayKey = Self.dayKey(cursor)
        let hasToday = (dailySeconds[todayKey] ?? 0) > 0 || (dailySentences[todayKey] ?? 0) > 0
        if !hasToday {
            guard let yesterday = cal.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }
        while true {
            let key = Self.dayKey(cursor)
            if (dailySeconds[key] ?? 0) > 0 || (dailySentences[key] ?? 0) > 0 {
                streak += 1
                guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
                cursor = prev
            } else {
                break
            }
        }
        return streak
    }
}
