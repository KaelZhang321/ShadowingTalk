import Foundation
import ShadowCore

/// 纯 Swift 原生 LLM、Ollama 探测、中文字幕翻译缓存与逐句语法精讲卡生成服务。
/// 替代 Python `server/app.py` LLM 通道、`zh_translate.py` 与 `material_studio.py` 大模型调用层。
actor NativeLLMService {
    static let shared = NativeLLMService()

    struct LLMConfig: Equatable, Sendable {
        var base: String = ""
        var key: String = ""
        var model: String = "qwen2.5:14b"

        var isLocalOllama: Bool {
            base.hasPrefix("http://127.0.0.1") || base.hasPrefix("http://localhost")
        }
        var isReady: Bool {
            !base.isEmpty && (!key.isEmpty || isLocalOllama)
        }
    }

    private var config = LLMConfig()
    private var configLoaded = false
    private var zhCache: [String: String] = [:]
    private var zhCacheLoaded = false
    private var zhJobs: [String: (running: Bool, model: String, error: String, priorityKeys: [String])] = [:]

    private let dataDir: URL

    init(dataDir customDir: URL? = nil) {
        if let customDir {
            self.dataDir = customDir
        } else {
            self.dataDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("ParrotShadowing/local_engine", isDirectory: true)
        }
    }

    private func localNoProxySession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        return URLSession(configuration: cfg)
    }

    private func session(for url: URL) -> URLSession {
        let host = url.host?.lowercased() ?? ""
        if host == "127.0.0.1" || host == "localhost" {
            return localNoProxySession()
        }
        return URLSession.shared
    }

    // MARK: - 配置读写（兼容 llm_config.json + AppSettings）

    private func configFile() -> URL { dataDir.appendingPathComponent("llm_config.json") }
    private func zhCacheFile() -> URL { dataDir.appendingPathComponent("zh_cache.json") }

    func ensureConfigLoaded() {
        if configLoaded { return }
        configLoaded = true
        if let data = try? Data(contentsOf: configFile()),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            config.base = (obj["base"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            config.key = (obj["key"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let m = (obj["model"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !m.isEmpty { config.model = m }
        }
        if config.base.isEmpty {
            let savedBase = AppSettings.string("shadow.llmBase").trimmingCharacters(in: .whitespacesAndNewlines)
            if !savedBase.isEmpty {
                config.base = savedBase.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                config.key = AppSettings.string("shadow.llmKey").trimmingCharacters(in: .whitespacesAndNewlines)
                let sm = AppSettings.string("shadow.llmModel").trimmingCharacters(in: .whitespacesAndNewlines)
                if !sm.isEmpty { config.model = sm }
            }
        }
    }

    func updateConfig(base: String?, key: String?, model: String?) -> LLMStatusInfo {
        ensureConfigLoaded()
        if let base {
            config.base = base.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if let key {
            let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !k.contains("*") || config.key.isEmpty {
                config.key = k
            }
        }
        if let model {
            let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if !m.isEmpty { config.model = m }
        }
        persistConfig()
        return statusInfo()
    }

    private func persistConfig() {
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let obj: [String: Any] = ["base": config.base, "key": config.key, "model": config.model]
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) {
            let p = configFile()
            try? data.write(to: p, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p.path)
        }
    }

    func statusInfo() -> LLMStatusInfo {
        ensureConfigLoaded()
        let k = config.key
        let mask: String
        if k.count >= 10 {
            mask = "\(k.prefix(4))\(String(repeating: "*", count: max(4, k.count - 8)))\(k.suffix(4))"
        } else {
            mask = k.isEmpty ? "" : String(repeating: "*", count: k.count)
        }
        return LLMStatusInfo(
            configured: config.isReady,
            model: config.model,
            base: config.base,
            hasKey: !config.key.isEmpty,
            keyMask: mask,
            isLocal: config.isLocalOllama
        )
    }

    func currentConfig() -> LLMConfig {
        ensureConfigLoaded()
        return config
    }

    // MARK: - Ollama 模型探测

    func listOllamaModels(base: String = "http://127.0.0.1:11434") async -> [String] {
        var b = base.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if b.hasSuffix("/v1") { b = String(b.dropLast(3)) }
        guard let url = URL(string: b + "/api/tags") else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 4)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, resp) = try await localNoProxySession().data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = obj["models"] as? [[String: Any]] else { return [] }
            return models.compactMap { $0["name"] as? String }.filter { !$0.isEmpty }
        } catch {
            return []
        }
    }

    /// 自动解析可用 LLM（优先已保存配置，其次自动发现本机 Ollama）。
    func resolveAutoLLM(forZh: Bool = false) async -> LLMConfig? {
        ensureConfigLoaded()
        if config.isReady {
            if forZh && config.isLocalOllama {
                let models = await listOllamaModels(base: config.base)
                if let mt = models.first(where: { $0 == "hy-mt2:latest" }) ?? models.first(where: { $0.lowercased().contains("hy-mt2") }) {
                    return LLMConfig(base: config.base, key: config.key, model: mt)
                }
            }
            return config
        }
        let models = await listOllamaModels()
        guard !models.isEmpty else { return nil }
        if forZh {
            let chosen = models.first(where: { $0 == "hy-mt2:latest" })
                ?? models.first(where: { $0.lowercased().contains("hy-mt2") })
                ?? models[0]
            return LLMConfig(base: "http://127.0.0.1:11434/v1", key: "ollama-local", model: chosen)
        }
        let chats = models.filter { !$0.lowercased().contains("mt") && !$0.lowercased().contains("embed") }
        let pool = chats.isEmpty ? models : chats
        let chosen = pool.first(where: { $0 == "qwen2.5:14b" }) ?? pool[0]
        return LLMConfig(base: "http://127.0.0.1:11434/v1", key: "ollama-local", model: chosen)
    }

    // MARK: - 通用 Chat Completion（线程安全 + 429/5xx 指数退避）

    func chat(cfg: LLMConfig, systemPrompt: String, userPrompt: String,
              timeout: TimeInterval = 120, maxTokens: Int = 2000,
              temperature: Double = 0.2, retries: Int = 1) async throws -> (text: String, model: String, ms: Int) {
        let base = cfg.base.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !base.isEmpty, let url = URL(string: base + "/chat/completions") else {
            throw APIError.http(400, "尚未配置模型接口地址（请在设置中填写接口地址或启动本机 Ollama）")
        }
        var payload: [String: Any] = [
            "model": cfg.model.isEmpty ? "qwen2.5:14b" : cfg.model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt],
            ],
            "temperature": temperature,
            "max_tokens": maxTokens,
            "stream": false,
        ]
        if cfg.isLocalOllama {
            payload["think"] = false
        }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        var lastError: Error = APIError.http(502, "模型请求失败")
        for attempt in 0..<max(1, retries) {
            let t0 = Date()
            var req = URLRequest(url: url, timeoutInterval: timeout)
            req.httpMethod = "POST"
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if !cfg.key.isEmpty {
                req.setValue("Bearer \(cfg.key)", forHTTPHeaderField: "Authorization")
            }
            req.httpBody = bodyData
            do {
                let (data, resp) = try await session(for: url).data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 429 || code >= 500 {
                    lastError = APIError.http(code, "模型接口返回 HTTP \(code)")
                    if attempt + 1 < retries {
                        let delayNs = UInt64(min(20.0, 2.0 * pow(2.0, Double(attempt))) * 1_000_000_000)
                        try? await Task.sleep(nanoseconds: delayNs)
                        continue
                    }
                    throw lastError
                }
                guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw APIError.http(code, "模型返回内容不是有效 JSON")
                }
                if let err = obj["error"] {
                    throw APIError.http(code > 0 ? code : 502, "模型接口报错：\(String(describing: err).prefix(180))")
                }
                let choices = obj["choices"] as? [[String: Any]] ?? []
                let msg = choices.first?["message"] as? [String: Any]
                var text = (msg?["content"] as? String) ?? ""
                text = text.replacingOccurrences(of: #"<think>[\s\S]*?</think>"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let usedModel = (obj["model"] as? String) ?? cfg.model
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                return (text, usedModel, ms)
            } catch {
                lastError = error
                if attempt + 1 < retries {
                    let delayNs = UInt64(min(8.0, 1.5 * Double(attempt + 1)) * 1_000_000_000)
                    try? await Task.sleep(nanoseconds: delayNs)
                    continue
                }
                throw error
            }
        }
        throw lastError
    }

    func testConnection(baseOverride: String = "", keyOverride: String = "", modelOverride: String = "") async throws -> (ok: Bool, ms: Int, model: String, text: String) {
        ensureConfigLoaded()
        var testCfg = config
        if !baseOverride.isEmpty {
            testCfg.base = baseOverride.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if !keyOverride.isEmpty && !keyOverride.contains("*") {
            testCfg.key = keyOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !modelOverride.isEmpty {
            testCfg.model = modelOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !testCfg.isReady {
            if let auto = await resolveAutoLLM(forZh: false) {
                testCfg = auto
            } else {
                throw APIError.http(400, "请先填写接口地址与 Key，或启动本机 Ollama")
            }
        }
        let r = try await chat(
            cfg: testCfg,
            systemPrompt: "你是连通性测试助手，按要求简短回复。",
            userPrompt: "请只回复两个字：正常",
            timeout: 60, maxTokens: 30, temperature: 0.1
        )
        return (true, r.ms, r.model, String(r.text.prefix(120)))
    }

    /// 完整替代 `/api/ai`（单词/整句/AI深解/自定义 Prompt）。
    func askAI(kind: String, prompt: String, systemPrompt: String? = nil, maxTokens: Int? = nil) async throws -> AIResponse {
        guard let cfg = await resolveAutoLLM(forZh: false) else {
            return AIResponse(ok: false, source: "native", model: nil, text: nil, error: "llm_not_configured",
                              detail: "尚未配置 AI 大模型（请在设置页配置云端接口或启动本机 Ollama）")
        }
        let defaultSys: String
        let defaultMax: Int
        switch kind {
        case "deep":
            defaultSys = """
            你是资深英语发音与语法教练，面向跟读训练讲解英文句子。请用简体中文，按固定三大板块输出，每板块下用 ①②③… 列 2~5 个精炼要点：
            【语法结构】拆解句子主干（主谓宾/从句/非谓语/时态语态），点出核心搭配与可替换句型；
            【连读与发音】具体指出句中的辅元连读、弱读、失爆、同化、重音与语调起伏；
            【跟读技巧】给出断句停顿位置、提速容易糊掉的部位与口语地道场景。
            """
            defaultMax = 1200
        case "sentence":
            defaultSys = "你是资深英语跟读教练，请用简体中文简洁解析英文句子的核心意思、关键句型和口语表达。"
            defaultMax = 700
        case "word":
            defaultSys = "你是英语词汇与口语教练，请用简体中文简明解释该词/短语在语境中的含义、搭配与地道例句。"
            defaultMax = 500
        default:
            defaultSys = "你是专业英语学习助手，请按要求用简体中文清晰回答。"
            defaultMax = 1600
        }
        do {
            let r = try await chat(
                cfg: cfg,
                systemPrompt: (systemPrompt?.isEmpty == false ? systemPrompt! : defaultSys),
                userPrompt: prompt,
                timeout: 120,
                maxTokens: maxTokens ?? defaultMax,
                temperature: 0.2,
                retries: 2
            )
            return AIResponse(ok: true, source: cfg.isLocalOllama ? "ollama" : "openai", model: r.model, text: r.text, error: nil, detail: nil)
        } catch {
            return AIResponse(ok: false, source: "native", model: cfg.model, text: nil, error: "llm_failed", detail: error.localizedDescription)
        }
    }

    // MARK: - 中文字幕翻译缓存（兼容 zh_cache.json）

    private func cacheKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private func ensureZhCacheLoaded() {
        if zhCacheLoaded { return }
        zhCacheLoaded = true
        if let data = try? Data(contentsOf: zhCacheFile()),
           let dict = try? JSONDecoder().decode([String: String].self, from: data) {
            zhCache = dict
        }
    }

    private func persistZhCache() {
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(zhCache) {
            try? data.write(to: zhCacheFile(), options: .atomic)
        }
    }

    func applyCachedZh(to video: inout Video) -> Int {
        ensureZhCacheLoaded()
        guard !zhCache.isEmpty else { return 0 }
        var filled = 0
        for si in video.sections.indices {
            for j in video.sections[si].sentences.indices {
                if video.sections[si].sentences[j].zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let k = cacheKey(video.sections[si].sentences[j].text)
                    if let hit = zhCache[k], !hit.isEmpty {
                        video.sections[si].sentences[j].zh = hit
                        filled += 1
                    }
                }
            }
        }
        return filled
    }

    func parseTaggedTranslations(_ raw: String, expected: Int) -> [Int: String] {
        var out: [Int: String] = [:]
        guard let re = try? NSRegularExpression(pattern: #"^\s*\[(\d+)\]\s*(.+?)\s*$"#) else { return out }
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let ns = trimmed as NSString
            if let m = re.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges >= 3,
               let idx = Int(ns.substring(with: m.range(at: 1))), idx >= 1, idx <= expected {
                let val = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if !val.isEmpty && val.range(of: #"[\u4e00-\u9fff]"#, options: .regularExpression) != nil {
                    out[idx - 1] = val
                }
            }
        }
        return out
    }

    func translateBatch(texts: [String], cfg: LLMConfig) async -> ([String], String) {
        guard !texts.isEmpty else { return ([], cfg.model) }
        ensureZhCacheLoaded()
        let prompt = texts.enumerated().map { "[\($0.offset + 1)] \($0.element.replacingOccurrences(of: "\n", with: " "))" }.joined(separator: "\n")
        let sysP = "你是专业英中字幕翻译模型。只输出带 [编号] 的中文译文行，一行对应一句，不要解释、不要英文原文。"
        var parsed: [Int: String] = [:]
        var usedModel = cfg.model
        if let r = try? await chat(cfg: cfg, systemPrompt: sysP, userPrompt: prompt, timeout: 110, maxTokens: 2200, temperature: 0.15, retries: 2) {
            parsed = parseTaggedTranslations(r.text, expected: texts.count)
            usedModel = r.model
        }
        var out: [String] = []
        for (i, t) in texts.enumerated() {
            if let hit = parsed[i], !hit.isEmpty {
                zhCache[cacheKey(t)] = hit
                out.append(hit)
                continue
            }
            // 单句兜底补翻
            if let r = try? await chat(
                cfg: cfg,
                systemPrompt: "你是专业英中字幕翻译模型，只输出简体中文译文，不要编号、不要解释。",
                userPrompt: "请把这句话翻译成简体中文：\(t)",
                timeout: 45, maxTokens: 260, temperature: 0.1
            ) {
                let cleaned = r.text
                    .replacingOccurrences(of: #"^\s*(?:译文|翻译|\[\d+\])[:：]?\s*"#, with: "", options: .regularExpression)
                    .components(separatedBy: .newlines).first?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !cleaned.isEmpty {
                    zhCache[cacheKey(t)] = cleaned
                }
                out.append(cleaned)
            } else {
                out.append("")
            }
        }
        persistZhCache()
        return (out, usedModel)
    }

    func zhProgress(for video: Video) -> ZhProgress {
        let sents = video.sections.flatMap(\.sentences)
        let done = sents.filter { !$0.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        let job = zhJobs[video.id]
        return ZhProgress(total: sents.count, done: done, running: job?.running ?? false, model: job?.model ?? "", error: job?.error ?? "")
    }

    func startTranslateCourse(vid: String, force: Bool = false, priorityTexts: [String] = []) async -> (started: Bool, progress: ZhProgress) {
        guard var v = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) else {
            return (false, ZhProgress(total: 0, done: 0, running: false, model: "", error: "课程不存在"))
        }
        _ = applyCachedZh(to: &v)
        await NativeCorpusStore.shared.updateVideo(v)

        let pkeys = priorityTexts.prefix(60).map { cacheKey($0) }.filter { !$0.isEmpty }
        if var existing = zhJobs[vid], existing.running {
            if !pkeys.isEmpty {
                existing.priorityKeys = pkeys + existing.priorityKeys.filter { !pkeys.contains($0) }
                zhJobs[vid] = existing
            }
            return (false, zhProgress(for: v))
        }
        zhJobs[vid] = (running: true, model: "", error: "", priorityKeys: pkeys)
        Task.detached(priority: .utility) { [weak self] in
            await self?.runTranslateCourseBackground(vid: vid, force: force)
        }
        return (true, zhProgress(for: v))
    }

    private func runTranslateCourseBackground(vid: String, force: Bool) async {
        defer {
            if var j = zhJobs[vid] {
                j.running = false
                zhJobs[vid] = j
            }
        }
        guard let cfg = await resolveAutoLLM(forZh: true) else {
            if var j = zhJobs[vid] {
                j.error = "未检测到可用翻译模型：请启动本机 Ollama（推荐 hy-mt2:latest）或在设置中配置云端大模型"
                zhJobs[vid] = j
            }
            return
        }
        if var j = zhJobs[vid] { j.model = cfg.model; zhJobs[vid] = j }

        while true {
            guard var v = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) else { break }
            _ = applyCachedZh(to: &v)
            let priKeys = Set(zhJobs[vid]?.priorityKeys ?? [])
            var targets: [(secIdx: Int, sentIdx: Int, text: String, isPri: Bool)] = []
            for si in v.sections.indices {
                for j in v.sections[si].sentences.indices {
                    let s = v.sections[si].sentences[j]
                    if force || s.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        targets.append((si, j, s.text, priKeys.contains(cacheKey(s.text))))
                    }
                }
            }
            if targets.isEmpty { break }
            targets.sort { ($0.isPri ? 0 : 1) < ($1.isPri ? 0 : 1) }
            let batch = Array(targets.prefix(12))
            let (translated, usedModel) = await translateBatch(texts: batch.map(\.text), cfg: cfg)
            if var j = zhJobs[vid] { j.model = usedModel; zhJobs[vid] = j }

            var anyChanged = false
            for (item, zh) in zip(batch, translated) where !zh.isEmpty {
                v.sections[item.secIdx].sentences[item.sentIdx].zh = zh
                anyChanged = true
            }
            await NativeCorpusStore.shared.updateVideo(v, persistOverride: !v.isCustomImport)
            if !anyChanged { break }
            if force { break }
        }
    }

    // MARK: - 逐句 AI 语法 / 发音 / 技巧 / 核心短语精讲卡生成

    static let grammarSystemPrompt = """
    你是资深英语口语、语法与跟读教练。为每条英文句子生成结构化精讲卡。
    严格只输出 JSON 数组，不要输出任何额外说明或 Markdown 围栏，每个元素必须是 JSON 对象，字段为：
    n（整数编号，对应输入 [n] 前缀）、
    zh（地道简体中文意译）、
    grammar（句式主干拆解：主谓宾/从句/非谓语/时态语态 + 核心搭配，<=80 字）、
    sound（具体词组的连读/弱读/失爆/重音/语调提示，<=70 字）、
    tip（口语使用场景、常见坑或高频替换表达，<=60 字）、
    keyPhrases（字符串数组，提取本句最值得记忆的 1~2 个核心短语及简短释义，例如 ["give it a shot（试一试）"]）。
    """

    func extractJSONArray(from text: String) -> [[String: Any]] {
        // 1) 剥离 Markdown 代码围栏与多余空白
        var cleanedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        cleanedText = cleanedText.replacingOccurrences(of: #"```(?:json|JSON)?\s*"#, with: "", options: .regularExpression)
        cleanedText = cleanedText.replacingOccurrences(of: #"```"#, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        func tryParseArray(_ raw: String) -> [[String: Any]]? {
            if let d = raw.data(using: .utf8),
               let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
                return arr
            }
            let noTrail = raw.replacingOccurrences(of: #",\s*([\]}])"#, with: "$1", options: .regularExpression)
            if let d = noTrail.data(using: .utf8),
               let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] {
                return arr
            }
            return nil
        }

        // 2) 直接解析顶层 JSON 数组 [...]
        if let start = cleanedText.firstIndex(of: "["), let end = cleanedText.lastIndex(of: "]"), start <= end {
            if let arr = tryParseArray(String(cleanedText[start...end])), !arr.isEmpty {
                return arr
            }
        }

        // 3) 兼容包裹对象 {"items":[...]} / {"lessons":[...]} 或单条对象 {...}
        if let start = cleanedText.firstIndex(of: "{"), let end = cleanedText.lastIndex(of: "}"), start <= end {
            let objStr = String(cleanedText[start...end])
                .replacingOccurrences(of: #",\s*([\]}])"#, with: "$1", options: .regularExpression)
            if let d = objStr.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                for key in ["items", "lessons", "cards", "data", "results"] {
                    if let arr = dict[key] as? [[String: Any]], !arr.isEmpty {
                        return arr
                    }
                }
                if dict["grammar"] != nil || dict["sound"] != nil || dict["tip"] != nil || dict["zh"] != nil {
                    return [dict]
                }
            }
        }

        // 4) 括号平衡逐对象抢救：当某一条含未转义引号或尾部截断时，仍抢救其余合法对象
        var salvaged: [[String: Any]] = []
        let chars = Array(cleanedText)
        var depth = 0
        var inString = false
        var escaped = false
        var objStart = -1
        for i in 0..<chars.count {
            let ch = chars[i]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }
            if ch == "\"" {
                inString = true
            } else if ch == "{" {
                if depth == 0 { objStart = i }
                depth += 1
            } else if ch == "}" {
                if depth > 0 {
                    depth -= 1
                    if depth == 0 && objStart >= 0 {
                        let piece = String(chars[objStart...i])
                            .replacingOccurrences(of: #",\s*([\]}])"#, with: "$1", options: .regularExpression)
                        if let d = piece.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                            salvaged.append(obj)
                        }
                        objStart = -1
                    }
                }
            }
        }
        return salvaged
    }

    private func firstString(_ obj: [String: Any], keys: [String]) -> String {
        for k in keys {
            if let s = obj[k] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            } else if let arr = obj[k] as? [Any], !arr.isEmpty {
                let joined = arr.map { String(describing: $0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }.joined(separator: "；")
                if !joined.isEmpty { return joined }
            }
        }
        return ""
    }

    private func parseSingleSentenceLesson(from raw: String, sentence: Sentence) -> [String: Any]? {
        if let first = extractJSONArray(from: raw).first {
            let g = firstString(first, keys: ["grammar", "syntax", "结构", "语法"])
            let sd = firstString(first, keys: ["sound", "pronunciation", "发音", "连读"])
            let tp = firstString(first, keys: ["tip", "tips", "技巧", "提示"])
            if !g.isEmpty || !sd.isEmpty || !tp.isEmpty {
                return first
            }
        }
        // 纯文本兜底解析（兼容部分模型遇到杂音/非标准句时拒吐 JSON 但仍给出中文说明）
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        var zh = sentence.zh
        var grammar = ""
        var sound = ""
        var tip = ""
        for line in cleaned.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { continue }
            if t.contains("译文") || t.contains("中文") {
                zh = t.replacingOccurrences(of: #"^.*?[:：]\s*"#, with: "", options: .regularExpression)
            } else if t.contains("语法") || t.contains("结构") {
                grammar = t.replacingOccurrences(of: #"^.*?[:：]\s*"#, with: "", options: .regularExpression)
            } else if t.contains("发音") || t.contains("连读") {
                sound = t.replacingOccurrences(of: #"^.*?[:：]\s*"#, with: "", options: .regularExpression)
            } else if t.contains("技巧") || t.contains("提示") || t.contains("场景") {
                tip = t.replacingOccurrences(of: #"^.*?[:：]\s*"#, with: "", options: .regularExpression)
            }
        }
        if grammar.isEmpty && sound.isEmpty && tip.isEmpty {
            grammar = String(cleaned.replacingOccurrences(of: "\n", with: " ").prefix(120))
        }
        return ["zh": zh, "grammar": grammar, "sound": sound, "tip": tip, "keyPhrases": []]
    }

    /// 极端杂音/非英文识别片段的本地确定性兜底卡：保证单句杂音绝不卡死整部长视频后续几十节。
    private func makeDeterministicLocalCard(for s: Sentence) -> AILessonCard {
        let changeSummary = s.changes.prefix(3).map { "\($0.from)（\($0.type)）" }.joined(separator: "、")
        let chunkList = s.chunks.prefix(2).filter { !$0.isEmpty }
        let words = s.text.split(whereSeparator: { $0.isWhitespace })
        let grammarNote: String
        if words.count <= 3 {
            grammarNote = "简短口语表达/感叹片段（\(words.count) 词），可直接结合上下文语境整体跟读。"
        } else {
            grammarNote = "口语自然句（\(words.count) 词）；若该句含背景噪点或识别偏差，可在练习页手动点击重生成或核对原声。"
        }
        let soundNote = changeSummary.isEmpty
            ? "注意原声重音落点与句尾自然降调，先慢速跟读再恢复原速。"
            : "重点留意：\(changeSummary)。"
        let tipNote = "本地规则自动补齐（避免长视频后台补齐被个别识别杂音卡住）。"
        return AILessonCard(
            startMs: s.startMs,
            endMs: s.endMs,
            english: s.text,
            zh: s.zh,
            grammar: grammarNote,
            sound: soundNote,
            tip: tipNote,
            keyPhrases: chunkList,
            model: "local-fallback"
        )
    }

    func generateLessonCards(for sentences: [Sentence], cfg: LLMConfig, existing: [AILessonCard],
                             onBatch: (@Sendable (Int, Int, String, [AILessonCard]) async -> Void)? = nil,
                             shouldStop: (@Sendable () async -> Bool)? = nil) async -> (cards: [AILessonCard], produced: Int, model: String, connectivityError: String?) {
        var byStart: [Int: AILessonCard] = [:]
        for c in existing { byStart[c.startMs] = c }

        let pending = sentences.filter { s in
            guard let ex = byStart[s.startMs] else { return true }
            let g = ex.grammar.trimmingCharacters(in: .whitespacesAndNewlines)
            let sd = ex.sound.trimmingCharacters(in: .whitespacesAndNewlines)
            let tp = ex.tip.trimmingCharacters(in: .whitespacesAndNewlines)
            return g.isEmpty && sd.isEmpty && tp.isEmpty
        }
        guard !pending.isEmpty else {
            return (byStart.values.sorted { $0.startMs < $1.startMs }, 0, cfg.model, nil)
        }

        var produced = 0
        var usedModel = cfg.model
        let batchSize = 4
        var anyLLMResponded = false
        var lastConnError: String? = nil

        func runOneBatch(_ batch: [Sentence]) async -> [Int: [String: Any]] {
            let prompt = batch.enumerated().map { "[\($0.offset + 1)] \($0.element.text)" }.joined(separator: "\n")
            do {
                let r = try await chat(
                    cfg: cfg, systemPrompt: Self.grammarSystemPrompt, userPrompt: prompt,
                    timeout: 150, maxTokens: 3000, temperature: 0.2, retries: 2
                )
                anyLLMResponded = true
                lastConnError = nil
                usedModel = r.model
                let arr = extractJSONArray(from: r.text)
                var map: [Int: [String: Any]] = [:]
                for (idx, item) in arr.enumerated() {
                    let rawN = item["n"] ?? item["index"] ?? item["id"]
                    let n = (rawN as? Int) ?? Int(String(describing: rawN ?? "")) ?? (idx + 1)
                    let k = n - 1
                    if k >= 0 && k < batch.count { map[k] = item }
                }
                return map
            } catch {
                lastConnError = error.localizedDescription
                return [:]
            }
        }

        func runSingleRescue(_ s: Sentence) async -> [String: Any]? {
            let singleSys = """
            你是英语口语与语法教练。请为这一句输出精简 JSON 对象（不要 Markdown 围栏），字段为：
            zh（中文意译）、grammar（句式/语法拆解 <=80 字；若原句是外语/口语拟声/识别杂音，也请简短说明）、
            sound（发音与连读要点 <=70 字）、tip（口语提示 <=60 字）、keyPhrases（0~2 个短语数组）。
            """
            do {
                let r = try await chat(
                    cfg: cfg, systemPrompt: singleSys, userPrompt: "句子：\(s.text)",
                    timeout: 90, maxTokens: 650, temperature: 0.2, retries: 2
                )
                anyLLMResponded = true
                lastConnError = nil
                usedModel = r.model
                return parseSingleSentenceLesson(from: r.text, sentence: s)
            } catch {
                lastConnError = error.localizedDescription
                return nil
            }
        }

        var offset = 0
        while offset < pending.count {
            if let stop = shouldStop, await stop() { break }
            let end = min(pending.count, offset + batchSize)
            let batch = Array(pending[offset..<end])
            var byIdx = await runOneBatch(batch)

            // Tier 2：任何在批量 JSON 中缺失或解析失败的句子，逐句单独抢救（避免单句杂音拖垮整批）
            let missingIdx = (0..<batch.count).filter { k in
                let obj = byIdx[k] ?? [:]
                let g = firstString(obj, keys: ["grammar", "syntax", "语法"])
                let sd = firstString(obj, keys: ["sound", "pronunciation", "发音"])
                let tp = firstString(obj, keys: ["tip", "tips", "技巧"])
                return g.isEmpty && sd.isEmpty && tp.isEmpty
            }
            if !missingIdx.isEmpty {
                for origK in missingIdx {
                    if let stop = shouldStop, await stop() { break }
                    if let rescued = await runSingleRescue(batch[origK]) {
                        byIdx[origK] = rescued
                    } else if !anyLLMResponded {
                        // 整条连接不可用（如 Ollama 关闭/断网），不再逐句空跑，交由上层退避重试
                        break
                    }
                }
            }

            if !anyLLMResponded && byIdx.isEmpty {
                return (byStart.values.sorted { $0.startMs < $1.startMs }, produced, usedModel, lastConnError ?? "无法连接 AI 模型服务")
            }

            for (k, s) in batch.enumerated() {
                let obj = byIdx[k] ?? [:]
                let zhVal = firstString(obj, keys: ["zh", "translation", "中文"]).isEmpty ? s.zh : firstString(obj, keys: ["zh", "translation", "中文"])
                let grammar = firstString(obj, keys: ["grammar", "syntax", "语法"])
                let sound = firstString(obj, keys: ["sound", "pronunciation", "发音"])
                let tip = firstString(obj, keys: ["tip", "tips", "技巧"])
                let kpRaw = (obj["keyPhrases"] as? [Any]) ?? (obj["phrases"] as? [Any]) ?? []
                let keyPhrases = kpRaw.compactMap { String(describing: $0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }.prefix(3).map { String($0.prefix(80)) }

                if grammar.isEmpty && sound.isEmpty && tip.isEmpty {
                    // Tier 3：模型在线但该句内容异常（如杂音/外语碎片）仍无有效输出 -> 写入本地兜底卡，绝不卡死后续小节
                    if anyLLMResponded {
                        byStart[s.startMs] = makeDeterministicLocalCard(for: s)
                        produced += 1
                    }
                    continue
                }
                if !zhVal.isEmpty { zhCache[cacheKey(s.text)] = zhVal }
                byStart[s.startMs] = AILessonCard(
                    startMs: s.startMs, endMs: s.endMs, english: s.text,
                    zh: zhVal, grammar: grammar, sound: sound, tip: tip,
                    keyPhrases: keyPhrases, model: usedModel
                )
                produced += 1
            }

            let sortedCards = byStart.values.sorted { $0.startMs < $1.startMs }
            if let onBatch {
                await onBatch(end, pending.count, usedModel, sortedCards)
            }
            offset = end
        }
        persistZhCache()
        return (byStart.values.sorted { $0.startMs < $1.startMs }, produced, usedModel, anyLLMResponded ? nil : lastConnError)
    }

    // MARK: - 可选 LLM 语义断句复核（仅返回词索引区间，绝不伪造时间轴）

    /// 对 ASR 词序列执行语义断句复核：仅输出词索引区间 `[(startIdx, endIdx)]`，
    /// 100% 沿用 ASR 词级真实 `[startMs, endMs]`，用于修复口语连读导致的“下句起句词粘到上句”。
    func reviewSentenceBreaks(tokens: [NativeWordToken], cfg: LLMConfig) async -> [(startIdx: Int, endIdx: Int)]? {
        guard tokens.count >= 10, tokens.count <= 900, cfg.isReady else { return nil }
        let sysPrompt = """
        You segment an ASR word stream into natural spoken English sentences for shadowing practice.
        Each word is shown as `index:word` (with pause hints like `[pause=720ms]` when a pause >= 300ms exists before that word).
        Rules:
        1. Return ONLY a JSON object: {"breaks": [[startIdx, endIdx], ...]} where endIdx is EXCLUSIVE.
        2. Every sentence should be 4–22 words unless an obvious short utterance ends cleanly.
        3. Never leave the first 1–2 words of the next sentence stuck at the end of the previous sentence (especially before So/But/Now/Well/Actually/Because/I think/You know).
        4. Ranges MUST be strictly contiguous, starting at the first index of the window and ending at the last index + 1, with NO overlaps and NO gaps.
        """

        let windowSize = 160
        var allRanges: [(startIdx: Int, endIdx: Int)] = []
        var offset = 0

        while offset < tokens.count {
            // 尽量在窗口末尾自然停顿/句末标点处截断窗口，避免窗口硬切半句
            var winEnd = min(tokens.count, offset + windowSize)
            if winEnd < tokens.count {
                let searchLo = max(offset + 60, winEnd - 35)
                var bestSplit = winEnd
                for k in stride(from: winEnd - 1, through: searchLo, by: -1) {
                    let prev = tokens[k - 1]
                    let cur = tokens[k]
                    let gap = cur.startMs - prev.endMs
                    let isPunct = prev.text.hasSuffix(".") || prev.text.hasSuffix("?") || prev.text.hasSuffix("!")
                    if isPunct || gap >= 500 {
                        bestSplit = k
                        break
                    }
                }
                winEnd = bestSplit
            }

            var parts: [String] = []
            for i in offset..<winEnd {
                if i > offset {
                    let gap = tokens[i].startMs - tokens[i - 1].endMs
                    if gap >= 300 {
                        parts.append("[pause=\(gap)ms]")
                    }
                }
                parts.append("\(i):\(tokens[i].text)")
            }
            let userPrompt = "Segment indices \(offset) to \(winEnd - 1) (end exclusive \(winEnd)):\n" + parts.joined(separator: " ")

            guard let res = try? await chat(
                cfg: cfg, systemPrompt: sysPrompt, userPrompt: userPrompt,
                timeout: 45, maxTokens: 900, temperature: 0.0, retries: 1
            ) else {
                return nil
            }

            guard let parsed = Self.parseBreakRanges(from: res.text, expectedStart: offset, expectedEnd: winEnd) else {
                return nil
            }
            allRanges.append(contentsOf: parsed)
            offset = winEnd
        }
        return allRanges.isEmpty ? nil : allRanges
    }

    private nonisolated static func parseBreakRanges(from raw: String, expectedStart: Int, expectedEnd: Int) -> [(startIdx: Int, endIdx: Int)]? {
        guard let lo = raw.firstIndex(of: "{"), let hi = raw.lastIndex(of: "}"), lo < hi else { return nil }
        let jsonStr = String(raw[lo...hi])
        guard let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["breaks"] as? [[Any]] else {
            return nil
        }
        var out: [(startIdx: Int, endIdx: Int)] = []
        var cursor = expectedStart
        for item in arr {
            guard item.count >= 2 else { return nil }
            let s = (item[0] as? Int) ?? Int(String(describing: item[0])) ?? -1
            let e = (item[1] as? Int) ?? Int(String(describing: item[1])) ?? -1
            guard s == cursor, e > s, e <= expectedEnd else { return nil }
            out.append((s, e))
            cursor = e
        }
        guard cursor == expectedEnd else { return nil }
        return out
    }
}
