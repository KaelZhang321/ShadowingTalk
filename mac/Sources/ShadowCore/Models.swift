import Foundation

// MARK: - 语料领域模型（与 server/app.py /api/catalog、/api/video/<id> 字段对齐）

public struct WordItem: Codable, Equatable {
    public var w: String
    public var t: Int // 相对句首毫秒

    public init(w: String, t: Int) { self.w = w; self.t = t }
}

public struct ChangeItem: Codable, Equatable {
    public var type: String
    public var from: String
    public var to: String
    public var hint: String

    public init(type: String, from: String, to: String, hint: String) {
        self.type = type; self.from = from; self.to = to; self.hint = hint
    }

    enum CodingKeys: String, CodingKey { case type, from, to, hint }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? ""
        from = (try? c.decode(String.self, forKey: .from)) ?? ""
        to = (try? c.decode(String.self, forKey: .to)) ?? ""
        hint = (try? c.decode(String.self, forKey: .hint)) ?? ""
    }
}

public struct Sentence: Codable, Equatable, Identifiable {
    public var id: String { "\(startMs)-\(endMs)" }
    public var text: String
    public var startMs: Int
    public var endMs: Int
    public var durMs: Int
    public var words: [WordItem]
    public var changes: [ChangeItem]
    public var chunks: [String]
    public var zh: String

    public init(text: String, startMs: Int, endMs: Int, durMs: Int,
                words: [WordItem], changes: [ChangeItem], chunks: [String], zh: String = "") {
        self.text = text; self.startMs = startMs; self.endMs = endMs
        self.durMs = durMs; self.words = words; self.changes = changes; self.chunks = chunks
        self.zh = zh
    }

    enum CodingKeys: String, CodingKey { case text, startMs, endMs, durMs, words, changes, chunks, zh }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        startMs = (try? c.decode(Int.self, forKey: .startMs)) ?? 0
        endMs = (try? c.decode(Int.self, forKey: .endMs)) ?? startMs
        durMs = (try? c.decode(Int.self, forKey: .durMs)) ?? max(0, endMs - startMs)
        words = (try? c.decode([WordItem].self, forKey: .words)) ?? []
        changes = (try? c.decode([ChangeItem].self, forKey: .changes)) ?? []
        chunks = (try? c.decode([String].self, forKey: .chunks)) ?? []
        zh = (try? c.decode(String.self, forKey: .zh)) ?? ""
    }

    /// 返回当前时间（相对句首毫秒）已读到的词下标，未开始为 -1（与 TV Model.Sentence 一致）。
    public func wordIndexAt(elapsedMs: Double) -> Int {
        var hi = -1
        for (i, w) in words.enumerated() {
            if elapsedMs >= Double(w.t) { hi = i } else { break }
        }
        return hi
    }
}

public struct CourseSection: Codable, Identifiable, Equatable {
    public var id: String
    public var n: Int
    public var startMs: Int
    public var endMs: Int
    public var startLabel: String
    public var endLabel: String
    public var durationSec: Double
    public var sentenceCount: Int
    public var wpm: Int
    public var level: String
    public var levelBasis: String
    public var difficulty: String
    public var changes: [String]
    public var sentences: [Sentence]

    public var hasSentences: Bool { !sentences.isEmpty }

    public init(id: String, n: Int, startMs: Int, endMs: Int, startLabel: String, endLabel: String,
                durationSec: Double, sentenceCount: Int, wpm: Int, level: String, levelBasis: String,
                difficulty: String, changes: [String], sentences: [Sentence]) {
        self.id = id; self.n = n; self.startMs = startMs; self.endMs = endMs
        self.startLabel = startLabel; self.endLabel = endLabel; self.durationSec = durationSec
        self.sentenceCount = sentenceCount; self.wpm = wpm; self.level = level
        self.levelBasis = levelBasis; self.difficulty = difficulty
        self.changes = changes; self.sentences = sentences
    }

