import Foundation
import ShadowCore

struct RemoteVideoSyncSummary: Codable, Equatable, Sendable {
    var md5: String
    var title: String
    var durationSec: Int
    var level: String
    var wpm: Int
    var captionsKind: String
    var totalSections: Int
    var totalSentences: Int
    var zhDone: Int
    var lessonsDone: Int
    var hasMindMap: Bool
    var hasAudio: Bool
    var audioSizeBytes: Int64
    var enrichmentState: String
    var sourceDevice: String
    var updatedAt: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        md5 = (try? c.decode(String.self, forKey: .md5)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? "云端课程"
        durationSec = (try? c.decode(Int.self, forKey: .durationSec)) ?? 0
        level = (try? c.decode(String.self, forKey: .level)) ?? ""
        wpm = (try? c.decode(Int.self, forKey: .wpm)) ?? 0
        captionsKind = (try? c.decode(String.self, forKey: .captionsKind)) ?? ""
        totalSections = (try? c.decode(Int.self, forKey: .totalSections)) ?? 0
        totalSentences = (try? c.decode(Int.self, forKey: .totalSentences)) ?? 0
        zhDone = (try? c.decode(Int.self, forKey: .zhDone)) ?? 0
        lessonsDone = (try? c.decode(Int.self, forKey: .lessonsDone)) ?? 0
        hasMindMap = (try? c.decode(Bool.self, forKey: .hasMindMap)) ?? false
        hasAudio = (try? c.decode(Bool.self, forKey: .hasAudio)) ?? false
        audioSizeBytes = (try? c.decode(Int64.self, forKey: .audioSizeBytes)) ?? 0
        enrichmentState = (try? c.decode(String.self, forKey: .enrichmentState)) ?? ""
        sourceDevice = (try? c.decode(String.self, forKey: .sourceDevice)) ?? ""
        updatedAt = (try? c.decode(Int.self, forKey: .updatedAt)) ?? 0
    }
}

struct RemoteVideoSyncBundle: @unchecked Sendable {
    var md5: String
    var video: Video
    var aiLessons: [AILessonCard]
    var mindMap: MindMapDocument?
    var hasAudio: Bool
    var audioSizeBytes: Int64
    var enrichmentState: String
    var updatedAt: Int
}

