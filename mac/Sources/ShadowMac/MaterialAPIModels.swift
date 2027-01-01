import Foundation
import ShadowCore

/// 本地 Whisper 运行时与模型状态。
struct WhisperModelInfo: Codable, Equatable {
    var runtimeReady: Bool = false
    var modelReady: Bool = false
    var modelName: String = "faster-whisper-medium"

    enum CodingKeys: String, CodingKey { case runtimeReady, modelReady, modelName }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        runtimeReady = (try? c.decode(Bool.self, forKey: .runtimeReady)) ?? false
        modelReady = (try? c.decode(Bool.self, forKey: .modelReady)) ?? false
        modelName = (try? c.decode(String.self, forKey: .modelName)) ?? "faster-whisper-medium"
    }
    init(runtimeReady: Bool = false, modelReady: Bool = false, modelName: String = "parakeet-tdt-0.6b-v3") {
        self.runtimeReady = runtimeReady; self.modelReady = modelReady; self.modelName = modelName
    }
}

struct MaterialEngineOption: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var subtitle: String
    var localOnly: Bool

    enum CodingKeys: String, CodingKey { case id, title, subtitle, localOnly }
    init(id: String, title: String, subtitle: String, localOnly: Bool) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.localOnly = localOnly
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? id
        subtitle = (try? c.decode(String.self, forKey: .subtitle)) ?? ""
        localOnly = (try? c.decode(Bool.self, forKey: .localOnly)) ?? false
    }
}

struct MaterialModelsInfo: Codable {
    var ok: Bool
    var version: String
    var localEngine: Bool
    var ollamaModels: [String]
    var whisper: WhisperModelInfo
    var llm: LLMStatusInfo?
    var engines: [MaterialEngineOption]

    enum CodingKeys: String, CodingKey { case ok, version, localEngine, ollamaModels, whisper, llm, engines }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? false
        version = (try? c.decode(String.self, forKey: .version)) ?? ""
        localEngine = (try? c.decode(Bool.self, forKey: .localEngine)) ?? false
        ollamaModels = (try? c.decode([String].self, forKey: .ollamaModels)) ?? []
        whisper = (try? c.decode(WhisperModelInfo.self, forKey: .whisper)) ?? WhisperModelInfo()
        llm = try? c.decodeIfPresent(LLMStatusInfo.self, forKey: .llm)
        engines = (try? c.decode([MaterialEngineOption].self, forKey: .engines)) ?? []
    }
    init(ok: Bool, version: String, localEngine: Bool, ollamaModels: [String], whisper: WhisperModelInfo, llm: LLMStatusInfo?, engines: [MaterialEngineOption]) {
        self.ok = ok; self.version = version; self.localEngine = localEngine; self.ollamaModels = ollamaModels
        self.whisper = whisper; self.llm = llm; self.engines = engines
    }
}

struct MaterialStep: Codable, Equatable {
    var name: String
    var status: String
    var detail: String

    enum CodingKeys: String, CodingKey { case name, status, detail }
    init(name: String, status: String, detail: String) {
        self.name = name; self.status = status; self.detail = detail
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        status = (try? c.decode(String.self, forKey: .status)) ?? ""
        detail = (try? c.decode(String.self, forKey: .detail)) ?? ""
    }
}

struct MaterialJobStats: Codable, Equatable {
    var sections: Int = 0
    var sentences: Int = 0
    var zhDone: Int = 0
    var zhTotal: Int = 0
    var shortBelow1_15s: Int = 0
    var aiLessons: Int = 0
    var serverAudioMB: Double = 0

    enum CodingKeys: String, CodingKey { case sections, sentences, zhDone, zhTotal, shortBelow1_15s, aiLessons, serverAudioMB }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sections = (try? c.decode(Int.self, forKey: .sections)) ?? 0
        sentences = (try? c.decode(Int.self, forKey: .sentences)) ?? 0
        zhDone = (try? c.decode(Int.self, forKey: .zhDone)) ?? 0
        zhTotal = (try? c.decode(Int.self, forKey: .zhTotal)) ?? 0
        shortBelow1_15s = (try? c.decode(Int.self, forKey: .shortBelow1_15s)) ?? 0
        aiLessons = (try? c.decode(Int.self, forKey: .aiLessons)) ?? 0
        serverAudioMB = (try? c.decode(Double.self, forKey: .serverAudioMB)) ?? Double((try? c.decode(Int.self, forKey: .serverAudioMB)) ?? 0)
    }
    init() {}
}

struct MaterialJob: Codable, Equatable {
    var jobId: String
    var kind: String
    var videoId: String
    var status: String
    var stage: String
    var progress: Double
    var message: String
    var steps: [MaterialStep]
    var stats: MaterialJobStats
    var cachedLocal: Bool
    var cachedServer: Bool
    var pushedRemote: String
    var resultVideo: Video?

    enum CodingKeys: String, CodingKey {
        case jobId, kind, videoId, status, stage, progress, message, steps, stats, cachedLocal, cachedServer, pushedRemote, resultVideo
    }

    var isRunning: Bool { status == "running" }
    var isDone: Bool { status == "done" }