    enum CodingKeys: String, CodingKey {
        case id, n, startMs, endMs, startLabel, endLabel, durationSec, sentenceCount, wpm, level, levelBasis, difficulty, changes, sentences
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        n = (try? c.decode(Int.self, forKey: .n)) ?? 0
        startMs = (try? c.decode(Int.self, forKey: .startMs)) ?? 0
        endMs = (try? c.decode(Int.self, forKey: .endMs)) ?? 0
        startLabel = (try? c.decode(String.self, forKey: .startLabel)) ?? ""
        endLabel = (try? c.decode(String.self, forKey: .endLabel)) ?? ""
        durationSec = (try? c.decode(Double.self, forKey: .durationSec)) ?? Double(max(0, endMs - startMs)) / 1000
        sentenceCount = (try? c.decode(Int.self, forKey: .sentenceCount)) ?? 0
        wpm = (try? c.decode(Int.self, forKey: .wpm)) ?? 0
        level = (try? c.decode(String.self, forKey: .level)) ?? ""
        levelBasis = (try? c.decode(String.self, forKey: .levelBasis)) ?? ""
        difficulty = (try? c.decode(String.self, forKey: .difficulty)) ?? ""
        changes = (try? c.decode([String].self, forKey: .changes)) ?? []
        sentences = (try? c.decode([Sentence].self, forKey: .sentences)) ?? []
    }
}

public struct Video: Codable, Identifiable, Equatable {
    public var id: String
    public var videoId: String
    public var title: String
    public var titleFull: String
    public var speaker: String
    public var channel: String
    public var duration: String
    public var durationSec: Int
    public var viewsLabel: String
    public var uploadDate: String
    public var category: String
    public var level: String
    public var wpm: Int
    public var topic: String
    public var topics: [String]
    public var thumbnail: String
    public var captionsKind: String
    public var levelBasis: String
    public var totalSentences: Int
    public var totalSections: Int
    public var audioSource: String
    public var audioPlayable: Bool
    public var sections: [CourseSection]
    public var restSections: [CourseSection]
    public var customUrl: String
    public var captionVersion: Int
    public var chapters: [CourseChapter]
    public var noOriginalVideo: Bool

    public init(id: String, videoId: String, title: String, titleFull: String, speaker: String,
                channel: String, duration: String, durationSec: Int, viewsLabel: String, uploadDate: String,
                category: String, level: String, wpm: Int, topic: String, topics: [String], thumbnail: String,
                captionsKind: String, levelBasis: String, totalSentences: Int, totalSections: Int,
                audioSource: String, audioPlayable: Bool, sections: [CourseSection], restSections: [CourseSection],
                customUrl: String = "", captionVersion: Int = 0, chapters: [CourseChapter] = [], noOriginalVideo: Bool = false) {
        self.id = id; self.videoId = videoId; self.title = title; self.titleFull = titleFull
        self.speaker = speaker; self.channel = channel; self.duration = duration; self.durationSec = durationSec
        self.viewsLabel = viewsLabel; self.uploadDate = uploadDate; self.category = category
        self.level = level; self.wpm = wpm; self.topic = topic; self.topics = topics
        self.thumbnail = thumbnail; self.captionsKind = captionsKind; self.levelBasis = levelBasis
        self.totalSentences = totalSentences; self.totalSections = totalSections
        self.audioSource = audioSource; self.audioPlayable = audioPlayable
        self.sections = sections; self.restSections = restSections
        self.customUrl = customUrl; self.captionVersion = captionVersion; self.chapters = chapters
        self.noOriginalVideo = noOriginalVideo
    }

