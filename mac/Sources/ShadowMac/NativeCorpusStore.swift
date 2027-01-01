import Foundation
import ShadowCore

struct BiliMapEntry: Codable, Equatable, Sendable {
    var bvid: String
    var cid: Int64
    var title: String?

    enum CodingKeys: String, CodingKey { case bvid, cid, title }
    init(bvid: String, cid: Int64, title: String? = nil) {
        self.bvid = bvid; self.cid = cid; self.title = title
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bvid = (try? c.decode(String.self, forKey: .bvid)) ?? ""
        if let n = try? c.decode(Int64.self, forKey: .cid) {
            cid = n
        } else if let s = try? c.decode(String.self, forKey: .cid), let n = Int64(s) {
            cid = n
        } else {
            cid = 0
        }
        title = try? c.decode(String.self, forKey: .title)
    }
}

/// 纯 Swift 原生语料库、自定义课程与覆盖库存储（直接读写本机磁盘，零 Python 进程依赖）。
/// 100% 兼容历史 `youtube_corpus.json`、`bili_audio_map.json`、`custom_courses.json` 与 `course_overrides.json`。
actor NativeCorpusStore {
    static let shared = NativeCorpusStore()

    let dataDir: URL
    private var loaded = false
    private var videos: [String: Video] = [:]
    private var videoOrder: [String] = []
    private var customOrder: [String] = []
    private var localMediaPaths: [String: String] = [:]
    private var aiLessonsMap: [String: [AILessonCard]] = [:]
    private var biliMap: [String: BiliMapEntry] = [:]
    private var overrideIds: Set<String> = []
    private var rawCorpusMeta: CatalogMeta?

    init(dataDir customDir: URL? = nil) {
        if let customDir {
            self.dataDir = customDir
        } else if CommandLine.arguments.contains("--selfcheck")
                    || CommandLine.arguments.contains("--ui-snapshot")
                    || CommandLine.arguments.contains("--mode-audit") {
            self.dataDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("parrot_shadow_test_support/local_engine", isDirectory: true)
        } else {
            self.dataDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("ParrotShadowing/local_engine", isDirectory: true)
        }
        let fm = FileManager.default
        for sub in ["media", "subs", "covers", "video", "exports"] {
            try? fm.createDirectory(at: self.dataDir.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    var mediaDir: URL { dataDir.appendingPathComponent("media", isDirectory: true) }
    var coversDir: URL { dataDir.appendingPathComponent("covers", isDirectory: true) }
    var videoCacheDir: URL { dataDir.appendingPathComponent("video", isDirectory: true) }
    var exportsDir: URL { dataDir.appendingPathComponent("exports", isDirectory: true) }

    // MARK: - 引导加载（内置语料 + B站映射 + 自定义课 + 覆盖库）

    func ensureLoaded() {
        if loaded { return }
        loaded = true
        loadBiliMap()
        loadBundledCorpus()
        loadCustomCourses()
        loadCourseOverrides()
    }

    private func resolveDataFile(_ fileName: String) -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("data/\(fileName)"))
            candidates.append(res.appendingPathComponent("local-engine/data/\(fileName)"))
            candidates.append(res.appendingPathComponent(fileName))
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        candidates.append(cwd.appendingPathComponent("data/\(fileName)"))
        candidates.append(cwd.appendingPathComponent("../data/\(fileName)"))
        candidates.append(cwd.appendingPathComponent(".cache/local-engine/engine_out/data/\(fileName)"))
        candidates.append(cwd.appendingPathComponent("mac/.cache/local-engine/engine_out/data/\(fileName)"))
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    private func loadBiliMap() {
        guard let url = resolveDataFile("bili_audio_map.json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: BiliMapEntry].self, from: data) else {
            return
        }
        biliMap = decoded.filter { !$0.value.bvid.isEmpty && $0.value.cid > 0 }
    }

    private func loadBundledCorpus() {
        guard let url = resolveDataFile("youtube_corpus.json"),
              let data = try? Data(contentsOf: url) else {
            return
        }
        struct CorpusFile: Decodable {
            var meta: CatalogMeta?
            var videos: [Video]
        }
        guard let parsed = try? JSONDecoder().decode(CorpusFile.self, from: data) else { return }
        rawCorpusMeta = parsed.meta

        var preferredIds: [String] = []
        if let idURL = resolveDataFile("corpus_ids.json"),
           let idData = try? Data(contentsOf: idURL),
           let ids = try? JSONDecoder().decode([String].self, from: idData) {
            preferredIds = ids
        }

        var byId: [String: Video] = [:]
        var defaultOrder: [String] = []
        for var v in parsed.videos {
            if biliMap[v.id] != nil {
                v.audioSource = "bilibili"
                v.audioPlayable = true
            } else if localMediaFile(for: v.id) != nil {
                v.audioPlayable = true
            }
            byId[v.id] = v
            defaultOrder.append(v.id)
        }

        var ordered: [String] = []
        var seen = Set<String>()
        for id in preferredIds where byId[id] != nil && seen.insert(id).inserted {
            ordered.append(id)
        }
        for id in defaultOrder where seen.insert(id).inserted {
            ordered.append(id)
        }
        videos = byId
        videoOrder = ordered
    }

    private func customCoursesFile() -> URL {
        dataDir.appendingPathComponent("custom_courses.json")
    }

    private func overridesFile() -> URL {
        dataDir.appendingPathComponent("course_overrides.json")
    }

    private func loadCustomCourses() {
        let fp = customCoursesFile()
        guard let data = try? Data(contentsOf: fp),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else {
            return
        }
        let dec = JSONDecoder()
        for it in items {
            guard let vObj = it["video"] as? [String: Any],
                  let vData = try? JSONSerialization.data(withJSONObject: vObj),
                  var v = try? dec.decode(Video.self, from: vData),
                  !v.id.isEmpty else {
                continue
            }
            if let ap = it["audioPath"] as? String, !ap.isEmpty, FileManager.default.fileExists(atPath: ap) {
                localMediaPaths[v.id] = ap
            }
            if let rawLessons = vObj["aiLessons"] as? [[String: Any]],
               let lData = try? JSONSerialization.data(withJSONObject: rawLessons),
               let cards = try? dec.decode([AILessonCard].self, from: lData), !cards.isEmpty {
                aiLessonsMap[v.id] = cards
            }
            v.audioPlayable = true
            if let cover = coverFilePath(for: v.id) {
                v.thumbnail = URL(fileURLWithPath: cover).absoluteString
            }
            videos[v.id] = v
            if !videoOrder.contains(v.id) { videoOrder.append(v.id) }
            if !customOrder.contains(v.id) { customOrder.append(v.id) }
        }
    }

    private func loadCourseOverrides() {
        let fp = overridesFile()
        guard let data = try? Data(contentsOf: fp),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [String: [String: Any]] else {
            return
        }
        let dec = JSONDecoder()
        for (vid, vObj) in items {
            guard videos[vid] != nil,
                  let vData = try? JSONSerialization.data(withJSONObject: vObj),
                  var v = try? dec.decode(Video.self, from: vData),
                  !v.sections.isEmpty else {
                continue
            }
            if let rawLessons = vObj["aiLessons"] as? [[String: Any]],
               let lData = try? JSONSerialization.data(withJSONObject: rawLessons),
               let cards = try? dec.decode([AILessonCard].self, from: lData), !cards.isEmpty {
                aiLessonsMap[vid] = cards
            }
            if let cover = coverFilePath(for: vid), v.isCustomImport {
                v.thumbnail = URL(fileURLWithPath: cover).absoluteString
            }
            videos[vid] = v
            overrideIds.insert(vid)
        }
    }

    // MARK: - 读写媒体与封面路径

    func biliEntry(for vid: String) -> BiliMapEntry? {
        ensureLoaded()
        return biliMap[vid]
    }

    func biliMappedCount() -> Int {
        ensureLoaded()
        return biliMap.count
    }

    func localMediaFile(for vid: String) -> URL? {
        let fm = FileManager.default
        if let p = localMediaPaths[vid], fm.fileExists(atPath: p) {
            return URL(fileURLWithPath: p)
        }
        for ext in ["m4a", "mp4", "m4s"] {
            let u = mediaDir.appendingPathComponent("\(vid).\(ext)")
            if fm.fileExists(atPath: u.path) {
                let sz = ((try? fm.attributesOfItem(atPath: u.path)[.size]) as? NSNumber)?.int64Value ?? 0
                if sz > 4096 { return u }
            }
        }
        return nil
    }

    func coverFilePath(for vid: String) -> String? {
        let fm = FileManager.default
        for ext in ["jpg", "jpeg", "png", "webp"] {
            let p = coversDir.appendingPathComponent("\(vid).\(ext)").path
            if fm.fileExists(atPath: p) { return p }
        }
        return nil
    }

    func localVideoFile(for vid: String) -> URL? {
        ensureLoaded()
        let fm = FileManager.default
        if let v = videos[vid] {
            if !v.localVideoPath.isEmpty {
                let u = URL(fileURLWithPath: v.localVideoPath)
                if fm.fileExists(atPath: u.path) { return u }
                if v.isLocalVideo { return nil }
            }
        }
        for ext in ["mp4", "mov", "m4v"] {
            let u = videoCacheDir.appendingPathComponent("\(vid).\(ext)")
            if fm.fileExists(atPath: u.path) {
                let sz = ((try? fm.attributesOfItem(atPath: u.path)[.size]) as? NSNumber)?.int64Value ?? 0
                if sz > 4096 { return u }
            }
        }
        return nil
    }

    // MARK: - 目录、课程详情、搜索与缓存状态

    func catalog(youtubeReachable: Bool) -> CatalogResponse {
        ensureLoaded()
        let customSet = Set(customOrder)
        let orderedIds = customOrder + videoOrder.filter { !customSet.contains($0) }
        var liteVideos: [Video] = []
        var totalSents = 0
        var totalDur = 0
        var playableCount = 0

        for vid in orderedIds {
            guard var v = videos[vid] else { continue }
            let hasLocal = localMediaFile(for: vid) != nil
            let hasBili = biliMap[vid] != nil
            if v.audioSource != "tts" && v.audioSource != "local" {
                v.audioSource = hasBili ? "bilibili" : "youtube"
            }
            v.audioPlayable = hasBili || hasLocal || v.audioSource == "tts" || v.audioSource == "local" || youtubeReachable
            if v.isCustomImport, let cp = coverFilePath(for: vid) {
                v.thumbnail = URL(fileURLWithPath: cp).absoluteString
            }
            totalSents += v.totalSentences
            totalDur += v.durationSec
            if v.audioPlayable { playableCount += 1 }
            // 目录条目去掉句子正文以保持秒级加载
            v.sections = v.sections.map { sec in
                var s = sec; s.sentences = []; return s
            }
            v.restSections = v.restSections.map { sec in
                var s = sec; s.sentences = []; return s
            }
            liteVideos.append(v)
        }

        let meta = CatalogMeta(
            source: "ShadowingTalk 原生语料库（本机直读 · 无 Python 常驻服务）",
            videoCount: liteVideos.count,
            totalSentences: totalSents,
            totalDurationSec: totalDur,
            totalPreviewSentences: totalSents,
            audioPlayableCount: playableCount
        )
        return CatalogResponse(meta: meta, videos: liteVideos)
    }

    func fullVideo(id: String, youtubeReachable: Bool) -> Video? {
        ensureLoaded()
        guard var v = videos[id] else { return nil }
        let hasLocal = localMediaFile(for: id) != nil
        let hasBili = biliMap[id] != nil
        if v.audioSource != "tts" && v.audioSource != "local" {
            v.audioSource = hasBili ? "bilibili" : "youtube"
        }
        v.audioPlayable = hasBili || hasLocal || v.audioSource == "tts" || v.audioSource == "local" || youtubeReachable
        if v.isCustomImport, let cp = coverFilePath(for: id) {
            v.thumbnail = URL(fileURLWithPath: cp).absoluteString
        }
        return v
    }

    func allVideoIds() -> [String] {
        ensureLoaded()
        return customOrder + videoOrder.filter { !customOrder.contains($0) }
    }

    func customVideoIds() -> [String] {
        ensureLoaded()
        return customOrder
    }

    func aiLessons(for vid: String) -> [AILessonCard] {
        ensureLoaded()
        return aiLessonsMap[vid] ?? []
    }

    func setAILessons(_ cards: [AILessonCard], for vid: String) {
        ensureLoaded()
        aiLessonsMap[vid] = cards.sorted { $0.startMs < $1.startMs }
    }

    func courseCacheStatus(for vid: String) -> CourseCacheStatus {
        ensureLoaded()
        let v = videos[vid]
        var audioMB = 0.0
        var cached = false
        if let m = localMediaFile(for: vid),
           let sz = ((try? FileManager.default.attributesOfItem(atPath: m.path)[.size]) as? NSNumber)?.doubleValue {
            cached = true
            audioMB = (sz / 1_048_576.0 * 10).rounded() / 10
        }
        let sents = v?.sections.flatMap(\.sentences) ?? []
        let zhDone = sents.filter { !$0.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        return CourseCacheStatus(
            id: vid,
            serverAudioCached: cached,
            serverAudioMB: audioMB,
            zhDone: zhDone,
            zhTotal: sents.count,
            overrideCached: overrideIds.contains(vid),
            aiLessonsCount: aiLessonsMap[vid]?.count ?? 0,
            localEngine: true
        )
    }

    func searchExamples(query: String, scope: String = "all", limit: Int = 80) -> (Int, [ExampleSearchHit]) {
        ensureLoaded()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return (0, []) }
        let customSet = Set(customOrder)
        let ids: [String]
        switch scope {
        case "custom": ids = customOrder
        default: ids = customOrder + videoOrder.filter { !customSet.contains($0) }
        }
        var hits: [ExampleSearchHit] = []
        var total = 0
        for vid in ids {
            guard let v = videos[vid] else { continue }
            for sec in v.sections {
                for s in sec.sentences {
                    if s.text.lowercased().contains(q) || s.zh.lowercased().contains(q) {
                        total += 1
                        if hits.count < limit {
                            hits.append(ExampleSearchHit(
                                vid: v.id,
                                courseTitle: v.title,
                                sectionN: sec.n,
                                startMs: s.startMs,
                                endMs: s.endMs,
                                text: s.text,
                                zh: s.zh,
                                level: v.level,
                                durationSec: v.durationSec,
                                custom: v.isCustomImport
                            ))
                        }
                    }
                }
            }
        }
        return (total, hits)
    }

    // MARK: - 注册、更新、持久化与安全删除

    func registerCustomCourse(_ video: Video, audioPath: String?, aiLessons: [AILessonCard]? = nil) {
        ensureLoaded()
        var v = video
        v.audioPlayable = true
        if let cp = coverFilePath(for: v.id) {
            v.thumbnail = URL(fileURLWithPath: cp).absoluteString
        }
        videos[v.id] = v
        if !videoOrder.contains(v.id) { videoOrder.append(v.id) }
        customOrder.removeAll { $0 == v.id }
        customOrder.insert(v.id, at: 0)
        if let ap = audioPath, !ap.isEmpty {
            localMediaPaths[v.id] = ap
        }
        if let aiLessons {
            aiLessonsMap[v.id] = aiLessons.sorted { $0.startMs < $1.startMs }
        }
        persistCustomCourses()
    }

    func updateVideo(_ video: Video, persistOverride: Bool = false) {
        ensureLoaded()
        videos[video.id] = video
        if customOrder.contains(video.id) {
            persistCustomCourses()
        }
        if persistOverride {
            overrideIds.insert(video.id)
            persistCourseOverrides()
        }
    }

    func renameCustomCourse(vid: String, newTitle: String) throws -> Video {
        ensureLoaded()
        guard var v = videos[vid] else {
            throw APIError.http(404, "课程不存在：\(vid)")
        }
        guard v.isCustomImport else {
            throw APIError.http(400, "仅支持修改本地导入课程的名称")
        }
        guard let clean = LocalVideoPolicy.sanitizeCourseTitle(newTitle) else {
            throw APIError.http(400, "课程名称不能为空")
        }
        v.title = clean
        v.titleFull = clean
        videos[vid] = v
        if customOrder.contains(vid) {
            persistCustomCourses()
        }
        if overrideIds.contains(vid) {
            persistCourseOverrides()
        }
        return v
    }

    func updateLocalVideoPath(vid: String, newPath: String) throws {
        ensureLoaded()
        guard var v = videos[vid] else {
            throw APIError.http(404, "课程不存在：\(vid)")
        }
        let clean = URL(fileURLWithPath: (newPath as NSString).expandingTildeInPath).standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: clean) else {
            throw APIError.http(400, "目标视频文件不存在：\(clean)")
        }
        let ext = URL(fileURLWithPath: clean).pathExtension.lowercased()
        guard LocalVideoPolicy.isSupportedVideoExtension(ext) else {
            throw APIError.http(400, "仅支持绑定 MP4 / MOV / M4V 视频文件")
        }
        v.localVideoPath = clean
        v.videoMime = LocalVideoPolicy.mimeType(forExtension: ext)
        v.noOriginalVideo = false
        if let sz = ((try? FileManager.default.attributesOfItem(atPath: clean)[.size]) as? NSNumber)?.int64Value {
            v.fileSizeBytes = sz
        }
        videos[vid] = v
        persistCustomCourses()
    }

    func deleteLocalCourse(vid: String, deleteVideoFile: Bool) throws -> Bool {
        ensureLoaded()
        guard let v = videos[vid] else {
            throw APIError.http(404, "课程不存在：\(vid)")
        }
        guard v.isCustomImport else {
            throw APIError.http(400, "仅支持删除用户自定义导入的课程")
        }
        var deletedFile = false
        let fm = FileManager.default
        if deleteVideoFile && !v.localVideoPath.isEmpty && fm.fileExists(atPath: v.localVideoPath) {
            guard isManagedVideoPath(v.localVideoPath) else {
                throw APIError.http(403, "安全保护：拒绝删除非受管视频目录中的文件")
            }
            try fm.removeItem(atPath: v.localVideoPath)
            deletedFile = true
        }
        // 清理内部派生文件
        for (dir, exts) in [(mediaDir, ["m4a", "mp4", "m4s"]), (coversDir, ["jpg", "jpeg", "png", "webp"]), (videoCacheDir, ["mp4", "mov", "m4v"])] {
            for ext in exts {
                let u = dir.appendingPathComponent("\(vid).\(ext)")
                if fm.fileExists(atPath: u.path) { try? fm.removeItem(at: u) }
            }
        }
        videos.removeValue(forKey: vid)
        videoOrder.removeAll { $0 == vid }
        customOrder.removeAll { $0 == vid }
        localMediaPaths.removeValue(forKey: vid)
        aiLessonsMap.removeValue(forKey: vid)
        overrideIds.remove(vid)
        persistCustomCourses()
        persistCourseOverrides()
        return deletedFile
    }

    // MARK: - 托管目录配置与边界校验

    private func videoConfigFile() -> URL {
        dataDir.appendingPathComponent("local_video_config.json")
    }

    func saveKnownVideoDir(_ dirPath: String) {
        let std = URL(fileURLWithPath: (dirPath as NSString).expandingTildeInPath).standardizedFileURL.path
        var known = loadKnownVideoDirs()
        if !known.contains(std) { known.append(std) }
        let payload: [String: Any] = [
            "videoDir": std,
            "knownDirs": Array(known.suffix(20)),
            "updatedAt": Int(Date().timeIntervalSince1970),
        ]
        if let d = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) {
            try? d.write(to: videoConfigFile(), options: .atomic)
        }
    }

    func loadKnownVideoDirs() -> [String] {
        var dirs = [LocalVideoManager.defaultDirectoryURL.standardizedFileURL.path,
                    LocalVideoManager.currentDirectoryURL.standardizedFileURL.path,
                    videoCacheDir.standardizedFileURL.path]
        if let d = try? Data(contentsOf: videoConfigFile()),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let arr = obj["knownDirs"] as? [String] {
            for x in arr where !x.isEmpty && !dirs.contains(x) { dirs.append(x) }
        }
        return dirs
    }

    func isManagedVideoPath(_ path: String) -> Bool {
        let realP = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        for root in loadKnownVideoDirs() {
            let realR = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
            if realP.hasPrefix(realR + "/") { return true }
        }
        return false
    }

    // MARK: - JSON 持久化（与旧 Python 引擎 100% 同格式）

    private func serializeVideoWithLessons(_ v: Video) -> [String: Any]? {
        guard let vData = try? JSONEncoder().encode(v),
              var dict = (try? JSONSerialization.jsonObject(with: vData)) as? [String: Any] else {
            return nil
        }
        dict["customLocal"] = v.isCustomImport
        if let cards = aiLessonsMap[v.id], !cards.isEmpty,
           let cData = try? JSONEncoder().encode(cards),
           let cArr = try? JSONSerialization.jsonObject(with: cData) {
            dict["aiLessons"] = cArr
        }
        return dict
    }

    func persistCustomCourses() {
        var items: [[String: Any]] = []
        for vid in customOrder {
            guard let v = videos[vid], let vDict = serializeVideoWithLessons(v) else { continue }
            let ap = localMediaPaths[vid] ?? localMediaFile(for: vid)?.path ?? ""
            items.append(["video": vDict, "audioPath": ap])
        }
        let payload: [String: Any] = ["items": items]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            try? data.write(to: customCoursesFile(), options: .atomic)
        }
    }

    func persistCourseOverrides() {
        var items: [String: Any] = [:]
        for vid in overrideIds {
            guard let v = videos[vid], let vDict = serializeVideoWithLessons(v) else { continue }
            items[vid] = vDict
        }
        let payload: [String: Any] = ["items": items]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            try? data.write(to: overridesFile(), options: .atomic)
        }
    }
}
