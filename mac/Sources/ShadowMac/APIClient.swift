import Foundation
import ShadowCore

enum APIError: LocalizedError {
    case badURL
    case http(Int, String)
    case audioUnavailable(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "服务器地址格式不正确"
        case .http(let code, let msg): return "HTTP \(code)：\(msg)"
        case .audioUnavailable(let msg): return msg.isEmpty ? "该课程暂无可播放音频源" : msg
        case .network(let msg): return msg
        }
    }
}

actor APIClient {
    static let shared = APIClient()
    /// 腾讯云 SOE 统一由云服务器代理（密钥仅存服务器端），本地引擎/远程引擎模式都走这里。
    nonisolated static let soeServiceBase = AppDefaults.defaultBase

    nonisolated func normalizeBase(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if LocalEngine.isNativeMode(s) { return LocalEngine.nativeBaseURL }
        while s.hasSuffix("/") { s.removeLast() }
        if s.isEmpty { return AppDefaults.defaultBase }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "http://" + s
        }
        return s
    }

    private func get<T: Decodable>(_ base: String, _ path: String, timeout: TimeInterval) async throws -> T {
        let b = normalizeBase(base)
        guard let url = URL(string: b + path) else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await sessionForURL(url).data(for: req)
        } catch {
            throw APIError.network("无法连接服务器 \(b)：\(error.localizedDescription)")
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(code) {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let detail = (obj?["detail"] as? String) ?? (obj?["error"] as? String) ?? String(data: data, encoding: .utf8)?.prefix(120).description ?? ""
            if code == 502, (obj?["error"] as? String) == "audio_unavailable" {
                throw APIError.audioUnavailable(detail)
            }
            throw APIError.http(code, String(detail.prefix(200)))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.network("解析服务器返回失败：\(error.localizedDescription)")
        }
    }

    func health(_ base: String) async throws -> HealthInfo {
        if LocalEngine.isNativeMode(base) {
            let ytOk = await YouTubeBridge.shared.checkReachable()
            let cat = await NativeCorpusStore.shared.catalog(youtubeReachable: ytOk)
            let biliCount = await NativeCorpusStore.shared.biliMappedCount()
            let llmSt = await NativeLLMService.shared.statusInfo()
            let autoLLM = llmSt.configured ? nil : await NativeLLMService.shared.resolveAutoLLM(forZh: false)
            let llmConfigured = llmSt.configured || (autoLLM != nil)
            let llmModel = llmSt.configured ? llmSt.model : (autoLLM?.model ?? llmSt.model)
            return HealthInfo(
                ok: true,
                version: "2.3.0-native",
                ready: true,
                videosReady: cat.meta.videoCount,
                videosTotal: cat.meta.videoCount,
                biliMapped: biliCount,
                audioPlayableCount: cat.meta.audioPlayableCount,
                youtubeReachable: ytOk,
                llm: HealthInfo.LLM(configured: llmConfigured, model: llmModel)
            )
        }
        return try await get(base, "/api/health", timeout: 8)
    }

    func catalog(_ base: String) async throws -> CatalogResponse {
        if LocalEngine.isNativeMode(base) {
            let ytOk = await YouTubeBridge.shared.checkReachable()
            return await NativeCorpusStore.shared.catalog(youtubeReachable: ytOk)
        }
        return try await get(base, "/api/catalog", timeout: 60)
    }

    func video(_ base: String, _ id: String, useDiskCache: Bool = true) async throws -> Video {
        if LocalEngine.isNativeMode(base) {
            let ytOk = await YouTubeBridge.shared.checkReachable()
            guard var v = await NativeCorpusStore.shared.fullVideo(id: id, youtubeReachable: ytOk) else {
                throw APIError.http(404, "未知课程：\(id)")
            }
            if await NativeLLMService.shared.applyCachedZh(to: &v) > 0 {
                await NativeCorpusStore.shared.updateVideo(v)
            }
            if let out = try? JSONEncoder().encode(v) {
                AppDatabase.shared.saveVideoData(vid: id, data: out)
            }
            return v
        }
        do {
            let v: Video = try await get(base, "/api/video/\(id)", timeout: 30)
            if let out = try? JSONEncoder().encode(v) {
                AppDatabase.shared.saveVideoData(vid: id, data: out)
            }
            return v
        } catch {
            // 网络失败但有 SQLite 离线缓存时兜底
            if useDiskCache, let data = AppDatabase.shared.videoData(vid: id),
               let v = try? JSONDecoder().decode(Video.self, from: data) {
                return v
            }
            throw error
        }
    }

    func stream(_ base: String, _ id: String) async throws -> StreamInfo {
        if LocalEngine.isNativeMode(base) {
            let fileURL = try await NativeMaterialStudio.shared.ensureLocalAudioForCourse(vid: id)
            let v = await NativeCorpusStore.shared.fullVideo(id: id, youtubeReachable: true)
            let src = v?.audioSource ?? "local"
            return StreamInfo(videoId: id, url: fileURL.absoluteString, proxy: fileURL.absoluteString, source: src, audioPlayable: true)
        }
        let b = normalizeBase(base)
        guard let url = URL(string: b + "/api/stream/\(id)") else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.httpMethod = "GET"
        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw APIError.network("取流失败：\(error.localizedDescription)")
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if !(200..<300).contains(code) || (obj?["ok"] as? Bool) == false || (obj?["audioPlayable"] as? Bool) == false {
            let detail = (obj?["detail"] as? String) ?? (obj?["error"] as? String) ?? "音频源暂不可用（HTTP \(code)）"
            throw APIError.audioUnavailable(detail)
        }
        guard let info = try? JSONDecoder().decode(StreamInfo.self, from: data),
              !info.resolvedURLPath.isEmpty else {
            throw APIError.audioUnavailable("服务端未返回可用的音频代理地址")
        }
        return info
    }

    func ai(_ base: String, kind: String, prompt: String, systemPrompt: String? = nil, maxTokens: Int? = nil) async throws -> AIResponse {
        if LocalEngine.isNativeMode(base) {
            let r = try await NativeLLMService.shared.askAI(kind: kind, prompt: prompt, systemPrompt: systemPrompt, maxTokens: maxTokens)
            if !r.ok {
                throw APIError.http(503, r.detail ?? r.error ?? "LLM 不可用")
            }
            return r
        }
        let b = normalizeBase(base)
        guard let url = URL(string: b + "/api/ai") else { throw APIError.badURL }
        // 本地 Ollama 14B 深解/结构化生成冷启动实测可达 50s+，超时放宽到 170s
        let timeout: TimeInterval = (kind == "deep" || kind == "custom") ? 175 : 65
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["kind": kind, "prompt": prompt]
        if let sp = systemPrompt, !sp.isEmpty { body["systemPrompt"] = sp }
        if let mt = maxTokens { body["maxTokens"] = mt }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await sessionForURL(url).data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let r = try JSONDecoder().decode(AIResponse.self, from: data)
        if code != 200 || !r.ok {
            throw APIError.http(code, r.detail ?? r.error ?? "LLM 不可用")
        }
        return r
    }

    // MARK: - 本机独立引擎专用：自定义链接导入与配置（loopback 强制直连，绕过系统代理）

    private func sessionForURL(_ url: URL) -> URLSession {
        let host = url.host?.lowercased() ?? ""
        if host == "127.0.0.1" || host == "localhost" {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.connectionProxyDictionary = [:]
            return URLSession(configuration: cfg)
        }
        return URLSession.shared
    }

    private func postJSONObject(_ base: String, path: String, body: [String: Any], timeout: TimeInterval) async throws -> (Int, Data, [String: Any]) {
        let b = normalizeBase(base)
        guard let url = URL(string: b + path) else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await sessionForURL(url).data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (code, data, obj)
    }

    func importCustomLink(_ base: String, url: String) async throws -> String {
        let (code, _, obj) = try await postJSONObject(base, path: "/api/custom/import",
                                                     body: ["url": url], timeout: 30)
        if code == 200, let jid = obj["jobId"] as? String, !jid.isEmpty { return jid }
        throw APIError.http(code, (obj["detail"] as? String) ?? (obj["error"] as? String) ?? "导入请求失败")
    }

    func importJobStatus(_ base: String, jobId: String) async throws -> ImportJob {
        let b = normalizeBase(base)
        guard let enc = jobId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: b + "/api/custom/import_status?id=" + enc) else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await sessionForURL(url).data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 {
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw APIError.http(code, (obj?["detail"] as? String) ?? "查询导入进度失败")
        }
        let root = try JSONDecoder().decode(ImportStatusEnvelope.self, from: data)
        return root.job
    }

    func finishImportASR(_ base: String, jobId: String, tokens: [RecognizedToken]) async throws {
        let arr: [[String: Any]] = tokens.map { ["text": $0.text, "startMs": $0.startMs, "endMs": $0.endMs] }
        let (code, _, obj) = try await postJSONObject(base, path: "/api/custom/import_finish_asr",
                                                     body: ["jobId": jobId, "tokens": arr], timeout: 120)
        guard code == 200 else {
            throw APIError.http(code, (obj["detail"] as? String) ?? "语音识别结果回传失败")
        }
    }

    func configureLocalLLM(_ base: String, llmBase: String, key: String, model: String) async throws {
        if LocalEngine.isNativeMode(base) {
            _ = await NativeLLMService.shared.updateConfig(base: llmBase, key: key, model: model)
            return
        }
        let (code, _, obj) = try await postJSONObject(base, path: "/api/local/llm_config",
                                                     body: ["base": llmBase, "key": key, "model": model], timeout: 15)
        guard code == 200, (obj["ok"] as? Bool) == true else {
            throw APIError.http(code, "保存本机 LLM 配置失败")
        }
    }

    func prepareLocalVideo(_ base: String, _ id: String) async throws -> String {
        if LocalEngine.isNativeMode(base) {
            if let existing = await NativeCorpusStore.shared.localVideoFile(for: id) {
                return existing.absoluteString
            }
            guard let v = await NativeCorpusStore.shared.fullVideo(id: id, youtubeReachable: true) else {
                throw APIError.http(404, "未知课程 ID：\(id)")
            }
            if v.isLocalVideo {
                throw APIError.http(404, "LOCAL_VIDEO_MISSING:\(v.localVideoPath)")
            }
            if v.noOriginalVideo || v.audioSource == "tts" {
                throw APIError.http(400, "该课程为纯音频 / TTS 材料，没有原视频画面")
            }
            let cacheDir = await NativeCorpusStore.shared.videoCacheDir
            let dest = cacheDir.appendingPathComponent("\(id).mp4")
            // 1) B 站课程走原生 BiliClient 下载 H.264 视频
            if let bili = await NativeCorpusStore.shared.biliEntry(for: id) {
                let streamURL = try await NativeBiliClient.shared.resolveVideoStreamURL(bvid: bili.bvid, cid: bili.cid)
                try await NativeBiliClient.shared.downloadStream(from: streamURL, to: dest)
                return dest.absoluteString
            }
            if let bvid = NativeBiliClient.extractBVID(from: v.customUrl) ?? NativeBiliClient.extractBVID(from: id) {
                let info = try await NativeBiliClient.shared.fetchVideoInfo(bvid: bvid)
                let streamURL = try await NativeBiliClient.shared.resolveVideoStreamURL(bvid: info.bvid, cid: info.cid)
                try await NativeBiliClient.shared.downloadStream(from: streamURL, to: dest)
                return dest.absoluteString
            }
            // 2) YouTube 课程按需调用 yt_bridge.py 下载原视频
            try await YouTubeBridge.shared.downloadVideo(videoId: id, customURL: v.customUrl.isEmpty ? nil : v.customUrl, destURL: dest)
            return dest.absoluteString
        }
        let (code, _, obj) = try await postJSONObject(base, path: "/api/local/prepare_video",
                                                     body: ["id": id], timeout: 450)
        if code == 200, (obj["ok"] as? Bool) == true, let u = obj["url"] as? String, !u.isEmpty { return u }
        throw APIError.http(code, (obj["detail"] as? String) ?? "本机原视频准备失败")
    }

    // MARK: - v1.6.0 本机引擎增强：LLM 配置测试 / SOE 评分 / 字幕重校 / 中文字幕

    private func getLocalJSON(_ base: String, path: String, timeout: TimeInterval = 20) async throws -> (Int, Data, [String: Any]) {
        let b = normalizeBase(base)
        guard let url = URL(string: b + path) else { throw APIError.badURL }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await sessionForURL(url).data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (code, data, obj)
    }

    private func decodeOrThrow<T: Decodable>(_ type: T.Type, code: Int, data: Data, obj: [String: Any]) throws -> T {
        guard (200..<300).contains(code) else {
            throw APIError.http(code, (obj["detail"] as? String) ?? (obj["error"] as? String) ?? "请求失败")
        }
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw APIError.network("返回数据解析失败：\(error.localizedDescription)") }
    }

    func fetchCapabilities(_ base: String) async throws -> LocalCapabilities {
        if LocalEngine.isNativeMode(base) {
            let llm = await NativeLLMService.shared.statusInfo()
            let ollama = await NativeLLMService.shared.listOllamaModels(base: llm.base.isEmpty ? "http://127.0.0.1:11434" : llm.base)
            let fallbackOllama = ollama.isEmpty ? await NativeLLMService.shared.listOllamaModels() : ollama
            let soe = await NativeSOEClient.shared.publicConfig()
            return LocalCapabilities(version: "2.3.0-native", ollamaModels: fallbackOllama, llm: llm, soe: soe)
        }
        let (code, data, obj) = try await getLocalJSON(base, path: "/api/local/capabilities", timeout: 20)
        struct Env: Decodable { var version: String?; var ollamaModels: [String]?; var llm: LLMStatusInfo?; var soe: SOEPublicConfig? }
        let env: Env = try decodeOrThrow(Env.self, code: code, data: data, obj: obj)
        return LocalCapabilities(version: env.version ?? "", ollamaModels: env.ollamaModels ?? [], llm: env.llm, soe: env.soe)
    }

    func fetchLLMStatus(_ base: String) async throws -> LLMStatusInfo {
        if LocalEngine.isNativeMode(base) {
            return await NativeLLMService.shared.statusInfo()
        }
        let (code, _, obj) = try await getLocalJSON(base, path: "/api/local/llm_config")
        guard code == 200, let raw = obj["llm"] as? [String: Any],
              let d = try? JSONSerialization.data(withJSONObject: raw),
              let info = try? JSONDecoder().decode(LLMStatusInfo.self, from: d) else {
            throw APIError.http(code, "读取 LLM 状态失败")
        }
        return info
    }

    func testLLM(_ base: String, llmBase: String, key: String, model: String) async throws -> LLMTestResult {
        if LocalEngine.isNativeMode(base) {
            let r = try await NativeLLMService.shared.testConnection(baseOverride: llmBase, keyOverride: key, modelOverride: model)
            return LLMTestResult(ok: r.ok, ms: r.ms, model: r.model, text: r.text)
        }
        var body: [String: Any] = ["base": llmBase, "model": model]
        if !key.isEmpty && !key.contains("*") { body["key"] = key }
        let (code, data, obj) = try await postJSONObject(base, path: "/api/local/llm_test", body: body, timeout: 75)
        return try decodeOrThrow(LLMTestResult.self, code: code, data: data, obj: obj)
    }

    func fetchSOEConfig(_ base: String) async throws -> SOEPublicConfig {
        let (code, data, obj) = try await getLocalJSON(Self.soeServiceBase, path: "/api/soe/config", timeout: 12)
        struct Env: Decodable { var config: SOEPublicConfig }
        let env: Env = try decodeOrThrow(Env.self, code: code, data: data, obj: obj)
        return env.config
    }

    func evaluateSOE(refText: String, audioPath: String) async throws -> SOEEvaluation {
        let wavBase64 = try await NativeSOEClient.shared.wavBase64(audioPath: audioPath)
        let (code, data, obj) = try await postJSONObject(Self.soeServiceBase, path: "/api/soe/evaluate",
                                                        body: ["refText": refText, "audioBase64": wavBase64], timeout: 70)
        return try decodeOrThrow(SOEEvaluation.self, code: code, data: data, obj: obj)
    }

    func repairCaptions(_ base: String, videoId: String) async throws -> String {
        if LocalEngine.isNativeMode(base) {
            return await NativeMaterialStudio.shared.startRegenerate(payload: [
                "videoId": videoId, "tasks": ["subtitles"], "engine": "whisper"
            ])
        }
        let (code, _, obj) = try await postJSONObject(base, path: "/api/local/repair_captions",
                                                     body: ["id": videoId], timeout: 30)
        if code == 200, let jid = obj["jobId"] as? String, !jid.isEmpty { return jid }
        throw APIError.http(code, (obj["detail"] as? String) ?? "字幕重校启动失败")
    }

    @discardableResult
    func translateZh(_ base: String, videoId: String, model: String = "", priorityTexts: [String] = []) async throws -> ZhProgress {
        if LocalEngine.isNativeMode(base) {
            let r = await NativeLLMService.shared.startTranslateCourse(vid: videoId, force: false, priorityTexts: priorityTexts)
            return r.progress
        }
        var body: [String: Any] = ["id": videoId]
        if !model.isEmpty { body["model"] = model }
        if !priorityTexts.isEmpty { body["priorityTexts"] = Array(priorityTexts.prefix(40)) }
        let (code, data, obj) = try await postJSONObject(base, path: "/api/local/translate_zh", body: body, timeout: 30)
        struct Env: Decodable { var progress: ZhProgress? }
        let env: Env? = try? JSONDecoder().decode(Env.self, from: data)
        if code == 200, let p = env?.progress { return p }
        throw APIError.http(code, (obj["detail"] as? String) ?? "中文字幕翻译启动失败")
    }

    func fetchZhProgress(_ base: String, videoId: String) async throws -> ZhProgress {
        if LocalEngine.isNativeMode(base) {
            guard var v = await NativeCorpusStore.shared.fullVideo(id: videoId, youtubeReachable: false) else {
                throw APIError.http(404, "课程不存在")
            }
            _ = await NativeLLMService.shared.applyCachedZh(to: &v)
            return await NativeLLMService.shared.zhProgress(for: v)
        }
        let enc = videoId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? videoId
        let (code, data, obj) = try await getLocalJSON(base, path: "/api/local/zh_status?id=\(enc)")
        struct Env: Decodable { var progress: ZhProgress }
        let env: Env = try decodeOrThrow(Env.self, code: code, data: data, obj: obj)
        return env.progress
    }
}

