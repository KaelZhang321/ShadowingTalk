import Foundation

// MARK: - 语料领域模型（与 server/app.py /api/catalog、/api/video/<id> 字段对齐）

public struct WordItem: Codable, Equatable {
    public var w: String
    public var t: Int  // 相对句首毫秒
    public var e: Int? // 可选：相对句首的词尾毫秒（由高精度 ASR / 强制对齐器提供，兼容历史语料）

    public init(w: String, t: Int, e: Int? = nil) {
        self.w = w
        self.t = t
        self.e = e
    }

    enum CodingKeys: String, CodingKey { case w, t, e }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        w = (try? c.decode(String.self, forKey: .w)) ?? ""
        t = (try? c.decode(Int.self, forKey: .t)) ?? 0
        e = try? c.decodeIfPresent(Int.self, forKey: .e)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(w, forKey: .w)
        try c.encode(t, forKey: .t)
        if let e { try c.encode(e, forKey: .e) }
    }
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

public struct EnrichmentStatus: Codable, Equatable {
    public var state: String // ready_full / enriching / paused / needs_ai / failed
    public var zhDone: Int
    public var zhTotal: Int
    public var lessonsDone: Int
    public var lessonsTotal: Int
    public var mindMapReady: Bool
    public var currentSection: Int
    public var rangeStartSection: Int
    public var rangeEndSection: Int
    public var lastError: String
    public var running: Bool
    public var updatedAt: Int

    public init(state: String = "", zhDone: Int = 0, zhTotal: Int = 0,
                lessonsDone: Int = 0, lessonsTotal: Int = 0,
                mindMapReady: Bool = false, currentSection: Int = 0,
                rangeStartSection: Int = 0, rangeEndSection: Int = 0,
                lastError: String = "", running: Bool = false, updatedAt: Int = 0) {
        self.state = state; self.zhDone = zhDone; self.zhTotal = zhTotal
        self.lessonsDone = lessonsDone; self.lessonsTotal = lessonsTotal
        self.mindMapReady = mindMapReady; self.currentSection = currentSection
        self.rangeStartSection = rangeStartSection; self.rangeEndSection = rangeEndSection
        self.lastError = lastError; self.running = running; self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case state, zhDone, zhTotal, lessonsDone, lessonsTotal, mindMapReady, currentSection
        case rangeStartSection, rangeEndSection, lastError, running, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = (try? c.decode(String.self, forKey: .state)) ?? ""
        zhDone = (try? c.decode(Int.self, forKey: .zhDone)) ?? 0
        zhTotal = (try? c.decode(Int.self, forKey: .zhTotal)) ?? 0
        lessonsDone = (try? c.decode(Int.self, forKey: .lessonsDone)) ?? 0
        lessonsTotal = (try? c.decode(Int.self, forKey: .lessonsTotal)) ?? 0
        mindMapReady = (try? c.decode(Bool.self, forKey: .mindMapReady)) ?? false
        currentSection = (try? c.decode(Int.self, forKey: .currentSection)) ?? 0
        rangeStartSection = (try? c.decode(Int.self, forKey: .rangeStartSection)) ?? 0
        rangeEndSection = (try? c.decode(Int.self, forKey: .rangeEndSection)) ?? 0
        lastError = (try? c.decode(String.self, forKey: .lastError)) ?? ""
        running = (try? c.decode(Bool.self, forKey: .running)) ?? false
        updatedAt = (try? c.decode(Int.self, forKey: .updatedAt)) ?? 0
    }

    public var isComplete: Bool { state == "ready_full" }
    public var isEnriching: Bool { state == "enriching" || running }
    public var needsAI: Bool { state == "needs_ai" }
    public var isPaused: Bool { state == "paused" }
    public var isFailed: Bool { state == "failed" }
    public var hasActiveRange: Bool { rangeStartSection > 0 && rangeEndSection >= rangeStartSection }
    public var rangeLabel: String { hasActiveRange ? "\(rangeStartSection)-\(rangeEndSection) 节" : "全部小节" }

    public var progressFraction: Double {
        let denom = max(1, zhTotal + lessonsTotal)
        return min(1.0, max(0.0, Double(zhDone + lessonsDone) / Double(denom)))
    }

