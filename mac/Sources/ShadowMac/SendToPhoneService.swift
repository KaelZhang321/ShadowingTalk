import Foundation
import ShadowCore

/// Pushes a Mac course (subtitles, word timings, liaison annotations, pre-bundled AI notes & media)
/// straight to the user's Cloud v1 library so iPhone can download & practice offline in one tap.
actor SendToPhoneService {
    static let shared = SendToPhoneService()

    enum SendError: LocalizedError {
        case notLoggedIn
        case emptyCourse
        case missingMedia
        case server(String)

        var errorDescription: String? {
            switch self {
            case .notLoggedIn: return "请先在 Mac 端登录账号，再发送课程到手机。"
            case .emptyCourse: return "该课程还没有可用的逐句字幕小节，无法发送到手机。"
            case .missingMedia: return "未找到本机音频或视频文件，请先完成音频缓存后再发送。"
            case .server(let msg): return msg
            }
        }
    }

    func send(
        course: Video,
        aiLessons: [AILessonCard],
        accountServerBase: String,
        accountToken: String
    ) async throws -> String {
        let token = accountToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw SendError.notLoggedIn }
        guard !course.sections.isEmpty else { throw SendError.emptyCourse }

        let base = APIClient.shared.normalizeBase(accountServerBase)
        guard let baseURL = URL(string: base), !base.isEmpty else {
            throw SendError.server("云端服务地址无效：\(accountServerBase)")
        }

        // 1. Resolve per-user cloudToken via /api/auth/me (falls back to session token)
        let cloudToken = await resolveCloudToken(baseURL: baseURL, sessionToken: token) ?? token

        // 2. Sanitize material ID to satisfy Cloud v1 contract (ASCII alnum/_/-, 1..64 chars)
        let safeId = sanitizeMaterialId(course.id)

        // Index pre-bundled AI lessons by sentence text (case-insensitive)
        var lessonBySentence: [String: String] = [:]
        for card in aiLessons {
            let key = card.english.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var parts: [String] = []
            if !card.keyPhrases.isEmpty {
                parts.append("【核心词块】" + card.keyPhrases.joined(separator: " / "))
            }
            if !card.grammar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append("【语法拆解】" + card.grammar.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if !card.sound.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append("【语音连读】" + card.sound.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if !card.tip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append("【跟读建议】" + card.tip.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            let note = parts.joined(separator: "\n")
            if !key.isEmpty && !note.isEmpty {
                lessonBySentence[key] = note
            }
        }

        // 3. Build Cloud v1 manifest payload
        var sectionsPayload: [[String: Any]] = []
        for sec in course.sections {
            var sentencesPayload: [[String: Any]] = []
            var prevStart = 0
            for (idx, sent) in sec.sentences.enumerated() {
                let text = sent.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let sMs = max(prevStart, max(0, sent.startMs))
                let eMs = max(sMs + 200, sent.endMs)
                prevStart = sMs

                var obj: [String: Any] = [
                    "id": "\(sec.id)-\(idx)",
                    "text": text,
                    "startMs": sMs,
                    "endMs": eMs,
                    "durMs": max(200, sent.durMs > 0 ? sent.durMs : (eMs - sMs))
                ]
                if !sent.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    obj["translation"] = sent.zh
                }
                if !sent.words.isEmpty {
                    obj["words"] = sent.words.map { w -> [String: Any] in
                        var wo: [String: Any] = ["w": w.w, "t": max(0, w.t)]
                        if let e = w.e, e > 0 { wo["e"] = e }
                        return wo
                    }
                }
                if !sent.changes.isEmpty {
                    obj["changes"] = sent.changes.map { c -> [String: Any] in
                        ["type": c.type, "from": c.from, "to": c.to, "hint": c.hint]
                    }
                }
                if !sent.chunks.isEmpty {
                    obj["chunks"] = sent.chunks
                }
                if let note = lessonBySentence[text.lowercased()] {
                    obj["lessonNote"] = note
                }
                sentencesPayload.append(obj)
            }
            guard !sentencesPayload.isEmpty else { continue }
            var secObj: [String: Any] = [
                "id": sec.id.isEmpty ? "sec-\(sec.n)" : sec.id,
                "title": sec.startLabel.isEmpty ? "第 \(sec.n) 节" : "第 \(sec.n) 节 · \(sec.startLabel)",
                "sentences": sentencesPayload,
                "startMs": max(0, sec.startMs),
                "endMs": max(sec.startMs + 200, sec.endMs),
                "wpm": sec.wpm
            ]
            if !sec.startLabel.isEmpty { secObj["startLabel"] = sec.startLabel }
            if !sec.endLabel.isEmpty { secObj["endLabel"] = sec.endLabel }
            if !sec.level.isEmpty { secObj["level"] = sec.level }
            if !sec.difficulty.isEmpty { secObj["difficulty"] = sec.difficulty }
            if !sec.changes.isEmpty { secObj["changes"] = sec.changes }
            sectionsPayload.append(secObj)
        }
        guard !sectionsPayload.isEmpty else { throw SendError.emptyCourse }

        let manifest: [String: Any] = [
            "id": safeId,
            "title": String(course.title.prefix(500)),
            "sections": sectionsPayload
        ]

        // 4. POST /api/cloud/v1/materials
        let manifestURL = baseURL.appendingPathComponent("api/cloud/v1/materials")
        var manifestReq = URLRequest(url: manifestURL, timeoutInterval: 45)
        manifestReq.httpMethod = "POST"
        manifestReq.setValue("Bearer \(cloudToken)", forHTTPHeaderField: "Authorization")
        manifestReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        manifestReq.setValue("application/json", forHTTPHeaderField: "Accept")
        manifestReq.httpBody = try JSONSerialization.data(withJSONObject: manifest)

        let (mData, mResp) = try await URLSession.shared.data(for: manifestReq)
        let mCode = (mResp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(mCode) else {
            throw SendError.server(extractError(data: mData, code: mCode, prefix: "上传课程清单失败"))
        }

        // 5. Locate media file and PUT /api/cloud/v1/materials/<safeId>/media
        guard let media = await locateMediaFile(for: course) else {
            throw SendError.missingMedia
        }
        let mediaURL = baseURL.appendingPathComponent("api/cloud/v1/materials/\(safeId)/media")
        var mediaReq = URLRequest(url: mediaURL, timeoutInterval: 600)
        mediaReq.httpMethod = "PUT"
        mediaReq.setValue("Bearer \(cloudToken)", forHTTPHeaderField: "Authorization")
        mediaReq.setValue(media.contentType, forHTTPHeaderField: "Content-Type")
        mediaReq.setValue("application/json", forHTTPHeaderField: "Accept")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: media.url.path),
           let fileSize = attrs[.size] as? NSNumber {
            mediaReq.setValue(fileSize.stringValue, forHTTPHeaderField: "Content-Length")
        }

        let (uData, uResp) = try await URLSession.shared.upload(for: mediaReq, fromFile: media.url)
        let uCode = (uResp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(uCode) else {
            throw SendError.server(extractError(data: uData, code: uCode, prefix: "上传媒体文件失败"))
        }
        return "已发送「\(course.title)」到云端学习库，手机刷新即可下载离线跟读"
    }

    private func resolveCloudToken(baseURL: URL, sessionToken: String) async -> String? {
        let url = baseURL.appendingPathComponent("api/auth/me")
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(AccountMeResponse.self, from: data),
              let ct = decoded.cloudToken, !ct.isEmpty else {
            return nil
        }
        return ct
    }

    private func locateMediaFile(for course: Video) async -> (url: URL, contentType: String)? {
        let fm = FileManager.default
        let mediaDir = await NativeCorpusStore.shared.mediaDir
        let candidates: [(URL, String)] = [
            (mediaDir.appendingPathComponent("\(course.id).m4a"), "audio/mp4"),
            (mediaDir.appendingPathComponent("\(course.id).mp3"), "audio/mpeg"),
            (mediaDir.appendingPathComponent("\(course.id).mp4"), "video/mp4"),
            (mediaDir.appendingPathComponent("\(course.id).wav"), "audio/wav")
        ]
        for (url, ct) in candidates where fm.fileExists(atPath: url.path) {
            return (url, ct)
        }
        if course.isLocalVideo && !course.localVideoPath.isEmpty && fm.fileExists(atPath: course.localVideoPath) {
            let url = URL(fileURLWithPath: course.localVideoPath)
            let ext = url.pathExtension.lowercased()
            let ct = ext == "mp4" || ext == "m4v" ? "video/mp4" : (ext == "m4a" ? "audio/mp4" : "video/mp4")
            return (url, ct)
        }
        return nil
    }

    private func sanitizeMaterialId(_ raw: String) -> String {
        let filtered = raw.map { ch -> Character in
            if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-") {
                return ch
            }
            return "_"
        }
        let s = String(filtered).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let trimmed = String(s.prefix(64))
        return trimmed.isEmpty ? "course-\(Int(Date().timeIntervalSince1970))" : trimmed
    }

    private func extractError(data: Data, code: Int, prefix: String) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errObj = obj["error"] as? [String: Any], let msg = errObj["message"] as? String, !msg.isEmpty {
                return "\(prefix)：\(msg)"
            }
            if let detail = obj["detail"] as? String, !detail.isEmpty {
                return "\(prefix)：\(detail)"
            }
        }
        return "\(prefix)（HTTP \(code)）"
    }
}