struct LocalCapabilities {
    var version: String
    var ollamaModels: [String]
    var llm: LLMStatusInfo?
    var soe: SOEPublicConfig?
}

struct LLMStatusInfo: Codable {
    var configured: Bool
    var model: String
    var base: String
    var hasKey: Bool
    var keyMask: String
    var isLocal: Bool

    init(configured: Bool, model: String, base: String, hasKey: Bool, keyMask: String, isLocal: Bool) {
        self.configured = configured; self.model = model; self.base = base
        self.hasKey = hasKey; self.keyMask = keyMask; self.isLocal = isLocal
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configured = (try? c.decode(Bool.self, forKey: .configured)) ?? false
        model = (try? c.decode(String.self, forKey: .model)) ?? ""
        base = (try? c.decode(String.self, forKey: .base)) ?? ""
        hasKey = (try? c.decode(Bool.self, forKey: .hasKey)) ?? false
        keyMask = (try? c.decode(String.self, forKey: .keyMask)) ?? ""
        isLocal = (try? c.decode(Bool.self, forKey: .isLocal)) ?? false
    }
}

struct LLMTestResult: Decodable {
    var ok: Bool
    var ms: Int
    var model: String
    var text: String
}

struct ZhProgress: Decodable, Equatable {
    var total: Int
    var done: Int
    var running: Bool
    var model: String
    var error: String
}