    public var summaryLabel: String {
        switch state {
        case "ready_full": return "全部学习内容已就绪"
        case "enriching":
            let pct = Int((progressFraction * 100).rounded())
            if hasActiveRange {
                return currentSection > 0
                    ? "分段补齐 \(rangeStartSection)-\(rangeEndSection) 节（当前第 \(currentSection) 节）· 全课 \(pct)%"
                    : "分段补齐 \(rangeStartSection)-\(rangeEndSection) 节中 · 全课 \(pct)%"
            }
            return currentSection > 0 ? "后台补齐第 \(currentSection) 节中 · \(pct)%" : "后台补齐中 · \(pct)%"
        case "paused":
            if hasActiveRange {
                return "第 \(rangeStartSection)-\(rangeEndSection) 节已完成/暂停（全课精讲 \(lessonsDone)/\(lessonsTotal)）"
            }
            return "后台补齐已暂停（精讲 \(lessonsDone)/\(lessonsTotal)）"
        case "needs_ai": return "待配置 AI 后补齐翻译与语法"
        case "failed": return "部分精讲生成中断，可点击重试"
        default: return ""
        }
    }
}

/// 本地视频基于 MD5 的云端学习内容同步状态（仅同步 MD5、英中字幕、提取音频 .m4a、AI 精讲卡与思维导图，绝不上传原视频）。
public struct CloudSyncStatus: Codable, Equatable, Sendable {
    public var state: String // synced / syncing / outdated / failed / not_synced
    public var stageMessage: String
    public var lastSyncedAt: Int
    public var syncedSentences: Int
    public var syncedZhDone: Int
    public var syncedLessonsDone: Int
    public var hasAudio: Bool
    public var audioSizeBytes: Int64
    public var hasMindMap: Bool
    public var lastError: String
    public var serverBase: String

    public init(state: String = "not_synced", stageMessage: String = "",
                lastSyncedAt: Int = 0, syncedSentences: Int = 0,
                syncedZhDone: Int = 0, syncedLessonsDone: Int = 0,
                hasAudio: Bool = false, audioSizeBytes: Int64 = 0,
                hasMindMap: Bool = false, lastError: String = "",
                serverBase: String = "") {
        self.state = state; self.stageMessage = stageMessage
        self.lastSyncedAt = lastSyncedAt; self.syncedSentences = syncedSentences
        self.syncedZhDone = syncedZhDone; self.syncedLessonsDone = syncedLessonsDone
        self.hasAudio = hasAudio; self.audioSizeBytes = audioSizeBytes
        self.hasMindMap = hasMindMap; self.lastError = lastError
        self.serverBase = serverBase
    }

    enum CodingKeys: String, CodingKey {
        case state, stageMessage, lastSyncedAt, syncedSentences, syncedZhDone, syncedLessonsDone
        case hasAudio, audioSizeBytes, hasMindMap, lastError, serverBase
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = (try? c.decode(String.self, forKey: .state)) ?? "not_synced"
        stageMessage = (try? c.decode(String.self, forKey: .stageMessage)) ?? ""
        lastSyncedAt = (try? c.decode(Int.self, forKey: .lastSyncedAt)) ?? 0
        syncedSentences = (try? c.decode(Int.self, forKey: .syncedSentences)) ?? 0
        syncedZhDone = (try? c.decode(Int.self, forKey: .syncedZhDone)) ?? 0
        syncedLessonsDone = (try? c.decode(Int.self, forKey: .syncedLessonsDone)) ?? 0
        hasAudio = (try? c.decode(Bool.self, forKey: .hasAudio)) ?? false
        audioSizeBytes = (try? c.decode(Int64.self, forKey: .audioSizeBytes)) ?? 0
        hasMindMap = (try? c.decode(Bool.self, forKey: .hasMindMap)) ?? false
        lastError = (try? c.decode(String.self, forKey: .lastError)) ?? ""
        serverBase = (try? c.decode(String.self, forKey: .serverBase)) ?? ""
    }

    public var isSynced: Bool { state == "synced" }
    public var isSyncing: Bool { state == "syncing" }
    public var isOutdated: Bool { state == "outdated" }
    public var isFailed: Bool { state == "failed" }

