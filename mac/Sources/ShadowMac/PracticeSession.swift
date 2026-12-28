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
    @Published var mode: PracticeMode

    // 自由精听工作台状态（参考 shadowing-english）
    @Published var subMode: SubtitleDisplayMode = .english
    @Published var fontSize: Double = 28
    @Published var rightTab: Int = 0 // 0 逐句 / 1 全文 / 2 精讲
    @Published var loopCurrentSentence = false
    @Published var abA: Int?
    @Published var abB: Int?
    @Published var abLoopOn = false

    // 三卡精讲
    @Published var activeLesson: IntensiveLesson?
    @Published var lessonLoading = false
    @Published var lessonError = ""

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

    init(app: AppState, full: Video, section: CourseSection, resumeS: Int = 0, quick: Bool = false, mode: PracticeMode = .sevenStep) {
        self.app = app
        self.course = full
        self.section = section
        self.mode = section.sentences.isEmpty ? .freeListen : mode
        let initialS = min(max(0, resumeS), max(0, section.sentences.count - 1))
        var p = PracticeState(s: initialS, step: 0)
        if quick { p.resetQuick(s: initialS) } else { p.reset(s: initialS, step: 0) }
        p.speed = Float(app.prefs.defaultSpeed)
        self.loopCfg = app.progress.loopCfg
        self.P = p
        let initialCc = mode == .freeListen ? (app.prefs.defaultSubtitleMode != .hidden) : p.cc
        self.ccOn = initialCc
        p.cc = initialCc
        self.P.cc = initialCc
        self.subMode = initialCc ? (mode == .freeListen ? app.prefs.defaultSubtitleMode : .english) : .hidden
        self.fontSize = app.prefs.fontSize
        self.speed = Float(app.prefs.defaultSpeed)
        if let cached = self.curSentence.flatMap({ s -> IntensiveLesson? in
            app.lessonStore.lesson(id: LessonBuilder.sourceID(vid: full.id, startMs: s.startMs, endMs: s.endMs,
                                                              english: s.text, context: self.contextAround(initialS)))
        }) {
            self.activeLesson = cached
        }
    }

    var sentences: [Sentence] { section.sentences }
    var curSentence: Sentence? {
        guard !sentences.isEmpty, (0..<sentences.count).contains(P.s) else { return nil }
        return sentences[P.s]
    }
    var secWpm: Int { section.wpm > 0 ? section.wpm : course.wpm }
    var stepLabel: String { P.quick ? Steps.quickName(P.step) : Steps.name(P.step, loopCfg) }
    var primaryButtonTitle: String {
        if mode == .freeListen {
            if streamFailed != nil && !streamReady { return "重试音频" }
            if P.recording { return "结束并评分" }
            if abLoopOn { return player.isPlaying ? "暂停 AB 循环" : "继续 AB 循环" }
            if player.isPlaying { return "暂停原声" }
            return P.paused ? "继续播放" : "播放本句"
        }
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
        if mode == .freeListen && speed != 1.0 { player.updateRate(speed) }
        Task { await ensureStreamAndStart() }
    }

    func stopAll() {
        scheduleTask?.cancel(); scheduleTask = nil
        focusTimer?.invalidate(); focusTimer = nil
        abLoopOn = false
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
            if mode == .freeListen {
                lapLabel = sentences.isEmpty ? "原声区间精听 · 空格播放/暂停" : "自由精听 · 空格播放本句，←/→ 切句，A 开 AB 循环"
            } else if P.isUserStep || !sentences.isEmpty { startStep() }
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
            if mode == .freeListen {
                if sentences.isEmpty { startSegmentLap() }
                else { lapLabel = "自由精听就绪 · 点句子即播，空格暂停/播放" }
            } else {
                startStep()
            }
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
        guard mode == .sevenStep, !section.sentences.isEmpty else { startSegmentLap(); return }
        epoch += 1
        scheduleTask?.cancel()
        replayOnce = false
        shadowPending = false
        hardChain = []; hardChainPos = 0
        abLoopOn = false
        player.pause()
        P.playing = false; P.paused = false; P.recording = false
        ccOn = Steps.CC[P.step]
        P.cc = ccOn
        subMode = ccOn ? (subMode == .gloss ? .gloss : .english) : .hidden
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
        if mode == .freeListen { toggleFreePlay(); return }
        if Steps.USER[P.step] {
            if P.step == 6 { startShadowRecording() }
            else { confirmHardAndContinue() }
            return
        }
        togglePlay()
    }

    func togglePlay() {
        if mode == .freeListen { toggleFreePlay(); return }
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
        if mode == .freeListen {
            lapLabel = abLoopOn ? "AB 循环已暂停" : "已暂停"
        } else if !P.isUserStep {
            lapLabel = "\(lapStepShort) · 已暂停"
        }
    }

    func replay() {
        guard !P.recording else { app.showToast("录音中，先结束录音再重听"); return }
        guard streamReady else { retryStream(); return }
        if mode == .freeListen {
            if abLoopOn, let a = abA, let b = abB { startABLoop(a: a, b: b); return }
            playFreeCurrent(); return
        }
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
        saveProgressSnapshot()
        if mode == .freeListen { afterFreeSentenceSwitch(); return }
        ccOn = Steps.CC[P.step]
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
        saveProgressSnapshot()
        if mode == .freeListen { afterFreeSentenceSwitch(); return }
        ccOn = Steps.CC[P.step]
        startStep()
    }

    func jumpToSentence(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        epoch += 1; scheduleTask?.cancel()
        shadowPending = false; replayOnce = false
        preview.stop()
        P.s = idx; P.repeatCount = 0; P.elapsedMs = 0; P.recording = false
        saveProgressSnapshot()
        if mode == .freeListen { afterFreeSentenceSwitch(); return }
        P.cc = Steps.CC[P.step]; ccOn = P.cc
        subMode = ccOn ? .english : .hidden
        startStep()
    }

    private func afterFreeSentenceSwitch() {
        let wasActive = player.isPlaying || P.playing
        stopABLoop(silent: true)
        if wasActive { playFreeCurrent() } else {
            P.paused = false
            lapLabel = "已选第 \(P.s + 1) 句 · 按空格播放"
        }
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

            // 七步模式下切到第 7 步语义；自由精听只录音不改步骤状态
            if mode == .sevenStep && P.step != 6 { P.jumpStep(6); ccOn = Steps.CC[6]; subMode = .english }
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
        P.cc = true; ccOn = true; subMode = .english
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
        app.recordAttempt(vid: course.id, sec: section.n, si: P.s, s: s, path: r.path, durMs: r.durMs, sc: sc)
        lapLabel = sc.valid ? "跟读评分完成：\(sc.total) 分 · \(sc.grade)" : "未检测到人声 · 可重新录音"
        saveProgressSnapshot()
    }

    // MARK: - 单词与 AI

    func tapWord(_ wordText: String, wordIdx: Int, sentIdx: Int, sentence: Sentence? = nil) {
        let s = sentence ?? curSentence
        guard let s else { return }
        // 设置中可关闭「查词自动暂停」（默认开启，避免弹卡时原声继续走）
        if app.prefs.pauseOnWordLookup && player.isPlaying { pausePlayback() }
        selectedWord = WordCardContext(raw: wordText, ctxS: s, ctxSi: sentIdx, ctxWi: wordIdx)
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
        let newS = PracticeSession(app: app, full: course, section: target, resumeS: 0, quick: false, mode: mode)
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

// MARK: - 自由精听工作台（AB 循环、词下释义字幕、时间轴拖动、短语收藏、三卡精讲）

extension PracticeSession {
    var timelineMinMs: Int { section.startMs }
    var timelineMaxMs: Int { max(section.startMs + 1000, section.endMs) }

    func switchMode(_ newMode: PracticeMode) {
        guard mode != newMode else { return }
        if P.recording { finishRecordingAndScore() }
        epoch += 1
        scheduleTask?.cancel(); scheduleTask = nil
        replayOnce = false; shadowPending = false; hardChain = []
        abLoopOn = false; abA = nil; abB = nil; loopCurrentSentence = false
        urlPreview.stop()
        player.stop()
        P.playing = false; P.paused = false; P.recording = false
        mode = newMode
        if newMode == .freeListen {
            subMode = app.prefs.defaultSubtitleMode == .hidden ? .english : app.prefs.defaultSubtitleMode
            ccOn = true; P.cc = true
            lapLabel = sentences.isEmpty ? "原声区间精听 · 空格播放/暂停" : "自由精听 · 点句即播，空格暂停"
        } else {
            startStep()
        }
    }

    func setSubMode(_ m: SubtitleDisplayMode) {
        subMode = m
        ccOn = (m != .hidden)
        P.cc = ccOn
    }

    func toggleCc() {
        setSubMode(subMode == .hidden ? .english : .hidden)
    }

    func cycleSubtitleMode() {
        switch subMode {
        case .english: setSubMode(.gloss)
        case .gloss: setSubMode(.hidden)
        case .hidden: setSubMode(.english)
        }
    }

    func adjustFontSize(_ delta: Double) {
        fontSize = min(40, max(20, fontSize + delta))
        app.prefs.fontSize = fontSize
        app.savePrefs()
    }

    private func freeRange(for s: Sentence) -> (Int, Int) {
        (max(0, s.startMs - Self.leadMs), max(s.startMs + 200, s.endMs + Self.tailMs))
    }

    func playFreeCurrent() {
        guard !sentences.isEmpty else { toggleSegmentPlay(); return }
        guard streamReady, let url = effectiveAudioURL() else { retryStream(); return }
        guard let s = curSentence else { return }
        epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
        if abLoopOn, let a = abA, let b = abB { startABLoop(a: a, b: b); return }
        let (r0, r1) = freeRange(for: s)
        P.playing = true; P.paused = false; P.recording = false
        player.prepareAndPlay(url: url, startMs: r0, endMs: r1, speed: speed, repeatRange: loopCurrentSentence) { [weak self] in
            guard let self else { return }
            if self.loopCurrentSentence { return } // repeatRange 模式下由 SegmentPlayer 内部循环
            self.P.playing = false; self.P.paused = true
            self.lapLabel = "本句播放完成 · 空格重听"
        }
        lapLabel = loopCurrentSentence ? "单句循环中 · 第 \(max(1, player.loopIteration + 1)) 遍" : "自由精听 · 播放第 \(P.s + 1) 句"
    }

    func toggleFreePlay() {
        if sentences.isEmpty {
            toggleSegmentPlay()
            return
        }
        if player.isPlaying { pausePlayback(); return }
        // 若暂停发生在当前句播放区间内，断点恢复
        if P.paused, !player.isSeeking, !player.isPreparing, !abLoopOn, let s = curSentence {
            let (r0, r1) = freeRange(for: s)
            let pos = Int(player.currentAbsMs)
            if pos >= r0 + 60 && pos < r1 - 160, let url = effectiveAudioURL() {
                P.paused = false; P.playing = true
                player.prepareAndPlay(url: url, startMs: pos, endMs: r1, speed: speed, repeatRange: loopCurrentSentence) { [weak self] in
                    guard let self, !self.loopCurrentSentence else { return }
                    self.P.playing = false; self.P.paused = true
                    self.lapLabel = "本句播放完成 · 空格重听"
                }
                lapLabel = "继续播放第 \(P.s + 1) 句"
                return
            }
        }
        playFreeCurrent()
    }

    func startABLoop(a: Int, b: Int) {
        guard streamReady, let url = effectiveAudioURL() else { retryStream(); return }
        let lo = min(a, b - 200), hi = max(b, lo + 200)
        let clampedA = max(section.startMs - 2000, lo)
        let clampedB = min(max(clampedA + 200, hi), max(timelineMaxMs + 5000, hi))
        epoch += 1; scheduleTask?.cancel()
        abA = clampedA; abB = clampedB
        abLoopOn = true; loopCurrentSentence = false
        mode = .freeListen
        P.playing = true; P.paused = false
        player.prepareAndPlay(url: url, startMs: clampedA, endMs: clampedB, speed: speed, repeatRange: true) {}
        lapLabel = "AB 循环中 · \(Fmt.fmtTenths(clampedA)) – \(Fmt.fmtTenths(clampedB))"
    }

    func loopSentenceAB(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        let s = sentences[idx]
        P.s = idx
        saveProgressSnapshot()
        startABLoop(a: s.startMs, b: s.endMs)
    }

    func toggleABLoop() {
        if abLoopOn { stopABLoop() } else {
            if let s = curSentence { startABLoop(a: s.startMs, b: s.endMs) }
            else { startABLoop(a: section.startMs, b: min(section.endMs, section.startMs + 6000)) }
        }
    }

    func stopABLoop(silent: Bool = false) {
        abLoopOn = false
        player.stopRepeat()
        lapLabel = "AB 循环已退出"
        if !silent {
            player.pause()
            P.playing = false; P.paused = true
        }
    }

    func clearABRange() {
        abLoopOn = false
        abA = nil; abB = nil
        player.stopRepeat()
        player.pause()
        P.playing = false; P.paused = true
        lapLabel = "已清除 AB 区间"
    }

    func updateABRange(a: Int, b: Int) {
        let lo = max(0, min(a, b - 200)), hi = max(lo + 200, b)
        abA = lo; abB = hi
        if abLoopOn { startABLoop(a: lo, b: hi) }
    }

    func markPlayheadAsA() {
        let pos = Int(player.currentAbsMs)
        let a = pos > 0 ? pos : (curSentence?.startMs ?? section.startMs)
        let b = abB ?? (curSentence.map { $0.endMs > a + 200 ? $0.endMs : a + 2000 } ?? a + 2000)
        if abLoopOn { startABLoop(a: a, b: max(a + 200, b)) }
        else { updateABRange(a: a, b: max(a + 200, b)) }
        app.showToast("已设 A 点：\(Fmt.fmtTenths(a))")
    }

    func markPlayheadAsB() {
        let pos = Int(player.currentAbsMs)
        let a = abA ?? (curSentence?.startMs ?? max(0, pos - 2000))
        let b = pos > a ? pos : (curSentence?.endMs ?? a + 2000)
        if abLoopOn { startABLoop(a: a, b: max(a + 200, b)) }
        else { updateABRange(a: a, b: b) }
        app.showToast("已设 B 点：\(Fmt.fmtTenths(b))")
    }

    /// 时间轴拖动定位（仅自由精听）：暂停自动推进，定位到小节内指定绝对毫秒，保持松开后续播由按钮控制
    func scrubTimeline(toMs ms: Int) {
        guard let url = effectiveAudioURL() else { return }
        let clamped = max(section.startMs, min(ms, max(section.startMs, section.endMs - 100)))
        let wasPlaying = player.isPlaying
        let endLimit = (abLoopOn ? abB : nil) ?? (section.endMs + Self.tailMs)
        if abLoopOn {
            startABLoop(a: max(min(clamped, endLimit - 200), section.startMs), b: endLimit)
        } else {
            player.prepareAndPlay(url: url, startMs: clamped, endMs: endLimit, speed: speed, repeatRange: false) { [weak self] in
                self?.P.playing = false
                self?.P.paused = true
            }
            if !wasPlaying {
                player.pause()
                P.playing = false; P.paused = true
            } else {
                P.playing = true; P.paused = false
            }
        }
    }

    func fineSeek(byDeltaMs delta: Int) {
        guard mode == .freeListen else { return }
        let target = Int(player.currentAbsMs) + delta
        let end = (abLoopOn ? abB : nil) ?? max(section.endMs + Self.tailMs, target + 1000)
        player.seek(toAbsMs: target, endMs: end)
        P.paused = !player.isPlaying
    }

    // MARK: - 短语收藏与播放

    func toggleCurrentSentencePhrase() {
        guard let s = curSentence else { return }
        _ = app.togglePhrase(english: s.text, vid: course.id, courseTitle: course.title,
                             sec: section.n, si: P.s, startMs: s.startMs, endMs: s.endMs)
    }

    func toggleChunkPhrase(_ chunk: String) {
        guard let s = curSentence else { return }
        _ = app.togglePhrase(english: chunk, vid: course.id, courseTitle: course.title,
                             sec: section.n, si: P.s, startMs: s.startMs, endMs: s.endMs)
    }

    func isChunkSaved(_ chunk: String) -> Bool {
        app.isPhraseSaved(english: chunk, vid: course.id, startMs: curSentence?.startMs ?? -1)
    }

    func playPhraseOriginal(_ p: PhraseEntry) {
        previewRangeAudio(startMs: p.startMs, endMs: p.endMs)
    }

    // MARK: - 三卡精讲（缓存命中免 Token；未命中先用本地模板秒出，再在配置 LLM 时异步升级）

    func contextAround(_ index: Int) -> [String] {
        guard !sentences.isEmpty else { return [] }
        let lo = max(0, index - 2), hi = min(sentences.count - 1, index + 2)
        return (lo...hi).map { sentences[$0].text }
    }

    private func currentLessonSourceID() -> String? {
        guard let s = curSentence else { return nil }
        return LessonBuilder.sourceID(vid: course.id, startMs: s.startMs, endMs: s.endMs, english: s.text, context: contextAround(P.s))
    }

    func openLessonForCurrent(forceLLM: Bool = false) {
        guard let s = curSentence else { app.showToast("当前区间无逐句字幕，无法生成单句精讲"); return }
        if !streamReady, streamPreparing {
            app.showToast("音频正在准备，字幕精讲仍可正常生成")
        }
        rightTab = 2
        let ctx = contextAround(P.s)
        let id = LessonBuilder.sourceID(vid: course.id, startMs: s.startMs, endMs: s.endMs, english: s.text, context: ctx)
        if !forceLLM, let cached = app.lessonStore.lesson(id: id) {
            activeLesson = cached
            lessonError = ""
            app.showToast("已打开本地缓存精讲（免 Token 复看）")
            return
        }

        var pool = course.sections.flatMap { $0.sentences } + sentences
        if let cachedFull = app.courseCache[course.id] {
            pool += cachedFull.sections.flatMap { $0.sentences } + cachedFull.restSections.flatMap { $0.sentences }
        }
        let local = LessonBuilder.localLesson(deck: app.deck, vid: course.id, courseTitle: course.title,
                                              sectionN: section.n, si: P.s, s: s, context: ctx, courseSentences: pool)
        lessonError = ""
        let canLLM = app.health?.llm.configured == true
        if !canLLM {
            if forceLLM { lessonError = "服务端尚未配置 LLM_API_KEY，已生成并缓存本地词库精讲。" }
            app.saveLesson(local)
            activeLesson = local
            app.showToast("已生成三卡精讲并缓存到精讲库（本地模板，复看免 Token）")
            return
        }

        // 已配置 LLM：先展示本地模板兜底，后台请求 LLM，成功后覆盖并缓存
        activeLesson = local
        lessonLoading = true
        let prompt = LessonBuilder.llmPrompt(english: s.text, context: ctx)
        Task { [weak self] in
            guard let self else { return }
            do {
                let r = try await APIClient.shared.ai(self.app.baseURL, kind: "sent", prompt: prompt)
                if let text = r.text,
                   let llmLesson = LessonBuilder.parseLLM(text: text, model: r.model, vid: self.course.id,
                                                         courseTitle: self.course.title, sectionN: self.section.n,
                                                         si: self.P.s, startMs: s.startMs, endMs: s.endMs,
                                                         english: s.text, context: ctx) {
                    self.app.saveLesson(llmLesson)
                    self.activeLesson = llmLesson
                    self.lessonError = ""
                } else {
                    self.app.saveLesson(local)
                    self.lessonError = "LLM 返回结构不完整，已保留并缓存本地讲解。"
                }
            } catch {
                self.app.saveLesson(local)
                self.lessonError = "LLM 调用失败（\(error.localizedDescription)），已保留并缓存本地讲解。"
            }
            self.lessonLoading = false
        }
    }

    func lessonMatchesCurrent(_ l: IntensiveLesson) -> Bool {
        guard let s = curSentence else { return false }
        return l.startMs == s.startMs && l.vid == course.id
    }

    func playFromTranscript(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        if mode == .freeListen {
            epoch += 1; scheduleTask?.cancel()
            P.s = idx; P.repeatCount = 0
            saveProgressSnapshot()
            if streamReady { playFreeCurrent() } else { retryStream() }
        } else {
            jumpToSentence(idx)
        }
    }

    func openLessonForSentence(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        P.s = idx
        openLessonForCurrent()
    }
}