struct ImportJob: Decodable {
    var jobId: String
    var status: String
    var stage: String
    var progress: Double
    var message: String
    var videoId: String
    var title: String
    var needAsr: Bool
    var audioPath: String
    var alreadyExists: Bool
}

private struct ImportStatusEnvelope: Decodable {
    var ok: Bool
    var job: ImportJob
}

enum AppDefaults {
    static let defaultBase = "http://152.136.109.23:8765"
}

// MARK: - v1.8.0 学习素材工作室与智能预取接口

extension APIClient {
    func fetchMaterialModels(_ base: String) async throws -> MaterialModelsInfo {
        if LocalEngine.isNativeMode(base) {
            return await NativeMaterialStudio.shared.modelsCatalog()
        }
        let (code, data, obj) = try await getLocalJSON(base, path: "/api/material/models", timeout: 20)
        return try decodeOrThrow(MaterialModelsInfo.self, code: code, data: data, obj: obj)
    }

    func startMaterialRegenerate(_ base: String, body: [String: Any]) async throws -> String {
        if LocalEngine.isNativeMode(base) {
            return await NativeMaterialStudio.shared.startRegenerate(payload: body)
        }
        let (code, _, obj) = try await postJSONObject(base, path: "/api/material/regenerate",
                                                      body: body, timeout: 30)
        if code == 200, let jid = obj["jobId"] as? String, !jid.isEmpty { return jid }
        throw APIError.http(code, (obj["detail"] as? String) ?? (obj["error"] as? String) ?? "重生成任务启动失败")
    }

