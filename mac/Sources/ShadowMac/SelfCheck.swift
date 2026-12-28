import Foundation
import AVFoundation
import AppKit
import ShadowCore

/// 命令行自检模式：在 .app 包内以 `--selfcheck` 运行，验证网络、字幕、取流和 AVPlayer 真实在线播放推进。
enum SelfCheck {
    @MainActor
    static func startAsyncIfRequested() -> Bool {
        guard CommandLine.arguments.contains("--selfcheck") else { return false }
        NSApp.setActivationPolicy(.prohibited)
        Task {
            let ok = await runAll()
            print(ok ? "SELF_CHECK_RESULT=PASS" : "SELF_CHECK_RESULT=FAIL")
            fflush(stdout)
            exit(ok ? 0 : 1)
        }
        return true
    }

    @MainActor private static var failedChecks = 0

    @MainActor
    private static func check(_ cond: Bool, _ name: String, _ detail: String = "") {
        if !cond { failedChecks += 1 }
        print("[\(cond ? "PASS" : "FAIL")] \(name)\(detail.isEmpty ? "" : ": \(detail)")")
        fflush(stdout)
    }

    @MainActor
    static func runAll() async -> Bool {
        failedChecks = 0
        let localEngine = LocalEngine()
        defer { localEngine.stopSync() }
        let startedBase = await localEngine.ensureStarted()
        check(!startedBase.isEmpty && LocalEngine.isLocalhostURL(startedBase), "本机独立引擎启动并仅监听 127.0.0.1",
              startedBase.isEmpty ? localEngine.errorMessage : startedBase)
        guard !startedBase.isEmpty else { return false }
        let base = startedBase
        var allOk = true

        do {
            let _ = try await APIClient.shared.importCustomLink(base, url: "https://example.com/not-video")
            check(false, "自定义导入接口对非法平台链接返回参数错误")
        } catch let e as APIError {
            if case .http(let code, _) = e { check(code == 400, "自定义导入接口参数校验（本机接口已挂载）", "HTTP \(code)") }
            else { check(false, "自定义导入接口参数校验", e.localizedDescription) }
        } catch {
            check(false, "自定义导入接口参数校验", error.localizedDescription)
        }
        do {
            try await APIClient.shared.configureLocalLLM(base, llmBase: "", key: "", model: "")
            check(true, "本机 LLM 配置热更新接口可用", "未配置 Key 时回退本地模板")
        } catch {
            check(false, "本机 LLM 配置热更新接口可用", error.localizedDescription)
        }

        do {
            let h = try await APIClient.shared.health(base)
            check(h.ok && h.videosReady > 0, "本机引擎 /api/health", "videos=\(h.videosReady), biliMapped=\(h.biliMapped), playable=\(h.audioPlayableCount), llm=\(h.llm.configured)")
        } catch {
            check(false, "本机引擎 /api/health", error.localizedDescription)
            return false
        }

        let cat: CatalogResponse
        do {
            cat = try await APIClient.shared.catalog(base)
            check(cat.videos.count >= 100, "本机引擎 /api/catalog", "\(cat.videos.count) 门课程，meta 可播 \(cat.meta.audioPlayableCount)")
        } catch {
            check(false, "本机引擎 /api/catalog", error.localizedDescription)
            return false
        }

        guard let playLite = cat.videos.first(where: { $0.audioPlayable }) else {
            check(false, "存在可播放课程")
            return false
        }
        check(true, "选择可播课程", "\(playLite.id) 《\(playLite.title)》 source=\(playLite.audioSource)")

        do {
            let full = try await APIClient.shared.video(base, playLite.id)
            let withS = full.sections.filter { !$0.sentences.isEmpty }
            check(!withS.isEmpty, "课程全文带字幕小节", "带字幕 \(withS.count) 节 / 区间 \(full.restSections.count) 节")
            guard let sec = withS.first, let sent = sec.sentences.first else {
                check(false, "首节首句非空"); return false
            }
            check(sent.words.count > 0, "首句词级时间轴", "\(sent.text) (\(sent.words.count) 词)")

            let info = try await APIClient.shared.stream(base, playLite.id)
            guard let url = URL(string: base + info.resolvedURLPath) else {
                check(false, "代理音频 URL 合法"); return false
            }
            check(true, "取流 /api/stream 返回代理地址", url.absoluteString)

            // 1) 音频下载到本机缓存
            let tCache0 = Date()
            guard let remoteURL = URL(string: base + info.resolvedURLPath) else { throw APIError.badURL }
            let localURL = try await AudioCacheManager.shared.cachedOrDownload(vid: playLite.id, fullProxyURL: remoteURL) { _, _, _ in }
            check(true, "课程音频缓存到本机（可离线秒开）", "用时 \(String(format: "%.1f", Date().timeIntervalSince(tCache0)))s，文件 \(localURL.lastPathComponent)")

            // 2) 本地 AVPlayer 读取时长 + 精确 seek + 播放推进验证
            let asset = AVURLAsset(url: localURL)
            let dur = try await asset.load(.duration)
            let durSec = CMTimeGetSeconds(dur)
            check(durSec.isFinite && durSec > 30, "本地 AVPlayer 读取时长", String(format: "%.2f 秒", durSec))

            let player = AVPlayer(url: localURL)
            let targetSec = Double(max(0, sent.startMs)) / 1000.0
            let tSeek0 = Date()
            let seeked = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                player.seek(to: CMTime(seconds: targetSec, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { ok in
                    cont.resume(returning: ok)
                }
            }
            let seekCost = Date().timeIntervalSince(tSeek0)
            let actualSec = CMTimeGetSeconds(player.currentTime())
            check(seeked && abs(actualSec - targetSec) < 0.05, "本地 AVPlayer 精确 seek 到句首",
                  "目标 \(String(format: "%.3f", targetSec))s，实际 \(String(format: "%.3f", actualSec))s，耗时 \(String(format: "%.3f", seekCost))s")

            let tPlay0 = Date()
            player.defaultRate = 1.0
            player.play()
            var advanced = CMTimeGetSeconds(player.currentTime())
            while Date().timeIntervalSince(tPlay0) < 12 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                advanced = CMTimeGetSeconds(player.currentTime())
                if advanced > actualSec + 1.0 { break }
            }
            let playCost = Date().timeIntervalSince(tPlay0)
            let status = player.currentItem?.status.rawValue ?? -1
            check(status == 1 && advanced > actualSec + 1.0, "本地 AVPlayer 真实解码播放推进",
                  "播放后 \(String(format: "%.2f", playCost))s 内播放头推进 \(String(format: "%.3f", advanced - actualSec))s，item.status=\(status)")
            if !(status == 1 && advanced > actualSec + 1.0) { allOk = false }
            player.pause()

            // 3) SegmentPlayer 连续区间循环（AB / 单句循环核心）：真实静音播放至重复轮次 >= 2
            let loopPlayer = SegmentPlayer()
            loopPlayer.setMuted(true)
            let loopA = sent.startMs
            let loopB = min(max(sent.startMs + 450, sent.endMs), sent.startMs + 900)
            loopPlayer.prepareAndPlay(url: localURL, startMs: loopA, endMs: loopB, speed: 1.0, repeatRange: true) {}
            let tLoop0 = Date()
            while Date().timeIntervalSince(tLoop0) < 8.0 && loopPlayer.loopIteration < 2 {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            let loops = loopPlayer.loopIteration
            let stillLooping = loopPlayer.isPlaying
            loopPlayer.stop()
            check(loops >= 2 && stillLooping, "SegmentPlayer 区间连续循环（repeatRange）",
                  "区间 \(loopA)-\(loopB)ms，用时 \(String(format: "%.2f", Date().timeIntervalSince(tLoop0)))s 完成 \(loops) 轮循环")

            // 3d) v1.5.0：本机封面服务 + 本机原视频准备（Range 206 与真实视频轨解码信息）
            do {
                let cfg = URLSessionConfiguration.ephemeral
                cfg.connectionProxyDictionary = [:]
                let sess = URLSession(configuration: cfg)
                let tVid0 = Date()
                let videoRel = try await APIClient.shared.prepareLocalVideo(base, playLite.id)
                guard let vURL = URL(string: base + videoRel) else { throw APIError.badURL }
                var rReq = URLRequest(url: vURL, timeoutInterval: 30)
                rReq.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
                let (rData, rResp) = try await sess.data(for: rReq)
                let http = rResp as? HTTPURLResponse
                check(http?.statusCode == 206 && (http?.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("video/mp4") && rData.count == 1024,
                      "本机原视频落地并支持 Range 206 播放流",
                      "status=\(http?.statusCode ?? 0) type=\(http?.value(forHTTPHeaderField: "Content-Type") ?? "-") 用时 \(String(format: "%.1f", Date().timeIntervalSince(tVid0)))s")

                let vAsset = AVURLAsset(url: vURL)
                let vTracks = try await vAsset.loadTracks(withMediaType: .video)
                var hasSize = false
                if let vt = vTracks.first, let sz = try? await vt.load(.naturalSize) {
                    hasSize = sz.width > 100 && sz.height > 100
                }
                check(!vTracks.isEmpty && hasSize, "原视频文件含可解码视频轨（非纯音频冒充）",
                      "视频轨数 \(vTracks.count)")

                // 必须真正解码出像素帧（拦截 AV1 等元数据可读但本机无法解码的画面编码）
                let vItem = AVPlayerItem(asset: vAsset)
                let vo = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
                ])
                vItem.add(vo)
                let vPlayer = AVPlayer(playerItem: vItem)
                vPlayer.isMuted = true
                vPlayer.play()
                var gotFrame = false
                let tDec0 = Date()
                while Date().timeIntervalSince(tDec0) < 12 {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    let nowT = vPlayer.currentTime()
                    if let pb = vo.copyPixelBuffer(forItemTime: nowT, itemTimeForDisplay: nil), CVPixelBufferGetWidth(pb) > 100 {
                        gotFrame = true
                        break
                    }
                }
                vPlayer.pause()
                check(gotFrame, "原视频真实解码出图像像素帧（非黑屏空轨）",
                      "用时 \(String(format: "%.2f", Date().timeIntervalSince(tDec0)))s")
                if !gotFrame { allOk = false }
            } catch {
                check(false, "本机原视频准备与解码验证", error.localizedDescription)
            }

            // 3b) 本地物理区间截取（16k 单声道 PCM WAV）与 m4a 片段导出
            do {
                let clipB = min(sent.endMs, sent.startMs + 2600)
                let extracted = try await ClipExtractor.extract16kMono(source: localURL, startMs: sent.startMs, endMs: clipB, cacheKey: nil)
                let parsedWav = FileManager.default.fileExists(atPath: extracted.wavPath)
                    ? (try? Data(contentsOf: URL(fileURLWithPath: extracted.wavPath))).flatMap { AudioSignal.parseWavPCM16($0) } : nil
                let durOk = abs(extracted.durationMs - (clipB - sent.startMs)) <= 300
                check(extracted.sampleRate == 16000 && extracted.samples.count > 1000 && durOk && parsedWav?.sampleRate == 16000 && (parsedWav?.samples.count ?? 0) == extracted.samples.count,
                      "本地物理区间截取 16k 单声道 PCM（不依赖 ffmpeg）",
                      "目标 \(clipB - sent.startMs)ms，实际 \(extracted.durationMs)ms，样本数 \(extracted.samples.count)，wav=\(extracted.wavPath)")

                let expURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("parrot_selfcheck_clip_\(Int(Date().timeIntervalSince1970)).m4a")
                _ = try await ClipExtractor.exportM4A(source: localURL, startMs: sent.startMs, endMs: clipB, to: expURL)
                let expAsset = AVURLAsset(url: expURL)
                let expDur = CMTimeGetSeconds(try await expAsset.load(.duration))
                let expSize = (try? FileManager.default.attributesOfItem(atPath: expURL.path)[.size] as? Int) ?? 0
                try? FileManager.default.removeItem(at: expURL)
                let expectedSec = Double(clipB - sent.startMs) / 1000.0
                check(expSize > 500 && expDur.isFinite && abs(expDur - expectedSec) < 0.6,
                      "导出独立 m4a 原声区间片段（AVAssetExportSession）",
                      "导出时长 \(String(format: "%.3f", expDur))s / 预期 \(String(format: "%.3f", expectedSec))s，大小 \(expSize) B")

                // 3c) v1.3.1 精确切句：声学波谷边界 + 物理精剪 WAV（末尾不含切点外采样）+ 精剪片段播放器完整播完回调
                let idx0 = 0
                let nextA = sec.sentences.indices.contains(idx0 + 1) ? sec.sentences[idx0 + 1].startMs : nil
                if let exact = await SentenceClipBuilder.shared.build(source: localURL, approxA: sent.startMs, approxB: sent.endMs,
                                                                     nextA: nextA, wordCount: max(1, sent.text.split(separator: " ").count)),
                   let wavData = try? Data(contentsOf: exact.wavURL),
                   let pcm = AudioSignal.parseWavPCM16(wavData) {
                    let expectedCount = (exact.cutEndMs - exact.cutStartMs) * pcm.sampleRate / 1000
                    let tailN = min(pcm.samples.count, pcm.sampleRate * 20 / 1000)
                    let winN = min(pcm.samples.count, pcm.sampleRate * 100 / 1000)
                    func rmsDb(_ arr: ArraySlice<Float>) -> Double {
                        guard !arr.isEmpty else { return -120 }
                        let sq = arr.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(arr.count)
                        return 10 * log10(max(1e-12, sq))
                    }
                    let tailDb = rmsDb(pcm.samples.suffix(tailN))
                    var maxWinDb = -120.0
                    if pcm.samples.count >= winN, winN > 0 {
                        var i = 0
                        while i + winN <= pcm.samples.count {
                            maxWinDb = max(maxWinDb, rmsDb(pcm.samples[i..<(i + winN)]))
                            i += max(1, winN / 4)
                        }
                    }
                    check(pcm.sampleRate == 16000 && abs(pcm.samples.count - expectedCount) <= 32 && exact.cutEndMs > exact.cutStartMs + 150 && tailDb < maxWinDb - 5.0,
                          "单句物理精剪 WAV：采样数与切句区间严格一致，尾部落在低能波谷",
                          "切点 [\(exact.cutStartMs), \(exact.cutEndMs))ms（refined=\(exact.isRefined)），样本 \(pcm.samples.count)/预期 \(expectedCount)，末20ms \(String(format: "%.1f", tailDb))dB vs 峰值 \(String(format: "%.1f", maxWinDb))dB")

                    let clipPlayer = SegmentPlayer()
                    clipPlayer.setMuted(true)
                    var endFired = false
                    clipPlayer.prepareAndPlayClip(url: exact.wavURL, cutStartMs: exact.cutStartMs, cutEndMs: exact.cutEndMs,
                                                  speed: 1.0, repeatRange: false) { endFired = true }
                    let tClip0 = Date()
                    while Date().timeIntervalSince(tClip0) < Double(exact.durationMs) / 1000.0 + 3.0 && !endFired {
                        try? await Task.sleep(nanoseconds: 60_000_000)
                    }
                    let endAbs = clipPlayer.currentAbsMs
                    let durMs = exact.durationMs
                    clipPlayer.releaseAll()
                    check(endFired && !clipPlayer.isPlaying && abs(endAbs - Double(exact.cutEndMs)) < 150,
                          "prepareAndPlayClip 在精剪 WAV 末尾精确停播且不越界",
                          "用时 \(String(format: "%.2f", Date().timeIntervalSince(tClip0)))s（片段 \(durMs)ms），endAbs=\(Int(endAbs))ms / cutEnd=\(exact.cutEndMs)ms，onEnd=\(endFired)")
                } else {
                    check(false, "单句物理精剪 WAV 构建", "SentenceClipBuilder.build 返回空或 WAV 读取失败")
                }
            } catch {
                check(false, "本地物理区间截取与导出", error.localizedDescription)
                return false
            }
        } catch {
            check(false, "AVPlayer 在线流自检", error.localizedDescription)
            return false
        }

        // 词库与模板本地自检
        let deck = Deck.loadBundled()
        let info = WordResolver.resolve(deck, "schools")
        check(deck.entries == 721 && info.key == "school", "内置 Anki 词库加载与词形还原", "entries=\(deck.entries), schools→\(info.key ?? "nil")")

        // 三卡精讲：本地模板生成 + 内容哈希缓存往返 + LLM ①②③ 文本解析
        let s0 = Sentence(text: "We study English at school every day.", startMs: 1000, endMs: 3600, durMs: 2600,
                          words: [], changes: [], chunks: ["We study English", "at school", "every day"])
        let ctx = [s0.text, "Learning a language takes practice."]
        let local = LessonBuilder.localLesson(deck: deck, vid: "selfcheck", courseTitle: "自检课程", sectionN: 1, si: 0,
                                              s: s0, context: ctx, courseSentences: [s0])
        let store = LessonStore()
        store.upsert(local)
        store.upsert(local)
        let restored = LessonStore()
        if let data = store.encoded() { restored.restore(from: data) }
        check(local.cards.count == 3 && local.cards.map({ $0.kind }) == ["scene", "expression", "usage"] && restored.count == 1,
              "三卡精讲生成与缓存幂等持久化", "cards=\(local.cards.count), store=\(restored.count), tag=\(local.sourceTag)")

        let llmSample = """
        ① 场景理解
        整句译文：我们每天在学校学习英语。
        具体讲解：句首交代主体与频率。
        ② 表达拆解
        重点表达：study English
        短语含义：学习英语
        具体讲解：study 作及物动词直接接宾语。
        ③ 用法对照
        可复用句型：We ... at school.
        例句1：校园｜We study English at school.｜我们在学校学英语。
        """
        let parsedOk = LessonBuilder.parseLLM(text: llmSample, model: "selfcheck", vid: "selfcheck", courseTitle: "自检",
                                              sectionN: 1, si: 0, startMs: s0.startMs, endMs: s0.endMs, english: s0.text, context: ctx)
        check(parsedOk != nil && parsedOk?.cards.count == 3 && parsedOk?.isLLM == true,
              "LLM ①②③ 三卡协议解析", "parsedCards=\(parsedOk?.cards.count ?? 0)")

        // 短语间隔复习与导出 BOM
        let today = Dates.today()
        let pb = PhraseBook()
        let added = pb.add(english: "at school", chinese: "在学校", vid: "v", courseTitle: "c", sec: 1, si: 0,
                           startMs: 0, endMs: 1000, today: today)
        let dueNew = pb.all.first(where: { $0.id == added.id })?.isDue(today) ?? false
        pb.markReview(id: added.id, remembered: true, today: today)
        let nextDay = pb.all.first(where: { $0.id == added.id })?.nextReviewDay ?? 0
        let exported = ExportEncoder.encode(rows: [["at school", "/æt skuːl/", "在学校", "We study at school.", "", "自检", "0:01", "短语"]], format: .csv)
        check(dueNew && nextDay == today + 1 && exported.starts(with: [0xEF, 0xBB, 0xBF]),
              "短语间隔复习排期与导出 UTF-8 BOM", "nextReviewDay-今天=\(nextDay - today), BOM=\(Array(exported.prefix(3)))")

        return allOk && failedChecks == 0
    }
}
