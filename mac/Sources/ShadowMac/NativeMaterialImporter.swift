import Foundation
import AVFoundation
import ShadowCore

/// 纯 Swift 原生材料导入器（替代 Python `text_material.py` 与 B站链接导入）：
/// - TXT / Markdown / EPUB / SRT / VTT：优先用 Kokoro 自然人声（兜底 macOS `say`）逐句合成精确计时 `.m4a`；
/// - 本地音频文件：提取 `.m4a` + 外挂字幕或原生 Parakeet ANE ASR；
/// - B 站链接（BV 号）：原生 `NativeBiliClient` 下载音轨与封面 + 原生 ASR 装配课程（零 Python / yt-dlp）。
enum NativeMaterialImporter {
    static let ttsSampleRate = 24_000
    static let gapSec = 0.28

    // MARK: - 文本 / EPUB / SRT / 本地音频材料导入

    static func importMaterial(payload: [String: Any],
                               onProgress: @escaping @Sendable (Double, String, String) -> Void) async throws -> Video {
        let kind = (payload["kind"] as? String ?? "text").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawTitle = (payload["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? "导入材料 \(Dates.ymd(Dates.today()))" : String(rawTitle.prefix(90))
        let voice = (payload["voice"] as? String ?? "Samantha").trimmingCharacters(in: .whitespacesAndNewlines)
        let rate = Double((payload["rate"] as? Int) ?? 150)
        let vid = "imp_t" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(9).lowercased()
        let mediaDir = await NativeCorpusStore.shared.mediaDir
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let destM4a = mediaDir.appendingPathComponent("\(vid).m4a")

        if kind == "media" {
            return try await importLocalMediaMaterial(vid: vid, title: title, payload: payload, destM4a: destM4a, onProgress: onProgress)
        }

        // 解析待朗读句子列表
        onProgress(0.10, "解析导入材料", "正在提取英文句子…")
        var timedInputs: [(text: String, startMs: Int?)] = []
        var fixedStarts = false
        let rawText = (payload["text"] as? String) ?? ""

        if kind == "srt" || kind == "vtt" || (kind == "text" && rawText.contains("-->")) {
            let cues = NativeSubtitlePipeline.parseSRT(rawText)
            guard !cues.isEmpty else { throw APIError.http(400, "未从字幕中解析出有效时间轴（请确认是标准 SRT/VTT 格式）") }
            for c in cues {
                let pieces = NativeSubtitlePipeline.splitPlainSentences(c.text)
                if pieces.count <= 1 {
                    timedInputs.append((pieces.first ?? c.text, c.startMs))
                } else {
                    let span = max(pieces.count * 800, c.endMs - c.startMs)
                    let per = span / pieces.count
                    for (k, p) in pieces.enumerated() {
                        timedInputs.append((p, c.startMs + k * per))
                    }
                }
            }
            fixedStarts = true
        } else if kind == "epub" {
            let b64 = (payload["fileBase64"] as? String) ?? ""
            guard let data = Data(base64Encoded: b64), !data.isEmpty else {
                throw APIError.http(400, "EPUB 文件数据为空")
            }
            let plain = try extractPlainTextFromEPUB(data: data)
            timedInputs = NativeSubtitlePipeline.splitPlainSentences(plain).map { ($0, nil) }
        } else {
            timedInputs = NativeSubtitlePipeline.splitPlainSentences(rawText).map { ($0, nil) }
        }

        guard !timedInputs.isEmpty else {
            throw APIError.http(400, "未识别出可朗读的英文句子，请检查文本内容")
        }
        let limited = Array(timedInputs.prefix(1200))

        onProgress(0.20, "原生语音合成", "正在逐句合成自然朗读音频并精确计时（共 \(limited.count) 句）…")
        let timedSents = try await synthesizeTimedAudio(
            items: limited, destM4a: destM4a, voice: voice, rate: rate, fixedStarts: fixedStarts
        ) { done, tot in
            let frac = Double(done) / Double(max(1, tot))
            onProgress(0.20 + 0.65 * frac, "原生语音合成", "正在合成第 \(done)/\(tot) 句朗读音频…")
        }

        onProgress(0.88, "装配整句与小节", "正在生成词级时间轴、音变提示与小节…")
        guard var v = NativeSubtitlePipeline.assembleVideo(
            vid: vid, title: title, channel: "本机导入 · 文本/字幕",
            timedSentences: timedSents,
            captionsKind: fixedStarts ? "字幕转课 + 原生 TTS" : "文本转课 · 原生 TTS",
            audioSource: "tts"
        ) else {
            throw APIError.http(500, "课程装配失败")
        }
        v.noOriginalVideo = true
        await NativeCorpusStore.shared.registerCustomCourse(v, audioPath: destM4a.path)
        _ = await NativeLLMService.shared.startTranslateCourse(vid: vid)
        onProgress(1.0, "完成", "导入完成：共 \(v.totalSentences) 句，已生成离线朗读音频")
        return v
    }

    private static func importLocalMediaMaterial(vid: String, title: String, payload: [String: Any],
                                                 destM4a: URL,
                                                 onProgress: @escaping @Sendable (Double, String, String) -> Void) async throws -> Video {
        let fm = FileManager.default
        let work = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("parrot_media_mat_\(vid)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let fname = (payload["fileName"] as? String) ?? "media.m4a"
        let ext = URL(fileURLWithPath: fname).pathExtension.lowercased()
        let srcURL = work.appendingPathComponent("source.\(ext.isEmpty ? "m4a" : ext)")
        if let b64 = payload["fileBase64"] as? String, let data = Data(base64Encoded: b64) {
            try data.write(to: srcURL)
        } else if let path = payload["filePath"] as? String, fm.fileExists(atPath: path) {
            try fm.copyItem(atPath: path, toPath: srcURL.path)
        } else {
            throw APIError.http(400, "媒体文件数据为空")
        }

        onProgress(0.22, "提取音轨", "正在用 macOS 原生转码提取标准音轨…")
        try await Task.detached(priority: .userInitiated) {
            try NativeDrillExporter.runAfconvert(args: ["-f", "m4af", "-d", "aac", srcURL.path, destM4a.path])
        }.value

        var srtText = (payload["srt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if srtText.isEmpty, let srtPath = payload["srtPath"] as? String, !srtPath.isEmpty {
            srtText = (try? String(contentsOfFile: srtPath, encoding: .utf8)) ?? ""
        }

        var built: Video?
        if !srtText.isEmpty {
            let cues = NativeSubtitlePipeline.parseSRT(srtText)
            guard !cues.isEmpty else { throw APIError.http(400, "提供的 SRT 未解析出有效字幕") }
            built = NativeSubtitlePipeline.assembleVideo(
                vid: vid, title: title, channel: "本机导入 · 音视频",
                timedSentences: cues, captionsKind: "本地音频 + SRT", audioSource: "local"
            )
        } else {
            // 直接对源媒体文件解码 16 kHz 无压缩 PCM（避免对刚转码的 AAC 做识别产生 44ms priming 偏移）
            let analysisURL = work.appendingPathComponent("analysis_16k.wav")
            let asrInput: URL
            if (try? await LocalVideoManager.extractAnalysisWAV16k(from: srcURL, to: analysisURL)) != nil {
                asrInput = analysisURL
            } else {
                asrInput = srcURL
            }
            let asrRes = try await NativeASRService.shared.transcribeWithAnalysis(audioURL: asrInput) { p, msg in
                onProgress(p, "原生离线语音识别", msg)
            }
            built = NativeSubtitlePipeline.assembleFromWordTokens(
                vid: vid, title: title, channel: "本机导入 · 音视频",
                tokens: asrRes.tokens, captionsKind: "本地音频 · \(asrRes.engineLabel)", audioSource: "local",
                samples: asrRes.samples16k, sampleRate: asrRes.sampleRate
            )
        }
        guard var v = built else { throw APIError.http(422, "未能从音频中生成有效字幕句子") }
        v.noOriginalVideo = true
        await NativeCorpusStore.shared.registerCustomCourse(v, audioPath: destM4a.path)
        _ = await NativeLLMService.shared.startTranslateCourse(vid: vid)
        onProgress(1.0, "完成", "导入完成：共 \(v.totalSentences) 句")
        return v
    }

    // MARK: - B 站链接原生导入（零 Python / yt-dlp）

    static func importBilibiliLink(urlString: String,
                                   onProgress: @escaping @Sendable (Double, String, String) -> Void) async throws -> Video {
        guard let bvid = NativeBiliClient.extractBVID(from: urlString) else {
            throw APIError.http(400, "未能从链接中识别出有效的 B 站 BV 号")
        }
        onProgress(0.10, "解析 B 站视频信息", "正在读取 \(bvid) 标题、封面与音频直链…")
        let info = try await NativeBiliClient.shared.fetchVideoInfo(bvid: bvid)
        let vid = "imp_\(bvid)"
        let mediaDir = await NativeCorpusStore.shared.mediaDir
        let coversDir = await NativeCorpusStore.shared.coversDir
        let destM4a = mediaDir.appendingPathComponent("\(vid).m4a")
        let coverDst = coversDir.appendingPathComponent("\(vid).jpg")

        onProgress(0.20, "下载 B 站原声音频", "正在直连下载《\(info.title)》音频与封面…")
        async let coverTask: Void = NativeBiliClient.shared.downloadCover(from: info.coverURL, to: coverDst)
        try await NativeBiliClient.shared.downloadAudioToLocal(bvid: bvid, cid: info.cid, destURL: destM4a)
        _ = await coverTask

        onProgress(0.35, "原生离线识别英文字幕", "正在使用无压缩 16 kHz 分析轨与 VAD 分块生成精准词级时间轴…")
        let asrRes = try await NativeASRService.shared.transcribeWithAnalysis(audioURL: destM4a) { p, msg in
            onProgress(p, "原生离线识别英文字幕", msg)
        }
        onProgress(0.86, "装配整句与小节", "正在执行间隙约束非对称精修、波谷吸附与小节装配…")
        guard var v = NativeSubtitlePipeline.assembleFromWordTokens(
            vid: vid, title: info.title, channel: info.owner,
            tokens: asrRes.tokens, captionsKind: "B站原声 · \(asrRes.engineLabel)",
            audioSource: "bilibili", durationSecOverride: info.durationSec,
            samples: asrRes.samples16k, sampleRate: asrRes.sampleRate
        ) else {
            throw APIError.http(422, "未能从 B 站视频中识别出有效英文句子")
        }
        v.customUrl = urlString
        v.captionVersion = 2
        if FileManager.default.fileExists(atPath: coverDst.path) {
            v.thumbnail = coverDst.absoluteString
        }
        await NativeCorpusStore.shared.registerCustomCourse(v, audioPath: destM4a.path)
        _ = await NativeLLMService.shared.startTranslateCourse(vid: vid)
        onProgress(1.0, "完成", "B站课程导入完成：共 \(v.totalSentences) 句（原生直连 + 离线识别）")
        return v
    }

    // MARK: - 逐句 TTS 合成（优先 Kokoro 自然人声，回退 macOS say）

    private static func synthesizeTimedAudio(items: [(text: String, startMs: Int?)],
                                             destM4a: URL, voice: String, rate: Double, fixedStarts: Bool,
                                             onSentence: @escaping @Sendable (Int, Int) -> Void) async throws -> [NativeTimedSentence] {
        let fm = FileManager.default
        let work = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("parrot_tts_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        var combinedPCM = Data()
        var outSents: [NativeTimedSentence] = []
        let silenceBytes = Int(Double(ttsSampleRate) * gapSec) * 2
        let silenceData = Data(count: silenceBytes)
        var cursorSamples = 0
        var kokoroAvailable = true

        for (idx, item) in items.enumerated() {
            try Task.checkCancellation()
            var pcm: Data? = nil

            // 优先尝试本机 Kokoro af_heart 自然女声（24kHz 16-bit mono WAV）
            if kokoroAvailable && SpeechPolicy.systemLanguage(text: item.text, language: "en-US") == nil {
                do {
                    let wavData = try await NaturalSpeechRenderer.shared.render(item.text, rate: rate)
                    let tmpW = work.appendingPathComponent("k_\(idx).wav")
                    try wavData.write(to: tmpW)
                    pcm = try NativeDrillExporter.readWAVPCM(url: tmpW)
                } catch {
                    kokoroAvailable = false
                }
            }

            // 回退 macOS 原生 say
            if pcm == nil {
                let tmpW = work.appendingPathComponent("s_\(idx).wav")
                try await Task.detached(priority: .userInitiated) {
                    try runMacOSSay(text: item.text, voice: voice, rate: Int(rate), to: tmpW)
                }.value
                pcm = try NativeDrillExporter.readWAVPCM(url: tmpW)
            }

            guard let sentencePCM = pcm else { continue }
            let durMs = NativeDrillExporter.pcmMs(sentencePCM.count, sampleRate: ttsSampleRate)

            if fixedStarts, let wantMs = item.startMs {
                let curMs = NativeDrillExporter.pcmMs(cursorSamples * 2, sampleRate: ttsSampleRate)
                if wantMs > curMs + 40 {
                    let padBytes = (ttsSampleRate * (wantMs - curMs) / 1000) * 2
                    combinedPCM.append(Data(count: padBytes))
                    cursorSamples += padBytes / 2
                }
            }
            let stMs = NativeDrillExporter.pcmMs(cursorSamples * 2, sampleRate: ttsSampleRate)
            combinedPCM.append(sentencePCM)
            cursorSamples += sentencePCM.count / 2
            let enMs = stMs + max(200, durMs)
            outSents.append(NativeTimedSentence(text: item.text, startMs: stMs, endMs: enMs))

            if idx < items.count - 1 {
                combinedPCM.append(silenceData)
                cursorSamples += silenceBytes / 2
            }
            if idx % 3 == 0 || idx == items.count - 1 {
                onSentence(idx + 1, items.count)
            }
        }

        let combinedWav = work.appendingPathComponent("combined.wav")
        try NativeDrillExporter.writeMono16BitWAV(pcm: combinedPCM, sampleRate: ttsSampleRate, to: combinedWav)
        try await Task.detached(priority: .userInitiated) {
            try NativeDrillExporter.runAfconvert(args: ["-f", "m4af", "-d", "aac", "-b", "64000", combinedWav.path, destM4a.path])
        }.value
        return outSents
    }

    private static func runMacOSSay(text: String, voice: String, rate: Int, to wavURL: URL) throws {
        func exec(_ args: [String]) -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            p.arguments = args
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
            return p.terminationStatus
        }
        let rc = exec(["-v", voice.isEmpty ? "Samantha" : voice, "-r", String(rate), "--data-format=LEI16@\(ttsSampleRate)", "-o", wavURL.path, text])
        if rc != 0 || !FileManager.default.fileExists(atPath: wavURL.path) {
            let rc2 = exec(["-r", String(rate), "--data-format=LEI16@\(ttsSampleRate)", "-o", wavURL.path, text])
            if rc2 != 0 || !FileManager.default.fileExists(atPath: wavURL.path) {
                throw APIError.http(500, "macOS say 语音合成失败")
            }
        }
    }

    // MARK: - 原生 EPUB 解析（macOS /usr/bin/unzip + HTML 去标签）

    private static func extractPlainTextFromEPUB(data: Data) throws -> String {
        let fm = FileManager.default
        let work = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("parrot_epub_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let epubFile = work.appendingPathComponent("book.epub")
        let unpackDir = work.appendingPathComponent("unpacked", isDirectory: true)
        try data.write(to: epubFile)
        try fm.createDirectory(at: unpackDir, withIntermediateDirectories: true)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-o", "-q", epubFile.path, "-d", unpackDir.path]
        try p.run()
        p.waitUntilExit()

        guard let enumerator = fm.enumerator(at: unpackDir, includingPropertiesForKeys: nil) else {
            throw APIError.http(400, "无法读取 EPUB 内容")
        }
        var htmlFiles: [URL] = []
        for case let u as URL in enumerator {
            let ext = u.pathExtension.lowercased()
            if ext == "xhtml" || ext == "html" || ext == "htm" {
                htmlFiles.append(u)
            }
        }
        htmlFiles.sort { $0.path < $1.path }
        var texts: [String] = []
        for u in htmlFiles {
            guard let raw = try? String(contentsOf: u, encoding: .utf8) else { continue }
            var stripped = raw
                .replacingOccurrences(of: #"<script[\s\S]*?</script>"#, with: " ", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"<style[\s\S]*?</style>"#, with: " ", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"</?(p|div|h[1-6]|li|br|blockquote)[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
            stripped = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty { texts.append(stripped) }
        }
        return texts.joined(separator: "\n")
    }
}