    func fetchMaterialJob(_ base: String, jobId: String) async throws -> MaterialJob {
        if LocalEngine.isNativeMode(base) {
            if let j = await NativeMaterialStudio.shared.getJob(id: jobId) { return j }
            throw APIError.http(404, "未找到素材生成任务：\(jobId)")
        }
        let enc = jobId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? jobId
        let (code, data, obj) = try await getLocalJSON(base, path: "/api/material/status?id=\(enc)", timeout: 30)
        struct Env: Decodable { var job: MaterialJob }
        let env: Env = try decodeOrThrow(Env.self, code: code, data: data, obj: obj)
        return env.job
    }

    func startServerPrefetch(_ base: String, videoId: String, downloadAudio: Bool = true, zh: Bool = true) async throws -> String {
        if LocalEngine.isNativeMode(base) {
            return await NativeMaterialStudio.shared.startPrefetch(videoId: videoId, includeZh: zh)
        }
        let (code, _, obj) = try await postJSONObject(base, path: "/api/material/prefetch",
                                                      body: ["id": videoId, "downloadAudio": downloadAudio, "zh": zh],
                                                      timeout: 20)
        if code == 200, let jid = obj["jobId"] as? String, !jid.isEmpty { return jid }
        throw APIError.http(code, (obj["detail"] as? String) ?? "服务端预取启动失败")
    }

