import Foundation
import SwiftUI
import ShadowCore


@MainActor
final class PracticeSession: ObservableObject {
    static let leadMs = 220, tailMs = 380

    let id = UUID()
    unowned let app: AppState
    let course: Video
    var section: CourseSection // 当前小节（可能为 preview 有句子节，也可能为区间泛听节）
    @Published var P: PracticeState
    @Published var loopCfg: LoopConfig

    // 播放与音频源
    let player = SegmentPlayer()
    let recorder = MicRecorder()
    let preview = AudioPreviewPlayer()
    let urlPreview = SegmentPlayer() // 独立的原声试听播放器，不干扰七步步骤机
    @Published var proxyPath: String = ""
    @Published var streamReady = false
    @Published var streamPreparing = false
    @Published var streamFailed: String?
    @Published var localAudioURL: URL?
    @Published var cacheFraction: Double = 0
    @Published var cacheText: String = ""
    @Published var cacheDone = false

    // 字幕与状态
    @Published var ccOn: Bool
    @Published var speed: Float = 1.0
    @Published var lapLabel: String = ""
    @Published var statusBanner: String = ""
    @Published var hardChecked: Set<Int> = []

    // 弹窗/面板
    @Published var selectedWord: WordCardContext?
    @Published var showLoopSheet = false
    @Published var aiSheetOpen = false
    @Published var aiSections: [AISection] = []
    @Published var aiTag: String = AiTemplates.TAG_LOCAL
    @Published var aiPromptText: String = ""
    @Published var aiShowPrompt = false
    @Published var aiLoading = false
    @Published var aiErr: String = ""

    // 录音评分结果与小结
    @Published var lastScore: ShadowScore.Result?
    @Published var summaryOpen = false
    @Published var nextSectionCandidate: CourseSection?

    // 区间泛听（针对 restSections 无句子正文的区间）
    @Published var segLoopCount = 0
    @Published var segInfiniteLoop = true

    private var scheduleTask: Task<Void, Never>?
    private var epoch = 0
    private var replayOnce = false
    private var shadowPending = false
    private var hardChain: [Int] = []
    private var hardChainPos = 0
    private var focusTimer: Timer?
    private var focusSecondsAccum = 0

    init(app: AppState, full: Video, section: CourseSection, resumeS: Int = 0, quick: Bool = false) {
        self.app = app
        self.course = full
        self.section = section
        let initialS = min(max(0, resumeS), max(0, section.sentences.count - 1))
        var p = PracticeState(s: initialS, step: 0)
        if quick { p.resetQuick(s: initialS) } else { p.reset(s: initialS, step: 0) }
        p.speed = 1.0
        self.P = p
        self.ccOn = p.cc
        self.loopCfg = app.progress.loopCfg
    }

    var sentences: [Sentence] { section.sentences }
    var curSentence: Sentence? {
        guard !sentences.isEmpty, (0..<sentences.count).contains(P.s) else { return nil }
        return sentences[P.s]
    }
    var secWpm: Int { section.wpm > 0 ? section.wpm : course.wpm }
    var stepLabel: String { P.quick ? Steps.quickName(P.step) : Steps.name(P.step, loopCfg) }
    var primaryButtonTitle: String {
        if streamFailed != nil && !streamReady { return "重试音频" }
        if P.recording { return "结束并评分" }
        if Steps.USER[P.step] {
            if P.step == 6 { return "开始跟读评分" }
            return P.step == 3 ? "完成原文理解，继续" : "完成难点单练，继续"
        }
        if player.isPlaying { return "暂停原声" }
        return P.paused ? "继续播放" : "播放本句"
    }

    func onEnter() {
        startFocusTimer()
        Task { await ensureStreamAndStart() }
    }