    init(jobId: String, kind: String, videoId: String, status: String, stage: String, progress: Double, message: String, steps: [MaterialStep], stats: MaterialJobStats, cachedLocal: Bool, cachedServer: Bool, pushedRemote: String, resultVideo: Video?) {
        self.jobId = jobId
        self.kind = kind
        self.videoId = videoId
        self.status = status
        self.stage = stage
        self.progress = progress
        self.message = message
        self.steps = steps
        self.stats = stats
        self.cachedLocal = cachedLocal
        self.cachedServer = cachedServer
        self.pushedRemote = pushedRemote
        self.resultVideo = resultVideo
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobId = (try? c.decode(String.self, forKey: .jobId)) ?? ""
        kind = (try? c.decode(String.self, forKey: .kind)) ?? ""
        videoId = (try? c.decode(String.self, forKey: .videoId)) ?? ""
        status = (try? c.decode(String.self, forKey: .status)) ?? ""
        stage = (try? c.decode(String.self, forKey: .stage)) ?? ""
        progress = (try? c.decode(Double.self, forKey: .progress)) ?? 0
        message = (try? c.decode(String.self, forKey: .message)) ?? ""
        steps = (try? c.decode([MaterialStep].self, forKey: .steps)) ?? []
        stats = (try? c.decode(MaterialJobStats.self, forKey: .stats)) ?? MaterialJobStats()
        cachedLocal = (try? c.decode(Bool.self, forKey: .cachedLocal)) ?? false
        cachedServer = (try? c.decode(Bool.self, forKey: .cachedServer)) ?? false
        pushedRemote = (try? c.decode(String.self, forKey: .pushedRemote)) ?? ""
        resultVideo = try? c.decodeIfPresent(Video.self, forKey: .resultVideo)
    }

    static func == (lhs: MaterialJob, rhs: MaterialJob) -> Bool {
        lhs.jobId == rhs.jobId && lhs.status == rhs.status && lhs.progress == rhs.progress
            && lhs.message == rhs.message && lhs.stage == rhs.stage && lhs.steps == rhs.steps
    }
}

struct CourseCacheStatus: Codable, Equatable {
    var id: String
    var serverAudioCached: Bool
    var serverAudioMB: Double
    var zhDone: Int
    var zhTotal: Int
    var overrideCached: Bool
    var aiLessonsCount: Int
    var localEngine: Bool

    enum CodingKeys: String, CodingKey {
        case id, serverAudioCached, serverAudioMB, zhDone, zhTotal, overrideCached, aiLessonsCount, localEngine
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        serverAudioCached = (try? c.decode(Bool.self, forKey: .serverAudioCached)) ?? false
        serverAudioMB = (try? c.decode(Double.self, forKey: .serverAudioMB)) ?? 0
        zhDone = (try? c.decode(Int.self, forKey: .zhDone)) ?? 0
        zhTotal = (try? c.decode(Int.self, forKey: .zhTotal)) ?? 0
        overrideCached = (try? c.decode(Bool.self, forKey: .overrideCached)) ?? false
        aiLessonsCount = (try? c.decode(Int.self, forKey: .aiLessonsCount)) ?? 0
        localEngine = (try? c.decode(Bool.self, forKey: .localEngine)) ?? false
    }

    init(id: String = "", serverAudioCached: Bool = false, serverAudioMB: Double = 0,
         zhDone: Int = 0, zhTotal: Int = 0, overrideCached: Bool = false,
         aiLessonsCount: Int = 0, localEngine: Bool = false) {
        self.id = id; self.serverAudioCached = serverAudioCached; self.serverAudioMB = serverAudioMB
        self.zhDone = zhDone; self.zhTotal = zhTotal; self.overrideCached = overrideCached
        self.aiLessonsCount = aiLessonsCount; self.localEngine = localEngine
    }
}

/// AI 精讲卡（服务端 course_overrides 里的 aiLessons 字段镜像；Video 自定义解码忽略额外字段，需单独拉或本地解析）。
/// 为简化且立即在目录页可见，这里用独立轻量请求或从原始 JSON 提取（见 APIClient.fetchAILessons）。
struct AILessonCard: Codable, Equatable, Identifiable {
    var startMs: Int
    var endMs: Int
    var english: String
    var zh: String
    var grammar: String
    var sound: String
    var tip: String
    var keyPhrases: [String]
    var model: String

    var id: Int { startMs }

    enum CodingKeys: String, CodingKey { case startMs, endMs, english, zh, grammar, sound, tip, keyPhrases, model }
    init(startMs: Int, endMs: Int, english: String, zh: String = "", grammar: String = "",
         sound: String = "", tip: String = "", keyPhrases: [String] = [], model: String = "") {
        self.startMs = startMs; self.endMs = endMs; self.english = english; self.zh = zh
        self.grammar = grammar; self.sound = sound; self.tip = tip
        self.keyPhrases = keyPhrases; self.model = model
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startMs = (try? c.decode(Int.self, forKey: .startMs)) ?? 0
        endMs = (try? c.decode(Int.self, forKey: .endMs)) ?? 0
        english = (try? c.decode(String.self, forKey: .english)) ?? ""
        zh = (try? c.decode(String.self, forKey: .zh)) ?? ""
        grammar = (try? c.decode(String.self, forKey: .grammar)) ?? ""
        sound = (try? c.decode(String.self, forKey: .sound)) ?? ""
        tip = (try? c.decode(String.self, forKey: .tip)) ?? ""
        keyPhrases = (try? c.decode([String].self, forKey: .keyPhrases)) ?? []
        model = (try? c.decode(String.self, forKey: .model)) ?? ""
    }
}
