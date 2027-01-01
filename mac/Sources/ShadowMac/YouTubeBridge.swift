import Foundation
import ShadowCore

/// 唯一涉及 Python 的桥接层：仅在用户访问 YouTube（拉取 YouTube 字幕 / 下载 YouTube 音频或原视频 / 导入 YouTube 链接）时按需拉起 `yt_bridge.py`，用完即退出，绝不常驻进程。
actor YouTubeBridge {
    static let shared = YouTubeBridge()

    struct YouTubeMeta: Sendable {
        var videoId: String
        var title: String
        var channel: String
        var durationSec: Int
        var thumbnail: String
    }

    private var lastReachable: Bool = false
    private var lastProbeAt: Date = .distantPast

    nonisolated static func isYouTubeURL(_ raw: String) -> Bool {
        let low = raw.lowercased()
        return low.contains("youtube.com") || low.contains("youtu.be")
    }

    nonisolated static func extractVideoId(from raw: String) -> String? {
        let patterns = [
            #"(?:v=|/shorts/|/embed/|youtu\.be/)([A-Za-z0-9_-]{11})"#,
            #"^([A-Za-z0-9_-]{11})$"#,
        ]
        for pat in patterns {
            if let re = try? NSRegularExpression(pattern: pat) {
                let ns = raw as NSString
                if let m = re.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges >= 2 {
                    return ns.substring(with: m.range(at: 1))
                }
            }
        }
        return nil
    }

    func checkReachable(force: Bool = false) async -> Bool {
        if !force && Date().timeIntervalSince(lastProbeAt) < 300 {
            return lastReachable
        }
        lastProbeAt = Date()
        guard let url = URL(string: "https://www.youtube.com/") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 4)
        req.httpMethod = "HEAD"
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 500
            lastReachable = code < 500
        } catch {
            lastReachable = false
        }
        return lastReachable
    }

    private struct BridgeEnv {
        var pythonBin: String
        var scriptPath: String
        var pydepsPath: String
        var binDir: String
        var dataDir: URL
    }

    private func resolveBridgeEnv() throws -> BridgeEnv {
        let fm = FileManager.default
        let dataDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ParrotShadowing/local_engine", isDirectory: true)
        var roots: [URL] = []
        if let res = Bundle.main.resourceURL {
            roots.append(res.appendingPathComponent("local-engine", isDirectory: true))
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        roots.append(cwd.appendingPathComponent(".cache/local-engine/engine_out", isDirectory: true))
        roots.append(cwd.appendingPathComponent("mac/.cache/local-engine/engine_out", isDirectory: true))

        for root in roots {
            let py = root.appendingPathComponent("python/bin/python3").path
            let sc = root.appendingPathComponent("yt_bridge.py").path
            if fm.fileExists(atPath: py) && fm.fileExists(atPath: sc) {
                return BridgeEnv(
                    pythonBin: py,
                    scriptPath: sc,
                    pydepsPath: root.appendingPathComponent("pydeps").path,
                    binDir: root.appendingPathComponent("bin").path,
                    dataDir: dataDir
                )
            }
        }
        // 开发态兜底：直接找仓库 server/yt_bridge.py + 系统 python3
        for devScript in [
            cwd.appendingPathComponent("server/yt_bridge.py").path,
            cwd.appendingPathComponent("../server/yt_bridge.py").path,
        ] where fm.fileExists(atPath: devScript) {
            let py = fm.fileExists(atPath: "/usr/bin/python3") ? "/usr/bin/python3" : "/opt/homebrew/bin/python3"
            return BridgeEnv(pythonBin: py, scriptPath: devScript, pydepsPath: "", binDir: "/opt/homebrew/bin", dataDir: dataDir)
        }
        throw APIError.network("未找到 YouTube 按需桥接组件（yt_bridge.py），请重新安装完整应用包")
    }

    private func runBridge(args: [String], timeout: TimeInterval = 180) async throws -> [String: Any] {
        let envInfo = try resolveBridgeEnv()
        let proxySetting = AppSettings.string("shadow.localProxy")
        return try await Task.detached(priority: .userInitiated) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: envInfo.pythonBin)
            proc.arguments = [envInfo.scriptPath] + args

            var env = ProcessInfo.processInfo.environment
            let extraPath = envInfo.binDir.isEmpty ? "" : "\(envInfo.binDir):"
            env["PATH"] = "\(extraPath)/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
            if !envInfo.pydepsPath.isEmpty { env["PYTHONPATH"] = envInfo.pydepsPath }
            env["PYTHONDONTWRITEBYTECODE"] = "1"
            env.removeValue(forKey: "PYTHONHOME")
            env.removeValue(forKey: "VIRTUAL_ENV")
            env["DENO_DIR"] = envInfo.dataDir.appendingPathComponent("deno_cache").path
            env["DENO_NO_UPDATE_CHECK"] = "1"

            let proxyURL = LocalEngine.resolveProxyURL(setting: proxySetting)
            for k in ["HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy", "ALL_PROXY", "all_proxy"] {
                env.removeValue(forKey: k)
            }
            if !proxyURL.isEmpty {
                env["HTTP_PROXY"] = proxyURL
                env["HTTPS_PROXY"] = proxyURL
                env["http_proxy"] = proxyURL
                env["https_proxy"] = proxyURL
            }
            proc.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe
            try proc.run()
            proc.waitUntilExit()

            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let lines = (String(data: outData, encoding: .utf8) ?? "")
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.hasPrefix("{") && $0.hasSuffix("}") }
            if let lastJSON = lines.last,
               let jData = lastJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: jData) as? [String: Any] {
                if (obj["ok"] as? Bool) == true {
                    return obj
                }
                let detail = (obj["error"] as? String) ?? "YouTube 桥接返回错误"
                throw APIError.http(502, detail)
            }
            throw APIError.http(502, "YouTube 桥接调用失败（rc=\(proc.terminationStatus)）：\(errText.prefix(200))")
        }.value
    }

    func probe(url: String) async throws -> YouTubeMeta {
        let obj = try await runBridge(args: ["probe", url], timeout: 60)
        return YouTubeMeta(
            videoId: (obj["videoId"] as? String) ?? Self.extractVideoId(from: url) ?? UUID().uuidString.prefix(11).description,
            title: (obj["title"] as? String) ?? url,
            channel: (obj["channel"] as? String) ?? "YouTube",
            durationSec: (obj["durationSec"] as? Int) ?? 0,
            thumbnail: (obj["thumbnail"] as? String) ?? ""
        )
    }

    func fetchSubtitles(videoId: String) async -> (events: [(startMs: Int, durMs: Int, text: String)], asrWords: [NativeWordToken], source: String)? {
        guard let obj = try? await runBridge(args: ["subtitles", videoId], timeout: 45) else { return nil }
        let rawEvents = (obj["human_events"] as? [[String: Any]]) ?? []
        let events: [(startMs: Int, durMs: Int, text: String)] = rawEvents.compactMap { ev in
            let text = (ev["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return ((ev["start"] as? Int) ?? 0, (ev["dur"] as? Int) ?? 0, text)
        }
        let rawASR = (obj["asr_words"] as? [[String: Any]]) ?? []
        let asrWords: [NativeWordToken] = rawASR.compactMap { w in
            let txt = (w["w"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !txt.isEmpty else { return nil }
            let st = (w["t"] as? Int) ?? 0
            let en = (w["end"] as? Int) ?? (st + 160)
            return NativeWordToken(text: txt, startMs: st, endMs: max(st + 40, en))
        }
        guard !events.isEmpty || !asrWords.isEmpty else { return nil }
        return (events, asrWords, (obj["source"] as? String) ?? "youtube")
    }

    func downloadAudio(videoId: String, customURL: String?, destURL: URL) async throws {
        let arg = (customURL?.isEmpty == false) ? customURL! : videoId
        _ = try await runBridge(args: ["download-audio", arg, destURL.path], timeout: 360)
    }

    func downloadVideo(videoId: String, customURL: String?, destURL: URL) async throws {
        let arg = (customURL?.isEmpty == false) ? customURL! : videoId
        _ = try await runBridge(args: ["download-video", arg, destURL.path], timeout: 420)
    }

    /// 导入 YouTube 链接：仅字幕与音视频下载调用 yt_bridge.py，装配/离线识别/中文翻译全部走原生 Swift！
    func importYouTubeLink(url: String,
                           onProgress: @escaping @Sendable (Double, String, String) -> Void) async throws -> Video {
        onProgress(0.08, "解析 YouTube 视频信息", "正在通过 YouTube 桥接读取视频标题与元数据…")
        let meta = try await probe(url: url)
        let vid = "imp_\(meta.videoId)"
        let mediaDir = await NativeCorpusStore.shared.mediaDir
        let coversDir = await NativeCorpusStore.shared.coversDir
        let destM4a = mediaDir.appendingPathComponent("\(vid).m4a")
        let coverDst = coversDir.appendingPathComponent("\(vid).jpg")

        onProgress(0.20, "下载 YouTube 原声音频", "正在下载《\(meta.title)》音频…")
        try await downloadAudio(videoId: meta.videoId, customURL: url, destURL: destM4a)

        if !meta.thumbnail.isEmpty, let tu = URL(string: meta.thumbnail) {
            if let (d, _) = try? await URLSession.shared.data(from: tu), d.count > 1024 {
                try? d.write(to: coverDst, options: .atomic)
            }
        }

        onProgress(0.45, "拉取 YouTube 官方字幕", "优先拉取 YouTube 人工英文字幕与词级时间戳…")
        var built: Video?
        if let sub = await fetchSubtitles(videoId: meta.videoId), !sub.events.isEmpty {
            let timed = NativeSubtitlePipeline.alignEventsWithASR(events: sub.events, asrWords: sub.asrWords)
            built = NativeSubtitlePipeline.assembleVideo(
                vid: vid, title: meta.title, channel: meta.channel,
                timedSentences: timed, captionsKind: "YouTube 官方字幕对齐",
                audioSource: "youtube", durationSecOverride: meta.durationSec
            )
        }
        if built == nil {
            onProgress(0.50, "原生离线识别英文字幕", "未找到官方英文字幕，正在用 16 kHz PCM + VAD 生成精准逐句字幕…")
            let asrRes = try await NativeASRService.shared.transcribeWithAnalysis(audioURL: destM4a) { p, msg in
                onProgress(0.50 + p * 0.35, "原生离线识别英文字幕", msg)
            }
            built = NativeSubtitlePipeline.assembleFromWordTokens(
                vid: vid, title: meta.title, channel: meta.channel,
                tokens: asrRes.tokens, captionsKind: "YouTube 原声 · \(asrRes.engineLabel)",
                audioSource: "youtube", durationSecOverride: meta.durationSec,
                samples: asrRes.samples16k, sampleRate: asrRes.sampleRate
            )
        }
        guard var v = built else {
            throw APIError.http(422, "未能为该 YouTube 视频生成有效字幕句子")
        }
        v.customUrl = url
        v.captionVersion = 2
        if FileManager.default.fileExists(atPath: coverDst.path) {
            v.thumbnail = coverDst.absoluteString
        } else if !meta.thumbnail.isEmpty {
            v.thumbnail = meta.thumbnail
        }
        await NativeCorpusStore.shared.registerCustomCourse(v, audioPath: destM4a.path)
        _ = await NativeLLMService.shared.startTranslateCourse(vid: vid)
        onProgress(1.0, "完成", "YouTube 课程导入完成：共 \(v.totalSentences) 句")
        return v
    }
}