    func stopAll() {
        scheduleTask?.cancel(); scheduleTask = nil
        focusTimer?.invalidate(); focusTimer = nil
        flushFocus()
        if recorder.isRecording { _ = recorder.stop() }
        P.recording = false
        player.releaseAll()
        urlPreview.stop()
        preview.stop()
        app.saveLastSession(LastSession(vid: course.id, sec: section.n, s: P.s, step: P.step, quick: P.quick, isRest: false, restIndex: 0))
        app.saveStudyNow()
    }

    func suspendAudioOnBackground() {
        // 切走标签页时暂停原声；录音中的不打断用户操作
        if player.isPlaying { pausePlayback() }
        app.saveStudyNow()
    }

    private func startFocusTimer() {
        focusTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.player.isPlaying || self.recorder.isRecording {
                    self.focusSecondsAccum += 1
                    if self.focusSecondsAccum >= 10 { self.flushFocus() }
                }
            }
        }
    }

    private func flushFocus() {
        if focusSecondsAccum > 0 {
            app.addFocus(seconds: focusSecondsAccum)
            focusSecondsAccum = 0
        }
    }

    // MARK: - 取流

    func ensureStreamAndStart() async {
        if streamReady, !proxyPath.isEmpty {
            startCachingAudio(proxyPath: proxyPath)
            if P.isUserStep || !sentences.isEmpty { startStep() }
            else { startSegmentLap() }
            return
        }
        if streamPreparing { return }
        streamPreparing = true
        streamFailed = nil
        lapLabel = "正在在线取流…"
        do {
            let info = try await APIClient.shared.stream(app.baseURL, course.id)
            proxyPath = info.resolvedURLPath
            streamReady = true
            streamPreparing = false
            lapLabel = ""
            startStep()
            startCachingAudio(proxyPath: info.resolvedURLPath)
        } catch {
            streamPreparing = false
            streamReady = false
            let msg = error.localizedDescription
            streamFailed = msg
            lapLabel = ""
            app.showToast("音频源暂不可用：\(msg)")
        }
    }

    func retryStream() {
        streamReady = false
        Task { await ensureStreamAndStart() }
    }

    func startCachingAudio(proxyPath: String) {
        if localAudioURL != nil { return }
        if let cached = localCacheHit() {
            localAudioURL = cached; cacheDone = true; cacheFraction = 1
            cacheText = "已使用本机音频缓存"
            return
        }
        let vid = course.id
        let appRef = app
        Task { [weak self] in
            guard let self, let remote = appRef.audioProxyURL(proxyPath) else { return }
            do {
                let local = try await AudioCacheManager.shared.cachedOrDownload(vid: vid, fullProxyURL: remote) { [weak self] frac, written, total in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        self.cacheFraction = frac
                        let mb = Double(written) / (1024 * 1024)
                        if let t = total {
                            self.cacheText = String(format: "正在缓存课程音频到本机… %.1f / %.1f MB", mb, Double(t) / (1024 * 1024))
                        } else {
                            self.cacheText = String(format: "正在缓存课程音频… 已下载 %.1f MB", mb)
                        }
                    }
                }
                self.localAudioURL = local
                self.cacheDone = true
                self.cacheFraction = 1
                self.cacheText = "本机音频已就绪（句子秒开，可离线循环）"
                // 若当时因为远端缓冲卡住，缓存好后立即切到本地文件重播当前步
                if self.P.playing && !self.P.recording {
                    self.player.releaseAll()
                    self.startStep()
                }
            } catch {
                self.cacheText = "后台缓存未完成（不影响在线流播放）：\(error.localizedDescription)"
            }
        }
    }

    private func localCacheHit() -> URL? {
        // 同步直接查缓存目录（与 AudioCacheManager 目录规则一致）
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ParrotShadowing/audio/\(course.id).m4a")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: caches.path),
           let size = attrs[.size] as? Int, size > 32_768 { return caches }
        return nil
    }

    private func effectiveAudioURL() -> URL? {
        if let l = localAudioURL { return l }
        if let hit = localCacheHit() { localAudioURL = hit; return hit }
        return proxyPath.isEmpty ? nil : app.audioProxyURL(proxyPath)
    }

    private func playRange(startMs: Int, endMs: Int, onEnd: @escaping () -> Void) {
        guard let url = effectiveAudioURL() else {
            app.showToast("音频尚未就绪")
            return
        }
        let lead = min(Self.leadMs, max(0, startMs))
        let s0 = max(0, startMs - lead)
        let e0 = max(s0 + 300, endMs + Self.tailMs)
        P.playing = true; P.paused = false; P.recording = false
        player.prepareAndPlay(url: url, startMs: s0, endMs: e0, speed: speed) { [weak self] in
            guard let self else { return }
            self.handleLapEndCallback()
        }
    }

    private func handleLapEndCallback() {
        P.playing = false; P.paused = false
        if shadowPending {
            shadowPending = false
            beginRecordingNow()
            return
        }
        if replayOnce {
            if !hardChain.isEmpty, playNextHardInChainIfNeeded() { return }
            replayOnce = false
            P.paused = false
            if !P.isUserStep {
                // 用户在自动步骤点了「重听」，播完后继续当前步骤遍数循环
                schedule(afterMs: 250) { [weak self] in self?.playCurrentLap() }
            }
            return
        }
        onLapComplete()
    }

    private func schedule(afterMs: Int, _ work: @escaping () -> Void) {
        scheduleTask?.cancel()
        let myEpoch = epoch
        scheduleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(afterMs) * 1_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.epoch == myEpoch else { return }
                work()
            }
        }
    }

    // MARK: - 步骤机驱动

    func startStep() {
        guard !section.sentences.isEmpty else { startSegmentLap(); return }
        epoch += 1
        scheduleTask?.cancel()
        replayOnce = false
        shadowPending = false
        hardChain = []; hardChainPos = 0
        player.pause()
        P.playing = false; P.paused = false; P.recording = false
        ccOn = Steps.CC[P.step]
        P.cc = ccOn
        P.elapsedMs = 0

        if P.isUserStep {
            P.resetForStep()
            if P.step == 6 { lapLabel = "点「跟读评分」或按 S 开始录音" }
            else { lapLabel = P.step == 3 ? "勾选难读句子后点「继续」，或直接按空格" : "单练标记句后点「继续」" }
            return
        }
        let need = P.needLoops(loopCfg)
        lapLabel = "第 \(min(need, P.repeatCount + 1)) / \(need) 遍"
        playCurrentLap()
    }

    private var lapStepShort: String { P.quick ? Steps.quickName(P.step) : Steps.shortName(P.step) }

    private func playCurrentLap() {
        guard let s = curSentence else { return }
        let need = P.needLoops(loopCfg)
        lapLabel = "\(lapStepShort) · 第 \(min(max(1, need), P.repeatCount + 1)) / \(max(1, need)) 遍"
        playRange(startMs: s.startMs, endMs: s.endMs) {}
    }

    private func onLapComplete() {
        let wasStep = P.step
        let need = P.needLoops(loopCfg)
        let act = P.onLapComplete(loopCfg)
        // 状态机已立即推进 P.step / repeatCount，字幕与标签同步立即对齐，避免过渡期文案错位
        P.cc = Steps.CC[P.step]
        ccOn = P.cc
        switch act {
        case PracticeState.ACT_RELOOP:
            lapLabel = "\(lapStepShort) · 第 \(P.repeatCount + 1) / \(max(1, need)) 遍"
            schedule(afterMs: 420) { [weak self] in self?.playCurrentLap() }
        case PracticeState.ACT_NEXT_STEP:
            saveProgressSnapshot()
            lapLabel = "即将进入「\(lapStepShort)」…"
            schedule(afterMs: 850) { [weak self] in
                guard let self else { return }
                self.startStep()
            }
        default:
            saveProgressSnapshot()
            app.markSectionDone(course.id, section.n)
            nextSectionCandidate = app.findNextSectionInFull(course, afterN: section.n)
            schedule(afterMs: 350) { [weak self] in
                self?.summaryOpen = true
            }
        }
        _ = wasStep
    }

    /// 无音频时的纯字幕手动推进（不假装播放了原声）
    func advanceManualSubtitleOnly() {
        guard !P.isUserStep else { return }
        _ = P.onLapComplete(loopCfg)
        // 自动步在无音频时一路推进到下一个用户确认步
        while !P.isUserStep && P.step < 6 {
            let act = P.onLapComplete(loopCfg)
            if act == PracticeState.ACT_NEXT_STEP || act == PracticeState.ACT_FINISH { break }
        }
        ccOn = Steps.CC[P.step]
        lapLabel = "无音频字幕练习 · 已推进到「\(stepLabel)」"
        if P.step >= 6 { app.markSectionDone(course.id, section.n); nextSectionCandidate = app.findNextSectionInFull(course, afterN: section.n); summaryOpen = true }
    }

    func handlePrimary() {
        if !streamReady {
            retryStream()
            return
        }
        if P.recording { finishRecordingAndScore(); return }
        if Steps.USER[P.step] {
            if P.step == 6 { startShadowRecording() }
            else { confirmHardAndContinue() }
            return
        }
        togglePlay()
    }

    func togglePlay() {
        if P.recording { finishRecordingAndScore(); return }
        if player.isPlaying {
            pausePlayback()
            return
        }
        if P.paused && !player.isSeeking && !player.isPreparing {
            resumePausedLap()
            return
        }
        epoch += 1
        scheduleTask?.cancel()
        scheduleTask = nil
        P.paused = false
        playCurrentLap()
    }

    private func resumePausedLap() {
        guard let s = curSentence, let url = effectiveAudioURL() else { playCurrentLap(); return }
        let s0 = max(0, s.startMs - min(Self.leadMs, max(0, s.startMs)))
        let e0 = max(s0 + 300, s.endMs + Self.tailMs)
        let pos = Int(player.currentAbsMs)
        // 断点仍在当前句区间内则精确从断点继续；若暂停发生在遍间空档则重播当前遍
        if pos >= s0 + 60 && pos < e0 - 180 {
            P.paused = false; P.playing = true
            player.prepareAndPlay(url: url, startMs: pos, endMs: e0, speed: speed) { [weak self] in
                self?.handleLapEndCallback()
            }
        } else {
            P.paused = false
            playCurrentLap()
        }
    }

    func pausePlayback() {
        // 取消遍间/步间待执行的延迟任务，防止暂停后 420ms 又自动响起
        epoch += 1
        scheduleTask?.cancel()
        scheduleTask = nil
        player.pause()
        P.playing = false; P.paused = true
        if !P.isUserStep { lapLabel = "\(lapStepShort) · 已暂停" }
    }

    func replay() {
        guard !P.recording else { app.showToast("录音中，先结束录音再重听"); return }
        guard streamReady else { retryStream(); return }
        if section.sentences.isEmpty {
            startSegmentLap()
            return
        }
        guard let s = curSentence else { return }
        epoch += 1
        scheduleTask?.cancel()
        replayOnce = true
        shadowPending = false
        app.showToast("重听当前句")
        playRange(startMs: s.startMs, endMs: s.endMs) {}
    }

    func nextSentence() {
        guard !sentences.isEmpty else { return }
        if P.recording { app.showToast("录音中，先结束录音"); return }
        epoch += 1
        scheduleTask?.cancel()
        shadowPending = false; replayOnce = false
        preview.stop()
        P.nextSentence(sentences.count)
        ccOn = Steps.CC[P.step]
        saveProgressSnapshot()
        startStep()
    }

    func prevSentence() {
        guard !sentences.isEmpty else { return }
        if P.recording { app.showToast("录音中，先结束录音"); return }
        epoch += 1
        scheduleTask?.cancel()
        shadowPending = false; replayOnce = false
        preview.stop()
        P.prevSentence(sentences.count)
        ccOn = Steps.CC[P.step]
        saveProgressSnapshot()
        startStep()
    }

    func jumpToSentence(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        epoch += 1; scheduleTask?.cancel()
        shadowPending = false; replayOnce = false
        preview.stop()
        P.s = idx; P.repeatCount = 0; P.elapsedMs = 0; P.recording = false
        P.cc = Steps.CC[P.step]; ccOn = P.cc
        saveProgressSnapshot()
        startStep()
    }

    func jumpToStep(_ target: Int) {
        if P.recording { finishRecordingAndScore() }
        guard (0..<7).contains(target) else { return }
        epoch += 1; scheduleTask?.cancel()
        if P.quick && Steps.quickIndex(target) < 0 {
            // 快练模式点到快练之外的步骤时切回完整七步
            P.quick = false
        }
        P.jumpStep(target)
        summaryOpen = false
        ccOn = P.cc
        saveProgressSnapshot()
        startStep()
    }

    func toggleQuickMode() {
        epoch += 1; scheduleTask?.cancel()
        if !P.quick {
            P.resetQuick(s: P.s)
            app.showToast("已切换「快练 3 步」：盲听 → 同步朗读 → 录音对比")
        } else {
            P.reset(s: P.s, step: 0)
            app.showToast("已切回完整七步法")
        }
        ccOn = P.cc
        saveProgressSnapshot()
        startStep()
    }

    func setSpeed(_ v: Float) {
        speed = v
        P.speed = v
        player.updateRate(v)
    }

    func updateLoopCfg(_ cfg: LoopConfig) {
        loopCfg = cfg
        app.progress.loopCfg = cfg
        app.notifyStudyChange()
        if !P.isUserStep, streamReady, !sentences.isEmpty {
            P.repeatCount = 0
            lapLabel = "已调整遍数：每步共 \(cfg.total) 遍"
        }
    }

    func initHardChecked() {
        // 默认预选带显式音变标记的句子，方便直接进入难点单练
        var pre = Set<Int>()
        for (i, s) in sentences.enumerated() where !s.changes.isEmpty { pre.insert(i) }
        if pre.isEmpty { pre = Set(sentences.indices) }
        hardChecked = pre
    }

    func confirmHardAndContinue() {
        epoch += 1; scheduleTask?.cancel()
        P.hardDone()
        P.cc = Steps.CC[P.step]; ccOn = P.cc
        saveProgressSnapshot()
        startStep()
    }

    /// 第 6 步（单练难点）：重播勾选的难点句（依次播一遍）
    func playMarkedHardSentences() {
        let indices = hardChecked.sorted().filter { (0..<sentences.count).contains($0) }
        guard !indices.isEmpty else { app.showToast("请先勾选要单练的句子"); return }
        guard streamReady else { retryStream(); return }
        epoch += 1; scheduleTask?.cancel()
        hardChain = indices
        hardChainPos = 0
        let s = sentences[hardChain[hardChainPos]]
        P.s = hardChain[hardChainPos]
        hardChainPos += 1
        replayOnce = true // 不触发步骤机自动遍数推进，由 hardChain 串完所有勾选句后停在当前用户步骤
        playRange(startMs: s.startMs, endMs: s.endMs) {}
    }

    private func playNextHardInChainIfNeeded() -> Bool {
        guard hardChainPos < hardChain.count else {
            hardChain.removeAll(); hardChainPos = 0
            return false
        }
        let s = sentences[hardChain[hardChainPos]]
        P.s = hardChain[hardChainPos]
        hardChainPos += 1
        playRange(startMs: s.startMs, endMs: s.endMs) {}
        return true
    }

    private func saveProgressSnapshot() {
        app.saveLastSession(LastSession(vid: course.id, sec: section.n, s: P.s, step: P.step, quick: P.quick, isRest: false, restIndex: 0))
    }

    // MARK: - 跟读录音与评分

    func startShadowRecording() {
        if P.recording { finishRecordingAndScore(); return }
        guard !sentences.isEmpty, let s = curSentence else { return }

        Task {
            var granted = MicRecorder.micPermissionStatus == .authorized
            if !granted { granted = await MicRecorder.requestMicPermission() }
            if !granted {
                app.showToast("未获得麦克风权限，请前往「系统设置 → 隐私与安全性 → 麦克风」开启")
                return
            }
            if recorder.isRecording { _ = recorder.stop() }
            player.pause()
            P.playing = false; P.paused = false
            preview.stop()

            // 若当前不在第 7 步，切换到第 7 步语义（与 TV beginRecording 一致）
            if P.step != 6 { P.jumpStep(6); ccOn = Steps.CC[6] }
            epoch += 1; scheduleTask?.cancel()
            shadowPending = true

            if streamReady, !proxyPath.isEmpty {
                // 先播一遍原声，播完自动开始录音（Mac 上也可直接开始录，这里提供清晰流程）
                lapLabel = "先听原声，播完自动开始你的跟读录音…"
                playRange(startMs: s.startMs, endMs: s.endMs) {}
            } else {
                beginRecordingNow()
            }
        }
    }

    /// 跳过听原声，立刻开口录（跟读录音中的快捷入口）
    func startRecordingImmediately() {
        guard !sentences.isEmpty else { return }
        Task {
            var granted = MicRecorder.micPermissionStatus == .authorized
            if !granted { granted = await MicRecorder.requestMicPermission() }
            guard granted else { app.showToast("请先授予麦克风权限"); return }
            player.pause(); P.playing = false
            beginRecordingNow()
        }
    }

    private func beginRecordingNow() {
        shadowPending = false
        player.pause()
        preview.stop()
        P.beginRecording()
        P.cc = true; ccOn = true
        if let err = recorder.start(maxSeconds: 30) {
            P.endRecording()
            lapLabel = err
            app.showToast(err)
            return
        }
        lapLabel = "正在录音… 念完后点「结束并评分」（或按 S / 空格）"
    }

    func finishRecordingAndScore() {
        guard recorder.isRecording || P.recording else { return }
        let r = recorder.stop()
        P.endRecording()
        guard let r, r.ok, let s = curSentence else {
            lapLabel = r?.error ?? "录音未完成"
            app.showToast(lapLabel)
            return
        }
        var sc = ShadowScore.score(s: s, recDurMs: r.durMs, onsetMs: r.onsetMs,
                                   avgDb: r.avgDb, peakDb: r.peakDb, pauseRatioIn: r.pauseRatio, env: r.env)
        sc.recPath = r.path
        lastScore = sc
        app.progress.recordScore(ScoreRecord(date: Dates.ymd(Dates.today()), vid: course.id,
                                             sentence: s.text, total: sc.total, grade: sc.grade,
                                             rhythm: sc.rhythm, complete: sc.complete,
                                             fluency: sc.fluency, volume: sc.volume, onset: sc.onset))
        app.notifyStudyChange()
        lapLabel = sc.valid ? "跟读评分完成：\(sc.total) 分 · \(sc.grade)" : "未检测到人声 · 可重新录音"
        saveProgressSnapshot()
    }

    // MARK: - 单词与 AI

    func tapWord(_ wordText: String, wordIdx: Int, sentIdx: Int) {
        guard let s = curSentence else { return }
        // 播放中点词不打断流程；暂停播放方便查看单词（原生 Mac 行为）
        if player.isPlaying { pausePlayback() }
        selectedWord = WordCardContext(raw: wordText, ctxS: s, ctxSi: sentIdx, ctxWi: wordIdx)
        _ = wordIdx
    }

    func aiExplainSentence() {
        guard let s = curSentence else { return }
        aiSections = AiTemplates.sentSections(deck: app.deck, s: s, secWpm: secWpm)
        aiTag = AiTemplates.TAG_LOCAL
        aiPromptText = AiTemplates.sentPrompt(s: s)
        aiErr = ""
        aiShowPrompt = false
        aiSheetOpen = true
        if app.health?.llm.configured == true {
            aiLoading = true
            Task {
                do {
                    let r = try await APIClient.shared.ai(app.baseURL, kind: "sent", prompt: aiPromptText)
                    if let text = r.text, !text.isEmpty {
                        let parsed = AiTemplates.splitLlm(word: false, text: text)
                        if !parsed.isEmpty {
                            aiSections = parsed
                            aiTag = AiTemplates.tagLlm(r.model)
                        }
                    }
                } catch {
                    aiErr = "LLM 调用失败，已回退本地模板：\(error.localizedDescription)"
                }
                aiLoading = false
            }
        }
    }

    func switchToSection(_ target: CourseSection) {
        stopAll()
        let newS = PracticeSession(app: app, full: course, section: target, resumeS: 0, quick: false)
        app.activePractice = newS
        app.saveLastSession(LastSession(vid: course.id, sec: target.n, s: 0, step: 0, quick: false, isRest: false, restIndex: 0))
        newS.onEnter()
    }

    func switchToRestSection(_ rest: CourseSection) {
        stopAll()
        let fullSec = CourseSection(id: rest.id, n: rest.n, startMs: rest.startMs, endMs: rest.endMs,
                              startLabel: rest.startLabel, endLabel: rest.endLabel,
                              durationSec: rest.durationSec, sentenceCount: rest.sentenceCount,
                              wpm: rest.wpm, level: rest.level, levelBasis: rest.levelBasis,
                              difficulty: rest.difficulty, changes: rest.changes, sentences: [])
        let newS = PracticeSession(app: app, full: course, section: fullSec, resumeS: 0, quick: false)
        app.activePractice = newS
        newS.onEnter()
    }

    // MARK: - 区间泛听（无句子全文的 restSections）

    func startSegmentLap() {
        guard streamReady else { Task { await ensureStreamAndStart() }; return }
        let s0 = section.startMs, e0 = max(s0 + 1000, section.endMs)
        segLoopCount += 1
        lapLabel = segInfiniteLoop ? "区间循环第 \(segLoopCount) 遍 · \(Fmt.fmtMs(s0))–\(Fmt.fmtMs(e0))" : "区间播放中 · \(Fmt.fmtMs(s0))–\(Fmt.fmtMs(e0))"
        player.prepareAndPlay(url: effectiveAudioURL()!, startMs: s0, endMs: e0, speed: speed) { [weak self] in
            guard let self else { return }
            self.P.playing = false; self.P.paused = false
            if self.segInfiniteLoop {
                self.schedule(afterMs: 600) { [weak self] in self?.startSegmentLap() }
            } else {
                self.lapLabel = "本段播放完成 · \(Fmt.fmtMs(s0))–\(Fmt.fmtMs(e0))"
            }
        }
    }

    func toggleSegmentPlay() {
        if player.isPlaying { pausePlayback() }
        else if P.paused { P.paused = false; player.resume() }
        else { startSegmentLap() }
    }

    func markRestDone() {
        app.markSectionDone(course.id, section.n)
        app.showToast("已标记第 \(section.n) 节完成")
    }
}

extension PracticeSession {
    /// 独立试听某句原声（或指定时间范围），不影响步骤机进度
    func previewSentenceAudio(_ s: Sentence) {
        guard streamReady, let url = effectiveAudioURL() else {
            app.showToast("音频尚未就绪，请先重试取流")
            return
        }
        if urlPreview.isPlaying { urlPreview.pause(); return }
        urlPreview.prepareAndPlay(url: url, startMs: s.startMs, endMs: s.endMs, speed: 1.0) {}
    }

    func previewRangeAudio(startMs: Int, endMs: Int) {
        guard streamReady, let url = effectiveAudioURL() else {
            app.showToast("音频尚未就绪，请先重试取流")
            return
        }
        urlPreview.prepareAndPlay(url: url, startMs: startMs, endMs: endMs, speed: speed) {}
    }
}