    enum CodingKeys: String, CodingKey {
        case id, videoId, title, titleFull, speaker, channel, duration, durationSec, viewsLabel, uploadDate
        case category, level, wpm, topic, topics, thumbnail, captionsKind, levelBasis
        case totalSentences, totalSections, audioSource, audioPlayable, sections, restSections
        case customUrl, captionVersion, chapters, noOriginalVideo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? (try? c.decode(String.self, forKey: .videoId)) ?? ""
        videoId = (try? c.decode(String.self, forKey: .videoId)) ?? id
        title = (try? c.decode(String.self, forKey: .title)) ?? id
        titleFull = (try? c.decode(String.self, forKey: .titleFull)) ?? title
        speaker = (try? c.decode(String.self, forKey: .speaker)) ?? ""
        channel = (try? c.decode(String.self, forKey: .channel)) ?? ""
        duration = (try? c.decode(String.self, forKey: .duration)) ?? ""
        durationSec = (try? c.decode(Int.self, forKey: .durationSec)) ?? 0
        viewsLabel = (try? c.decode(String.self, forKey: .viewsLabel)) ?? ""
        uploadDate = (try? c.decode(String.self, forKey: .uploadDate)) ?? ""
        category = (try? c.decode(String.self, forKey: .category)) ?? ""
        level = (try? c.decode(String.self, forKey: .level)) ?? ""
        wpm = (try? c.decode(Int.self, forKey: .wpm)) ?? 0
        topic = (try? c.decode(String.self, forKey: .topic)) ?? ""
        topics = (try? c.decode([String].self, forKey: .topics)) ?? []
        thumbnail = (try? c.decode(String.self, forKey: .thumbnail)) ?? ""
        captionsKind = (try? c.decode(String.self, forKey: .captionsKind)) ?? ""
        levelBasis = (try? c.decode(String.self, forKey: .levelBasis)) ?? ""
        totalSentences = (try? c.decode(Int.self, forKey: .totalSentences)) ?? 0
        totalSections = (try? c.decode(Int.self, forKey: .totalSections)) ?? 0
        audioSource = (try? c.decode(String.self, forKey: .audioSource)) ?? "youtube"
        audioPlayable = (try? c.decode(Bool.self, forKey: .audioPlayable)) ?? false
        sections = (try? c.decode([CourseSection].self, forKey: .sections)) ?? []
        // restSections 在原始数据里可能没有 id/changes 字段，由同一 CourseSection 解码器兜底
        restSections = (try? c.decode([CourseSection].self, forKey: .restSections)) ?? []
        customUrl = (try? c.decode(String.self, forKey: .customUrl)) ?? ""
        captionVersion = (try? c.decode(Int.self, forKey: .captionVersion)) ?? 0
        chapters = (try? c.decode([CourseChapter].self, forKey: .chapters)) ?? []
        noOriginalVideo = (try? c.decode(Bool.self, forKey: .noOriginalVideo)) ?? (audioSource == "tts")
    }

    public var isCustomImport: Bool { id.hasPrefix("imp_") || !customUrl.isEmpty }

    public var previewSentenceTotal: Int { sections.reduce(0) { $0 + $1.sentences.count } }
}

public struct CatalogMeta: Codable {
    public var source: String
    public var videoCount: Int
    public var totalSentences: Int
    public var totalDurationSec: Int
    public var totalPreviewSentences: Int
    public var audioPlayableCount: Int

    enum CodingKeys: String, CodingKey {
        case source, videoCount, totalSentences, totalDurationSec, totalPreviewSentences, audioPlayableCount
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = (try? c.decode(String.self, forKey: .source)) ?? ""
        videoCount = (try? c.decode(Int.self, forKey: .videoCount)) ?? 0
        totalSentences = (try? c.decode(Int.self, forKey: .totalSentences)) ?? 0
        totalDurationSec = (try? c.decode(Int.self, forKey: .totalDurationSec)) ?? 0
        totalPreviewSentences = (try? c.decode(Int.self, forKey: .totalPreviewSentences)) ?? 0
        audioPlayableCount = (try? c.decode(Int.self, forKey: .audioPlayableCount)) ?? 0
    }
}

