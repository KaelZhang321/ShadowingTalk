import Foundation
import CryptoKit
import ShadowCore

/// 纯 Swift 原生腾讯云口语评测（SOE-N）WebSocket 客户端（替代 Python `soe_client.py` 与 `websocket-client`）。
/// 密钥继续保存在用户私有目录 `soe_config.json`（0600 权限），100% 兼容已有配置。
actor NativeSOEClient {
    static let shared = NativeSOEClient()

    private static let host = "soe.cloud.tencent.com"
    private static let pathPrefix = "/soe/api/"

    struct StoredConfig: Codable {
        var appId: String = ""
        var secretId: String = ""
        var secretKey: String = ""
        var engineType: String = "16k_en"
        var enabled: Bool = true
    }

    private let dataDir: URL

    init(dataDir customDir: URL? = nil) {
        if let customDir {
            self.dataDir = customDir
        } else {
            self.dataDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("ParrotShadowing/local_engine", isDirectory: true)
        }
    }

    private func configFile() -> URL {
        dataDir.appendingPathComponent("soe_config.json")
    }

    func loadStoredConfig() -> StoredConfig {
        guard let data = try? Data(contentsOf: configFile()),
              let cfg = try? JSONDecoder().decode(StoredConfig.self, from: data) else {
            return StoredConfig()
        }
        return cfg
    }

    func publicConfig() -> SOEPublicConfig {
        let c = loadStoredConfig()
        let sid = c.secretId
        let maskSid: String
        if sid.count >= 10 {
            maskSid = "\(sid.prefix(4))\(String(repeating: "*", count: max(4, sid.count - 8)))\(sid.suffix(4))"
        } else {
            maskSid = sid.isEmpty ? "" : String(repeating: "*", count: sid.count)
        }
        return SOEPublicConfig(
            configured: !c.appId.isEmpty && !c.secretId.isEmpty && !c.secretKey.isEmpty,
            enabled: c.enabled,
            appId: c.appId,
            appIdTail: String(c.appId.suffix(4)),
            secretIdMask: maskSid,
            engineType: c.engineType.isEmpty ? "16k_en" : c.engineType
        )
    }

    func updateConfig(appId: String, secretId: String, secretKey: String, enabled: Bool) -> SOEPublicConfig {
        var cur = loadStoredConfig()
        let cleanAppId = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAppId.isEmpty { cur.appId = cleanAppId }
        let cleanSid = secretId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanSid.isEmpty && !cleanSid.contains("*") { cur.secretId = cleanSid }
        let cleanKey = secretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanKey.isEmpty && !cleanKey.contains("*") { cur.secretKey = cleanKey }
        cur.enabled = enabled
        if cur.engineType.isEmpty { cur.engineType = "16k_en" }

        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        if let data = try? enc.encode(cur) {
            let p = configFile()
            try? data.write(to: p, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p.path)
        }
        return publicConfig()
    }

    // MARK: - 音频转 16kHz 16bit 单声道 PCM

    private func pcmFromAudioFile(_ path: String) async throws -> Data {
        guard FileManager.default.fileExists(atPath: path) else {
            throw APIError.http(400, "录音文件不存在：\(path)")
        }
        return try await Task.detached(priority: .userInitiated) {
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("parrot_soe_\(UUID().uuidString.prefix(8)).wav")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try NativeDrillExporter.runAfconvert(args: ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", path, tmp.path])
            return try NativeDrillExporter.readWAVPCM(url: tmp)
        }.value
    }

    /// 把本地录音转成服务端可直接解析的 16kHz / 16bit / 单声道 WAV，并返回 base64。
    func wavBase64(audioPath: String) async throws -> String {
        guard FileManager.default.fileExists(atPath: audioPath) else {
            throw APIError.http(400, "录音文件不存在：\(audioPath)")
        }
        return try await Task.detached(priority: .userInitiated) {
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("parrot_soe_remote_\(UUID().uuidString.prefix(8)).wav")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try NativeDrillExporter.runAfconvert(args: ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", audioPath, tmp.path])
            let data = try Data(contentsOf: tmp)
            guard data.prefix(4) == Data("RIFF".utf8) else {
                throw APIError.http(500, "录音转码失败：未生成有效 WAV")
            }
            return data.base64EncodedString()
        }.value
    }

    // MARK: - HMAC-SHA1 签名（与腾讯云 SOE-N 官方协议 100% 一致）

    static func buildSignedWebSocketURL(appId: String, secretId: String, secretKey: String,
                                        refText: String, engineType: String, evalMode: Int,
                                        timestamp: Int = Int(Date().timeIntervalSince1970),
                                        nonce: Int? = nil, voiceId: String = UUID().uuidString) -> URL? {
        let actualNonce = nonce ?? (timestamp + Int.random(in: 1...999))
        let params: [(String, String)] = [
            ("appid", appId),
            ("eval_mode", String(evalMode)),
            ("expired", String(timestamp + 3600)),
            ("keyword", ""),
            ("nonce", String(actualNonce)),
            ("rec_mode", "0"),
            ("ref_text", refText),
            ("score_coeff", "1.0"),
            ("secretid", secretId),
            ("sentence_info_enabled", "1"),
            ("server_engine_type", engineType),
            ("text_mode", "0"),
            ("timestamp", String(timestamp)),
            ("voice_format", "0"),
            ("voice_id", voiceId),
        ].sorted { $0.0 < $1.0 }

        let signBody = params.filter { $0.0 != "appid" }.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
        let signStr = "\(host)\(pathPrefix)\(appId)?\(signBody)"

        let key = SymmetricKey(data: Data(secretKey.utf8))
        let mac = HMAC<Insecure.SHA1>.authenticationCode(for: Data(signStr.utf8), using: key)
        let sig = Data(mac).base64EncodedString()

        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        func pct(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }

        let qs = params.map { "\($0.0)=\(pct($0.1))" }.joined(separator: "&")
        return URL(string: "wss://\(host)\(pathPrefix)\(appId)?\(qs)&signature=\(pct(sig))")
    }

    func evaluate(audioPath: String, refText: String, timeout: TimeInterval = 40) async throws -> SOEEvaluation {
        let cfg = loadStoredConfig()
        guard !cfg.appId.isEmpty, !cfg.secretId.isEmpty, !cfg.secretKey.isEmpty else {
            throw APIError.http(503, "尚未配置腾讯云口语评测密钥，请在设置页填写")
        }
        let cleanRef = refText.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRef.isEmpty else {
            throw APIError.http(400, "参考文本为空，无法评测")
        }
        let pcm = try await pcmFromAudioFile(audioPath)
        let wordCount = cleanRef.split(separator: " ").count
        let evalMode = wordCount > 28 ? 2 : 1
        let engineType = cfg.engineType.isEmpty ? "16k_en" : cfg.engineType
        guard let wsURL = Self.buildSignedWebSocketURL(
            appId: cfg.appId, secretId: cfg.secretId, secretKey: cfg.secretKey,
            refText: cleanRef, engineType: engineType, evalMode: evalMode
        ) else {
            throw APIError.badURL
        }

        // 显式禁用系统代理，避免本机 Clash/Surge 干扰腾讯云 WebSocket 长连接
        let sessionCfg = URLSessionConfiguration.ephemeral
        sessionCfg.connectionProxyDictionary = [:]
        sessionCfg.timeoutIntervalForRequest = timeout
        let session = URLSession(configuration: sessionCfg)
        let ws = session.webSocketTask(with: wsURL)
        ws.resume()
        defer {
            ws.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
        }

        // 分帧发送 200ms = 6400 字节裸 PCM
        let chunkSize = 6400
        var offset = 0
        while offset < pcm.count {
            let end = min(pcm.count, offset + chunkSize)
            let slice = pcm.subdata(in: offset..<end)
            try await ws.send(.data(slice))
            try? await Task.sleep(nanoseconds: 25_000_000)
            offset = end
        }
        try await ws.send(.string("{\"type\":\"end\"}"))

        // 接收直到 final == 1
        var lastObj: [String: Any]? = nil
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let msg = try await ws.receive()
            let rawText: String
            switch msg {
            case .string(let s): rawText = s
            case .data(let d): rawText = String(data: d, encoding: .utf8) ?? ""
            @unknown default: continue
            }
            guard !rawText.isEmpty,
                  let data = rawText.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            let code = (obj["code"] as? Int) ?? 0
            if code != 0 {
                let errMsg = String(describing: obj["message"] ?? "")
                throw APIError.http(502, "SOE 返回错误 code=\(code): \(errMsg.prefix(200))")
            }
            if obj["result"] != nil { lastObj = obj }
            if (obj["final"] as? Int) == 1 {
                lastObj = obj
                break
            }
        }
        guard let finalObj = lastObj else {
            throw APIError.http(504, "SOE 评测超时未返回最终结果")
        }
        return parseResult(finalObj, refText: cleanRef, pcmByteCount: pcm.count, evalMode: evalMode)
    }

    private func parseResult(_ obj: [String: Any], refText: String, pcmByteCount: Int, evalMode: Int) -> SOEEvaluation {
        let res = (obj["result"] as? [String: Any]) ?? [:]
        let tagNames = [0: "match", 1: "extra", 2: "missing", 3: "wrong", 4: "unrecorded"]
        var wordsOut: [SOEWordResult] = []
        for w in (res["Words"] as? [[String: Any]] ?? []) {
            let refW = String(describing: w["ReferenceWord"] ?? w["Word"] ?? "")
            let cleanW = refW.replacingOccurrences(of: #"_\d+$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let tag = (w["MatchTag"] as? Int) ?? 0
            let phones: [SOEPhoneInfo] = ((w["PhoneInfos"] as? [[String: Any]]) ?? []).prefix(12).map { ph in
                SOEPhoneInfo(
                    phone: String(describing: ph["Phone"] ?? ""),
                    refPhone: String(describing: ph["ReferencePhone"] ?? ""),
                    accuracy: (((ph["PronAccuracy"] as? Double) ?? Double((ph["PronAccuracy"] as? Int) ?? 0)) * 10).rounded() / 10,
                    stress: (ph["Stress"] as? Int) ?? 0,
                    detectedStress: (ph["DetectedStress"] as? Int) ?? 0,
                    matchTag: (ph["MatchTag"] as? Int) ?? 0
                )
            }
            let wAcc = (((w["PronAccuracy"] as? Double) ?? Double((w["PronAccuracy"] as? Int) ?? 0)) * 10).rounded() / 10
            let wFlu = ((((w["PronFluency"] as? Double) ?? Double((w["PronFluency"] as? Int) ?? 0)) * 100.0) * 10).rounded() / 10
            wordsOut.append(SOEWordResult(
                word: cleanW,
                refWord: refW,
                accuracy: wAcc,
                fluency: wFlu,
                matchTag: tag,
                tagName: tagNames[tag] ?? "match",
                beginMs: (w["MemBeginTime"] as? Int) ?? 0,
                endMs: (w["MemEndTime"] as? Int) ?? 0,
                phones: phones
            ))
        }

        func num(_ key: String) -> Double {
            if let d = res[key] as? Double { return d }
            if let i = res[key] as? Int { return Double(i) }
            return 0
        }
        let accuracy = (num("PronAccuracy") * 10).rounded() / 10
        let fluency = (num("PronFluency") * 100.0 * 10).rounded() / 10
        let completion = (num("PronCompletion") * 100.0 * 10).rounded() / 10
        let overall = (num("SuggestedScore") * 10).rounded() / 10
        let lowWords = wordsOut.filter { $0.matchTag != 1 && ($0.matchTag == 2 || $0.matchTag == 3 || $0.accuracy < 70) }.map(\.word)
        let extraWords = wordsOut.filter { $0.matchTag == 1 }.map(\.word)
        let grade = overall >= 85 ? "优秀" : (overall >= 75 ? "良好" : (overall >= 60 ? "合格" : "需加强"))
        let durSec = (Double(pcmByteCount) / 32_000.0 * 100).rounded() / 100

        return SOEEvaluation(
            ok: true,
            provider: "tencent-soe",
            refText: refText,
            overall: overall,
            accuracy: accuracy,
            fluency: fluency,
            completion: completion,
            grade: grade,
            words: wordsOut,
            lowWords: lowWords,
            extraWords: extraWords,
            durationSec: durSec,
            evalMode: evalMode
        )
    }
}