/// 按视频文件 MD5 与远端服务器同步课程字幕、中文译文、逐句语法精讲与思维导图：
/// - 本地视频全部生成完成后自动推送到同步服务器（`POST /api/video-sync/push`）；
/// - 上传本地视频时按 MD5 秒查服务器（`GET /api/video-sync/check?md5=...`），命中后可直接拉取（`GET /api/video-sync/pull?md5=...`），免重复识别与大模型耗时。
actor VideoCloudSyncService {
    static let shared = VideoCloudSyncService()

    nonisolated static let autoSyncSettingsKey = "shadow.videoAutoSync"

    nonisolated static var autoSyncEnabled: Bool {
        get { AppSettings.bool(autoSyncSettingsKey, default: true) }
        set { AppSettings.set(newValue, forKey: autoSyncSettingsKey) }
    }

    nonisolated static func resolveSyncServerBase(override: String? = nil) -> String {
        let raw = (override?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? override!
            : AppSettings.string("shadow.srsSyncBase", default: AppDefaults.defaultBase)
        let norm = APIClient.shared.normalizeBase(raw)
        if LocalEngine.isNativeMode(norm) { return AppDefaults.defaultBase }
        return norm
    }

    private func session(for url: URL) -> URLSession {
        let host = url.host?.lowercased() ?? ""
        if host == "127.0.0.1" || host == "localhost" {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.connectionProxyDictionary = [:]
            return URLSession(configuration: cfg)
        }
        return URLSession.shared
    }

    /// 上传前快速检查服务器是否存在相同 MD5 的已生成课程（5s 超时，服务器不可达时静默返回 nil）。
    func checkRemote(md5: String, baseURL overrideBase: String? = nil) async -> RemoteVideoSyncSummary? {
        let cleanMd5 = md5.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanMd5.count == 32 else { return nil }
        let base = Self.resolveSyncServerBase(override: overrideBase)
        guard let url = URL(string: "\(base)/api/video-sync/check?md5=\(cleanMd5)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, resp) = try await session(for: url).data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            struct CheckResp: Decodable {
                var ok: Bool?
                var found: Bool?
                var summary: RemoteVideoSyncSummary?
            }
            let decoded = try JSONDecoder().decode(CheckResp.self, from: data)
            if decoded.found == true, let summary = decoded.summary {
                return summary
            }
            return nil
        } catch {
            return nil
        }
    }

    /// 从服务器拉取完整课程、中文译文、逐句语法精讲卡与思维导图。
    func pullRemote(md5: String, baseURL overrideBase: String? = nil) async throws -> RemoteVideoSyncBundle {
        let cleanMd5 = md5.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanMd5.count == 32 else {
            throw APIError.http(400, "无效的视频 MD5")
        }
        let base = Self.resolveSyncServerBase(override: overrideBase)
        guard let url = URL(string: "\(base)/api/video-sync/pull?md5=\(cleanMd5)") else {
            throw APIError.badURL
        }
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await session(for: url).data(for: req)
        } catch {
            throw APIError.network("连接同步服务器失败：\(error.localizedDescription)")
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let detail = (obj?["detail"] as? String) ?? "服务器拉取失败（HTTP \(code)）"
            throw APIError.http(code, detail)
        }
        struct PullResp: Decodable {
            var ok: Bool?
            var found: Bool?
            var md5: String?
            var video: Video?
            var aiLessons: [AILessonCard]?
            var mindMap: MindMapDocument?
            var hasAudio: Bool?
            var audioSizeBytes: Int64?
            var enrichmentState: String?
            var updatedAt: Int?
        }
        let decoded = try JSONDecoder().decode(PullResp.self, from: data)
        guard decoded.found == true, let video = decoded.video else {
            throw APIError.http(404, "服务器未找到该视频 MD5 对应的完整课程数据")
        }
        return RemoteVideoSyncBundle(
            md5: decoded.md5 ?? cleanMd5,
            video: video,
            aiLessons: decoded.aiLessons ?? [],
            mindMap: decoded.mindMap,
            hasAudio: decoded.hasAudio ?? false,
            audioSizeBytes: decoded.audioSizeBytes ?? 0,
            enrichmentState: decoded.enrichmentState ?? "",
            updatedAt: decoded.updatedAt ?? 0
        )
    }

    /// 从服务器下载已同步的提取单音轨 `.m4a` 跟读音频（绝不涉及原始视频文件）。
    func downloadRemoteAudio(md5: String, to destURL: URL, baseURL overrideBase: String? = nil) async -> Bool {
        let cleanMd5 = md5.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanMd5.count == 32 else { return false }
        let base = Self.resolveSyncServerBase(override: overrideBase)
        guard let url = URL(string: "\(base)/api/video-sync/audio?md5=\(cleanMd5)") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 180)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (tmpURL, resp) = try await session(for: url).download(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                try? FileManager.default.removeItem(at: tmpURL)
                return false
            }
            let fm = FileManager.default
            try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destURL.path) { try? fm.removeItem(at: destURL) }
            try fm.moveItem(at: tmpURL, to: destURL)
            let sz = ((try? fm.attributesOfItem(atPath: destURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
            return sz > 100
        } catch {
            NSLog("[VideoSync] 下载云端同步音频失败: %@", error.localizedDescription)
            return false
        }
    }

    /// 将提取好的跟读单音轨 `.m4a` 流式上传至服务器（不上传原始视频文件）。
    private func uploadAudioM4A(md5: String, fileURL: URL, base: String) async throws -> RemoteVideoSyncSummary? {
        guard let url = URL(string: "\(base)/api/video-sync/audio?md5=\(md5)") else {
            throw APIError.badURL
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let sz = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard sz > 0 else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 300)
        req.httpMethod = "POST"
        req.setValue("audio/mp4", forHTTPHeaderField: "Content-Type")
        req.setValue(String(sz), forHTTPHeaderField: "Content-Length")
        let (data, resp) = try await session(for: url).upload(for: req, fromFile: fileURL)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let detail = (obj?["detail"] as? String) ?? "音频同步失败（HTTP \(code)）"
            throw APIError.http(code, detail)
        }
        struct AudioResp: Decodable {
            var ok: Bool?
            var summary: RemoteVideoSyncSummary?
        }
        return (try? JSONDecoder().decode(AudioResp.self, from: data))?.summary
    }

    /// 查询云端同步状态并与本地学习内容比对（已同步 / 有更新待同步 / 未同步），结果持久化回本地课程。
    func refreshStatus(for vid: String, baseURL overrideBase: String? = nil) async -> CloudSyncStatus {
        let base = Self.resolveSyncServerBase(override: overrideBase)
        guard var video = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) else {
            return CloudSyncStatus(state: "not_synced", stageMessage: "本地课程不存在", serverBase: base)
        }
        let md5 = video.videoMd5.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard md5.count == 32 else {
            return video.cloudSyncStatus ?? CloudSyncStatus(state: "not_synced", stageMessage: "尚未计算视频 MD5，点立即同步可自动计算并上传学习内容", serverBase: base)
        }

        let remote = await checkRemote(md5: md5, baseURL: base)
        let lessons = await NativeCorpusStore.shared.aiLessons(for: vid)
        let flat = video.sections.flatMap(\.sentences)
        let localZh = flat.filter { !$0.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        let localReadyStarts = Set(lessons.filter {
            !$0.grammar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !$0.sound.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !$0.tip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.map(\.startMs))
        let localLessons = flat.filter { localReadyStarts.contains($0.startMs) }.count
        let mediaURL = await NativeCorpusStore.shared.mediaDir.appendingPathComponent("\(vid).m4a")
        let localHasAudio = FileManager.default.fileExists(atPath: mediaURL.path)
        let safeId = vid.replacingOccurrences(of: "/", with: "_")
        let localHasMindMap = AppDatabase.shared.mindMapData(vid: safeId) != nil

        let status: CloudSyncStatus
        if let r = remote {
            let needsUpdate = (localZh > r.zhDone)
                || (localLessons > r.lessonsDone)
                || (flat.count != r.totalSentences && flat.count > 0)
                || (localHasAudio && !r.hasAudio)
                || (localHasMindMap && !r.hasMindMap)
            status = CloudSyncStatus(
                state: needsUpdate ? "outdated" : "synced",
                stageMessage: needsUpdate
                    ? "本地有新增的字幕/精讲或音频尚未同步至服务器"
                    : "已与服务器保持一致（不上传原始视频）",
                lastSyncedAt: r.updatedAt,
                syncedSentences: r.totalSentences,
                syncedZhDone: r.zhDone,
                syncedLessonsDone: r.lessonsDone,
                hasAudio: r.hasAudio,
                audioSizeBytes: r.audioSizeBytes,
                hasMindMap: r.hasMindMap,
                lastError: "",
                serverBase: base
            )
        } else {
            status = CloudSyncStatus(
                state: "not_synced",
                stageMessage: "服务器暂无此视频 MD5 的学习内容",
                lastSyncedAt: 0,
                syncedSentences: 0,
                syncedZhDone: 0,
                syncedLessonsDone: 0,
                hasAudio: false,
                audioSizeBytes: 0,
                hasMindMap: false,
                lastError: "",
                serverBase: base
            )
        }
        video.cloudSyncStatus = status
        await NativeCorpusStore.shared.updateVideo(video)
        return status
    }

    /// 将指定本地视频课程的 MD5 + 字幕、中文译文、提取音频(.m4a)、精讲卡与思维导图同步至服务器（绝不上传原视频文件）。
    @discardableResult
    func pushCourse(vid: String, baseURL overrideBase: String? = nil,
                    onProgress: (@Sendable (String) -> Void)? = nil) async throws -> RemoteVideoSyncSummary {
        let base = Self.resolveSyncServerBase(override: overrideBase)
        guard var video = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) else {
            throw APIError.http(404, "本地课程不存在：\(vid)")
        }
        // 1) 若老课程尚未记录完整文件 MD5，立即从本机视频文件流式计算一次并写回（仅传 32 位 MD5，不上传原视频）
        var md5 = video.videoMd5.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if md5.count != 32 {
            guard !video.localVideoPath.isEmpty, FileManager.default.fileExists(atPath: video.localVideoPath) else {
                throw APIError.http(400, "找不到本地视频文件，无法计算视频 MD5")
            }
            onProgress?("正在计算本地视频 MD5 指纹（不上传原视频）…")
            let path = video.localVideoPath
            md5 = try await Task.detached(priority: .utility) {
                try LocalVideoManager.computeFileMD5(url: URL(fileURLWithPath: path))
            }.value
            video.videoMd5 = md5
            await NativeCorpusStore.shared.updateVideo(video)
        }

        let lessons = await NativeCorpusStore.shared.aiLessons(for: vid)
        let safeId = vid.replacingOccurrences(of: "/", with: "_")
        var mindMapObj: Any = NSNull()
        if let mmData = AppDatabase.shared.mindMapData(vid: safeId),
           let parsed = try? JSONSerialization.jsonObject(with: mmData) {
            mindMapObj = parsed
        }

        onProgress?("正在同步英中字幕、词级时间轴、AI 精讲卡与思维导图…")
        let enc = JSONEncoder()
        let videoObj = (try? JSONSerialization.jsonObject(with: try enc.encode(video))) ?? [:]
        let lessonsObj = (try? JSONSerialization.jsonObject(with: try enc.encode(lessons))) ?? []
        var payload: [String: Any] = [
            "md5": md5,
            "video": videoObj,
            "aiLessons": lessonsObj,
            "sourceDevice": "mac",
        ]
        if !(mindMapObj is NSNull) {
            payload["mindMap"] = mindMapObj
        }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        guard let url = URL(string: "\(base)/api/video-sync/push") else {
            throw APIError.badURL
        }
        var req = URLRequest(url: url, timeoutInterval: 90)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = bodyData

        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await session(for: url).data(for: req)
        } catch {
            let errMsg = "同步课程到服务器失败：\(error.localizedDescription)"
            video.cloudSyncStatus = CloudSyncStatus(
                state: "failed", stageMessage: errMsg,
                lastSyncedAt: video.cloudSyncStatus?.lastSyncedAt ?? 0,
                syncedSentences: video.cloudSyncStatus?.syncedSentences ?? 0,
                syncedZhDone: video.cloudSyncStatus?.syncedZhDone ?? 0,
                syncedLessonsDone: video.cloudSyncStatus?.syncedLessonsDone ?? 0,
                hasAudio: video.cloudSyncStatus?.hasAudio ?? false,
                audioSizeBytes: video.cloudSyncStatus?.audioSizeBytes ?? 0,
                hasMindMap: video.cloudSyncStatus?.hasMindMap ?? false,
                lastError: errMsg, serverBase: base
            )
            await NativeCorpusStore.shared.updateVideo(video)
            throw APIError.network(errMsg)
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let detail = (obj?["detail"] as? String) ?? "服务器返回 HTTP \(code)"
            video.cloudSyncStatus = CloudSyncStatus(state: "failed", stageMessage: detail, lastError: detail, serverBase: base)
            await NativeCorpusStore.shared.updateVideo(video)
            throw APIError.http(code, detail)
        }
        struct PushResp: Decodable {
            var ok: Bool?
            var summary: RemoteVideoSyncSummary?
        }
        let decoded = try JSONDecoder().decode(PushResp.self, from: data)
        guard var summary = decoded.summary else {
            throw APIError.http(500, "服务器未返回同步摘要")
        }

        // 2) 同步提取后的跟读单音轨音频（.m4a，仅当服务端无音频或大小不一致时上传，避免重复传输）
        let mediaURL = await NativeCorpusStore.shared.mediaDir.appendingPathComponent("\(vid).m4a")
        if FileManager.default.fileExists(atPath: mediaURL.path) {
            let localSz = ((try? FileManager.default.attributesOfItem(atPath: mediaURL.path)[.size]) as? NSNumber)?.int64Value ?? 0
            if localSz > 0 && (!summary.hasAudio || summary.audioSizeBytes != localSz) {
                onProgress?("正在同步提取的跟读音频（\(LocalVideoPolicy.formatByteSize(localSz))，非原视频）…")
                do {
                    if let updated = try await uploadAudioM4A(md5: md5, fileURL: mediaURL, base: base) {
                        summary = updated
                    }
                } catch {
                    // 字幕与精讲已落盘，记录音频上传失败提示但不丢弃已同步内容
                    let warn = "字幕与精讲已同步，但音频上传失败：\(error.localizedDescription)"
                    video.cloudSyncStatus = CloudSyncStatus(
                        state: "outdated",
                        stageMessage: warn,
                        lastSyncedAt: summary.updatedAt > 0 ? summary.updatedAt : Int(Date().timeIntervalSince1970),
                        syncedSentences: summary.totalSentences,
                        syncedZhDone: summary.zhDone,
                        syncedLessonsDone: summary.lessonsDone,
                        hasAudio: summary.hasAudio,
                        audioSizeBytes: summary.audioSizeBytes,
                        hasMindMap: summary.hasMindMap,
                        lastError: warn,
                        serverBase: base
                    )
                    await NativeCorpusStore.shared.updateVideo(video)
                    throw error
                }
            }
        }

        let finalStatus = CloudSyncStatus(
            state: "synced",
            stageMessage: "已同步至服务器（不上传原始视频）",
            lastSyncedAt: summary.updatedAt > 0 ? summary.updatedAt : Int(Date().timeIntervalSince1970),
            syncedSentences: summary.totalSentences,
            syncedZhDone: summary.zhDone,
            syncedLessonsDone: summary.lessonsDone,
            hasAudio: summary.hasAudio,
            audioSizeBytes: summary.audioSizeBytes,
            hasMindMap: summary.hasMindMap,
            lastError: "",
            serverBase: base
        )
        video.cloudSyncStatus = finalStatus
        await NativeCorpusStore.shared.updateVideo(video)

        NSLog("[VideoSync] 已同步本地视频课程 %@ (md5=%@) 至服务器：共 %d 句 / %d 张精讲卡 / 音频=%@",
              vid, md5, summary.totalSentences, summary.lessonsDone, summary.hasAudio ? "\(summary.audioSizeBytes)B" : "无")
        return summary
    }

    /// 课程全部生成完成后静默自动推送至服务器（不阻塞本地学习，不抛异常）。
    func autoPushIfEnabled(vid: String) async {
        guard Self.autoSyncEnabled else { return }
        do {
            _ = try await pushCourse(vid: vid)
        } catch {
            NSLog("[VideoSync] 自动同步课程 %@ 暂未完成（本地数据完好）: %@", vid, error.localizedDescription)
        }
    }
}