public struct CatalogResponse: Codable {
    public var meta: CatalogMeta
    public var videos: [Video]
}

public struct HealthInfo: Codable {
    public struct LLM: Codable {
        public var configured: Bool
        public var model: String
    }
    public var ok: Bool
    public var version: String
    public var ready: Bool
    public var videosReady: Int
    public var videosTotal: Int
    public var biliMapped: Int
    public var audioPlayableCount: Int
    public var youtubeReachable: Bool
    public var llm: LLM

    enum CodingKeys: String, CodingKey {
        case ok, version, ready, videosReady, videosTotal, biliMapped, audioPlayableCount, youtubeReachable, llm
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? false
        version = (try? c.decode(String.self, forKey: .version)) ?? ""
        ready = (try? c.decode(Bool.self, forKey: .ready)) ?? false
        videosReady = (try? c.decode(Int.self, forKey: .videosReady)) ?? 0
        videosTotal = (try? c.decode(Int.self, forKey: .videosTotal)) ?? 0
        biliMapped = (try? c.decode(Int.self, forKey: .biliMapped)) ?? 0
        audioPlayableCount = (try? c.decode(Int.self, forKey: .audioPlayableCount)) ?? 0
        youtubeReachable = (try? c.decode(Bool.self, forKey: .youtubeReachable)) ?? false
        llm = (try? c.decode(LLM.self, forKey: .llm)) ?? LLM(configured: false, model: "")
    }

    public init(ok: Bool, version: String, ready: Bool, videosReady: Int, videosTotal: Int,
                biliMapped: Int, audioPlayableCount: Int, youtubeReachable: Bool, llm: LLM) {
        self.ok = ok; self.version = version; self.ready = ready
        self.videosReady = videosReady; self.videosTotal = videosTotal
        self.biliMapped = biliMapped; self.audioPlayableCount = audioPlayableCount
        self.youtubeReachable = youtubeReachable; self.llm = llm
    }
}

public struct StreamInfo: Codable {
    public var videoId: String
    public var url: String
    public var proxy: String
    public var source: String?
    public var audioPlayable: Bool?

    public var resolvedURLPath: String { proxy.isEmpty ? url : proxy }
}

public struct AIResponse: Codable {
    public var ok: Bool
    public var source: String?
    public var model: String?
    public var text: String?
    public var error: String?
    public var detail: String?

    public init(ok: Bool, source: String? = nil, model: String? = nil, text: String? = nil, error: String? = nil, detail: String? = nil) {
        self.ok = ok; self.source = source; self.model = model; self.text = text; self.error = error; self.detail = detail
    }
}

public enum Fmt {
    public static func fmtMs(_ ms: Int) -> String {
        let s = max(0, ms) / 1000
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    public static func durationText(_ sec: Int) -> String {
        let h = sec / 3600, m = (sec % 3600) / 60, s = sec % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    public static func pad2(_ n: Int) -> String { String(format: "%02d", n) }
}

public enum Dates {
    public static func daysFromCivil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = y0 - (m <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    public static func civilFromDays(_ z0: Int) -> (Int, Int, Int) {
        let z = z0 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        return (y + (m <= 2 ? 1 : 0), m, d)
    }

    public static func ymd(_ days: Int) -> String {
        let (y, m, d) = civilFromDays(days)
        return "\(y)-\(Fmt.pad2(m))-\(Fmt.pad2(d))"
    }

    public static func today() -> Int {
        let cal = Calendar.current
        let c = cal.dateComponents([.year, .month, .day], from: Date())
        return daysFromCivil(c.year ?? 1970, c.month ?? 1, c.day ?? 1)
    }

    public static func weekdayMon0(_ days: Int) -> Int { ((days + 3) % 7 + 7) % 7 }
    public static func mondayOf(_ days: Int) -> Int { days - weekdayMon0(days) }
}