    public var shortBadgeLabel: String {
        switch state {
        case "synced": return "云端已同步"
        case "syncing": return "云端同步中…"
        case "outdated": return "有更新待同步"
        case "failed": return "云端同步失败"
        default: return "未同步到云端"
        }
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
    public var sourceType: String
    public var localVideoPath: String
    public var videoMime: String
    public var videoCodec: String
    public var videoWidth: Int
    public var videoHeight: Int
    public var fileSizeBytes: Int64
    public var mediaHash: String
    public var videoMd5: String
    public var audioTrackID: Int
    public var enrichmentStatus: EnrichmentStatus?
    public var cloudSyncStatus: CloudSyncStatus?

    public init(id: String, videoId: String, title: String, titleFull: String, speaker: String,
                channel: String, duration: String, durationSec: Int, viewsLabel: String, uploadDate: String,
                category: String, level: String, wpm: Int, topic: String, topics: [String], thumbnail: String,
                captionsKind: String, levelBasis: String, totalSentences: Int, totalSections: Int,
                audioSource: String, audioPlayable: Bool, sections: [CourseSection], restSections: [CourseSection],
                customUrl: String = "", captionVersion: Int = 0, chapters: [CourseChapter] = [], noOriginalVideo: Bool = false,
                sourceType: String = "", localVideoPath: String = "", videoMime: String = "",
                videoCodec: String = "", videoWidth: Int = 0, videoHeight: Int = 0,
                fileSizeBytes: Int64 = 0, mediaHash: String = "", videoMd5: String = "", audioTrackID: Int = 0,
                enrichmentStatus: EnrichmentStatus? = nil, cloudSyncStatus: CloudSyncStatus? = nil) {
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
        self.sourceType = sourceType; self.localVideoPath = localVideoPath; self.videoMime = videoMime
        self.videoCodec = videoCodec; self.videoWidth = videoWidth; self.videoHeight = videoHeight
        self.fileSizeBytes = fileSizeBytes; self.mediaHash = mediaHash; self.videoMd5 = videoMd5
        self.audioTrackID = audioTrackID; self.enrichmentStatus = enrichmentStatus; self.cloudSyncStatus = cloudSyncStatus
    }

    enum CodingKeys: String, CodingKey {
        case id, videoId, title, titleFull, speaker, channel, duration, durationSec, viewsLabel, uploadDate
        case category, level, wpm, topic, topics, thumbnail, captionsKind, levelBasis
        case totalSentences, totalSections, audioSource, audioPlayable, sections, restSections
        case customUrl, captionVersion, chapters, noOriginalVideo
        case sourceType, localVideoPath, videoMime, videoCodec, videoWidth, videoHeight
        case fileSizeBytes, mediaHash, videoMd5, audioTrackID, enrichmentStatus, cloudSyncStatus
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
        sourceType = (try? c.decode(String.self, forKey: .sourceType)) ?? ""
        localVideoPath = (try? c.decode(String.self, forKey: .localVideoPath)) ?? ""
        videoMime = (try? c.decode(String.self, forKey: .videoMime)) ?? ""
        videoCodec = (try? c.decode(String.self, forKey: .videoCodec)) ?? ""
        videoWidth = (try? c.decode(Int.self, forKey: .videoWidth)) ?? 0
        videoHeight = (try? c.decode(Int.self, forKey: .videoHeight)) ?? 0
        fileSizeBytes = (try? c.decode(Int64.self, forKey: .fileSizeBytes)) ?? 0
        mediaHash = (try? c.decode(String.self, forKey: .mediaHash)) ?? ""
        videoMd5 = (try? c.decode(String.self, forKey: .videoMd5)) ?? ""
        audioTrackID = (try? c.decode(Int.self, forKey: .audioTrackID)) ?? 0
        enrichmentStatus = try? c.decode(EnrichmentStatus.self, forKey: .enrichmentStatus)
        cloudSyncStatus = try? c.decode(CloudSyncStatus.self, forKey: .cloudSyncStatus)
    }

    public var isLocalVideo: Bool { sourceType == "local_video" || !localVideoPath.isEmpty }
    public var isCustomImport: Bool { id.hasPrefix("imp_") || !customUrl.isEmpty || isLocalVideo }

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
    public init(source: String, videoCount: Int, totalSentences: Int, totalDurationSec: Int,
                totalPreviewSentences: Int, audioPlayableCount: Int) {
        self.source = source; self.videoCount = videoCount; self.totalSentences = totalSentences
        self.totalDurationSec = totalDurationSec; self.totalPreviewSentences = totalPreviewSentences
        self.audioPlayableCount = audioPlayableCount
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
    public init(meta: CatalogMeta, videos: [Video]) { self.meta = meta; self.videos = videos }
}

public struct HealthInfo: Codable {
    public struct LLM: Codable {
        public var configured: Bool
        public var model: String
        public init(configured: Bool, model: String) { self.configured = configured; self.model = model }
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

    public init(videoId: String, url: String, proxy: String, source: String? = nil, audioPlayable: Bool? = true) {
        self.videoId = videoId; self.url = url; self.proxy = proxy
        self.source = source; self.audioPlayable = audioPlayable
    }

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