    func fetchCourseCacheStatus(_ base: String, videoId: String) async throws -> CourseCacheStatus {
        if LocalEngine.isNativeMode(base) {
            return await NativeCorpusStore.shared.courseCacheStatus(for: videoId)
        }
        let enc = videoId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? videoId
        let (code, data, obj) = try await getLocalJSON(base, path: "/api/material/course_cache_status?id=\(enc)", timeout: 15)
        return try decodeOrThrow(CourseCacheStatus.self, code: code, data: data, obj: obj)
    }

    func saveVideoDiskCache(_ v: Video) {
        if let out = try? JSONEncoder().encode(v) {
            AppDatabase.shared.saveVideoData(vid: v.id, data: out)
        }
    }

    func fetchAILessons(_ base: String, videoId: String) async throws -> [AILessonCard] {
        if LocalEngine.isNativeMode(base) {
            return await NativeCorpusStore.shared.aiLessons(for: videoId)
        }
        let (code, _, obj) = try await getLocalJSON(base, path: "/api/video/\(videoId)", timeout: 30)
        guard (200..<300).contains(code), let arr = obj["aiLessons"] as? [[String: Any]] else { return [] }
        guard let data = try? JSONSerialization.data(withJSONObject: arr) else { return [] }
        return (try? JSONDecoder().decode([AILessonCard].self, from: data)) ?? []
    }
}
