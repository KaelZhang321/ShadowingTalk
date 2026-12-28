import Foundation
import SwiftUI
import ShadowCore


@MainActor
final class PracticeSession: ObservableObject {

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
    @Published var abExplicitFirst: Int?
    @Published var abExplicitLast: Int?
    @Published var isSelectingLoopRange = false
    @Published var loopSelFirst: Int?
    @Published var loopSelLast: Int?
    @Published var loopSelAnchor: Int?

    // 学习模式与字幕同步（v1.3.0 对齐参考：subtitleDelayMs、三遍学习法、连续通读/逐句停）
    @Published var subtitleDelayMs: Int = 0
    @Published var autoAdvanceSentence: Bool = false
    @Published var threePassStage: Int = 0

    // 100LS 听说模式状态（复用 player / recorder / subMode / speed，仅学习逻辑独立）
    @Published var ls100Progress: LS100SectionProgress
    @Published var lsPhase: LS100Phase = .idle
    @Published var lsSpeakRemaining: Double = 0
    @Published var lsSpeakTotal: Double = 1
    private var lsSpeakTimer: Timer?

    // 跟读对照台（v1.3.0：去头静音叠加波形 + 本机词匹配 + 词片段回放）
    @Published var shadowCompare: ShadowCompareData?
    @Published var compareLoading = false
    let wordSpeaker = SpeechSpeaker()
    private let tipSynth = NSSpeechSynthesizer()
    private var compareToken = 0
    private var abHandleSnapshot: (a: Int?, b: Int?, on: Bool)?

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
    private var sentencePlayToken = 0
    private var previewToken = 0
    private var currentExactClip: ExactSentenceClip?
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
        var initialLS = app.loadLS100Progress(vid: full.id, sec: section.n)
        initialLS.sentenceIndex = initialS
        self.ls100Progress = initialLS
        let initialCc = mode == .freeListen ? (app.prefs.defaultSubtitleMode != .hidden) : p.cc
        self.ccOn = initialCc
        p.cc = initialCc
        self.P.cc = initialCc
        self.subMode = initialCc ? (mode == .freeListen ? app.prefs.defaultSubtitleMode : .english) : .hidden
        self.fontSize = app.prefs.fontSize
        self.speed = Float(app.prefs.defaultSpeed)
        self.subtitleDelayMs = app.prefs.subtitleDelayMs
        self.autoAdvanceSentence = app.prefs.autoAdvanceSentence
        if mode == .freeListen { self.threePassStage = 2 }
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
        if mode == .ls100 {
            if streamFailed != nil && !streamReady { return "重试音频" }
            if P.recording { return "结束并评分" }
            switch ls100Progress.lsStage {
            case .blindOverview, .sectionShadowing:
                if lsPhase == .done { return "再播本段" }
                return player.isPlaying ? "暂停本段" : "播放本段"
            case .transcriptStudy:
                return player.isPlaying ? "暂停本句" : "播放本句"
            case .sentenceLoop:
                if lsPhase == .speak { return "完成本遍" }
                if lsPhase == .listen && player.isPlaying { return "暂停盲听" }
                if lsPhase == .done { return "本句已达标" }
                if lsSentenceProgress.listenCount > lsSentenceProgress.speakCount { return "已复述·计遍" }
                return "开始本遍听说"
            }
        }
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
        epoch += 1; sentencePlayToken += 1; previewToken += 1
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        scheduleTask?.cancel(); scheduleTask = nil
        focusTimer?.invalidate(); focusTimer = nil
        abLoopOn = false; abExplicitFirst = nil; abExplicitLast = nil
        isSelectingLoopRange = false; loopSelAnchor = nil
        compareToken += 1; compareLoading = false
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
            if mode == .ls100 {
                enterLS100Stage(ls100Progress.stage, autoplay: ls100Progress.lsStage != .transcriptStudy)
            } else if mode == .freeListen {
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
            if mode == .ls100 {
                enterLS100Stage(ls100Progress.stage, autoplay: ls100Progress.lsStage != .transcriptStudy)
            } else if mode == .freeListen {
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

    // MARK: - 精确单句切句播放（声学波谷边界 + 物理精剪 WAV + 零尾垫流式兜底）

    private func nextSentenceStartMs(forIndex idx: Int?) -> Int? {
        guard let idx, sentences.indices.contains(idx + 1) else { return nil }
        let baseA = sentences[idx].startMs + subtitleDelayMs
        let na = sentences[idx + 1].startMs + subtitleDelayMs
        return na > baseA + 400 ? na : nil
    }

    private func tightRange(for s: Sentence, idx: Int?) -> (startMs: Int, endMs: Int) {
        IntervalModel.tightSentenceRange(for: s, delayMs: subtitleDelayMs, nextStartMs: nextSentenceStartMs(forIndex: idx))
    }

    /// 预取相邻句的精剪 WAV：首遍缓存后或连续通读时，切句零等待。
    private func prefetchSentenceClip(at idx: Int) {
        guard (0..<sentences.count).contains(idx), let local = localAudioURL ?? localCacheHit() else { return }
        let s = sentences[idx]
        let a = max(0, s.startMs + subtitleDelayMs), b = max(a + 200, s.endMs + subtitleDelayMs)
        let na = nextSentenceStartMs(forIndex: idx)
        let wc = max(1, s.text.split(whereSeparator: { $0.isWhitespace }).count)
        Task.detached(priority: .utility) {
            _ = await SentenceClipBuilder.shared.build(source: local, approxA: a, approxB: b, nextA: na, wordCount: wc)
        }
    }

    /// 单句播放统一入口：本机有缓存音频时物理精剪成只含本句采样的 WAV 再播（文件末尾即终点，100% 不会多出下一句/笑声）；
    /// 尚未缓存到本机时回退到零尾垫紧凑区间（-15ms/+15ms，且硬夹在下一句起点前 25ms）。
    private func playExactSentence(s: Sentence, idx: Int?,
                                   on targetPlayer: SegmentPlayer,
                                   rate: Float, repeatRange: Bool = false, fromOffsetMs: Int = 0,
                                   isStillCurrent: @escaping () -> Bool,
                                   onEnd: @escaping () -> Void) {
        guard let url = effectiveAudioURL() else {
            app.showToast("音频尚未就绪")
            return
        }
        let a = max(0, s.startMs + subtitleDelayMs), b = max(a + 200, s.endMs + subtitleDelayMs)
        let na = nextSentenceStartMs(forIndex: idx)
        let wc = max(1, s.text.split(whereSeparator: { $0.isWhitespace }).count)
        // 先停旧声，避免解码窗口期间上一句尾巴还在响
        targetPlayer.pause()
        if let local = localAudioURL ?? localCacheHit() {
            Task { [weak self] in
                let clip = await SentenceClipBuilder.shared.build(source: local, approxA: a, approxB: b, nextA: na, wordCount: wc)
                guard let self, isStillCurrent() else { return }
                let tight = IntervalModel.tightSentenceRange(for: s, delayMs: self.subtitleDelayMs, nextStartMs: na)
                if let clip {
                    if targetPlayer === self.player { self.currentExactClip = clip }
                    targetPlayer.prepareAndPlayClip(url: clip.wavURL, cutStartMs: clip.cutStartMs, cutEndMs: clip.cutEndMs,
                                                    speed: rate, repeatRange: repeatRange, fromOffsetMs: fromOffsetMs, completion: onEnd)
                } else {
                    let s0 = fromOffsetMs > 0 ? min(tight.endMs - 80, tight.startMs + fromOffsetMs) : tight.startMs
                    targetPlayer.prepareAndPlay(url: url, startMs: max(tight.startMs, s0), endMs: tight.endMs,
                                                speed: rate, repeatRange: repeatRange, completion: onEnd)
                }
            }
        } else {
            let tight = IntervalModel.tightSentenceRange(for: s, delayMs: subtitleDelayMs, nextStartMs: na)
            let s0 = fromOffsetMs > 0 ? min(tight.endMs - 80, tight.startMs + fromOffsetMs) : tight.startMs
            targetPlayer.prepareAndPlay(url: url, startMs: max(tight.startMs, s0), endMs: tight.endMs,
                                        speed: rate, repeatRange: repeatRange, completion: onEnd)
        }
    }

    private func playRange(startMs: Int, endMs: Int, onEnd: @escaping () -> Void) {
        let idx = sentences.firstIndex(where: { $0.startMs == startMs && $0.endMs == endMs })
        P.playing = true; P.paused = false; P.recording = false
        let myEpoch = epoch
        sentencePlayToken += 1
        let myTok = sentencePlayToken
        let guardPlay: () -> Bool = { [weak self] in
            guard let self else { return false }
            return self.epoch == myEpoch && self.sentencePlayToken == myTok
        }
        let done: () -> Void = { [weak self] in
            guard let self, self.epoch == myEpoch else { return }
            onEnd()
            self.handleLapEndCallback()
        }
        if let idx {
            playExactSentence(s: sentences[idx], idx: idx, on: player, rate: speed,
                              isStillCurrent: guardPlay, onEnd: done)
            prefetchSentenceClip(at: idx + 1)
        } else {
            // 兜底（理论上不会走到）：紧凑区间无大尾垫
            player.pause()
            player.prepareAndPlay(url: effectiveAudioURL()!, startMs: max(0, startMs - 15),
                                  endMs: max(startMs + 220, endMs + 15), speed: speed, completion: done)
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
        if mode == .ls100 { enterLS100Stage(ls100Progress.stage, autoplay: false); return }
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
        if mode == .ls100 { handleLS100Primary(); return }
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
        guard let s = curSentence, effectiveAudioURL() != nil else { playCurrentLap(); return }
        let pos = Int(player.currentAbsMs)
        // 断点仍在当前精剪片段内：直接从本地 WAV 的断点采样继续，不重剪也不越界
        if let clip = currentExactClip, pos >= clip.cutStartMs + 40, pos < clip.cutEndMs - 80 {
            P.paused = false; P.playing = true
            let myEpoch = epoch
            sentencePlayToken += 1
            player.prepareAndPlayClip(url: clip.wavURL, cutStartMs: clip.cutStartMs, cutEndMs: clip.cutEndMs,
                                      speed: speed, fromOffsetMs: pos - clip.cutStartMs) { [weak self] in
                guard let self, self.epoch == myEpoch else { return }
                self.handleLapEndCallback()
            }
            return
        }
        let tight = tightRange(for: s, idx: P.s)
        if pos >= tight.startMs + 40 && pos < tight.endMs - 100, let url = effectiveAudioURL() {
            P.paused = false; P.playing = true
            let myEpoch = epoch
            sentencePlayToken += 1
            player.pause()
            player.prepareAndPlay(url: url, startMs: pos, endMs: tight.endMs, speed: speed) { [weak self] in
                guard let self, self.epoch == myEpoch else { return }
                self.handleLapEndCallback()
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
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        player.pause()
        P.playing = false; P.paused = true
        if mode == .ls100 {
            if lsPhase == .speak || lsPhase == .listen { lsPhase = .idle }
            lapLabel = "100LS · 已暂停（空格继续）"
        } else if mode == .freeListen {
            lapLabel = abLoopOn ? "AB 循环已暂停" : "已暂停"
        } else if !P.isUserStep {
            lapLabel = "\(lapStepShort) · 已暂停"
        }
    }

    func replay() {
        guard !P.recording else { app.showToast("录音中，先结束录音再重听"); return }
        guard streamReady else { retryStream(); return }
        if mode == .ls100 {
            switch ls100Progress.lsStage {
            case .blindOverview, .sectionShadowing: playLS100Range()
            case .transcriptStudy: playFreeCurrent()
            case .sentenceLoop: ls100ReplayListenOnly()
            }
            return
        }
        if mode == .freeListen {
            if abLoopOn, let a = abA, let b = abB { startABLoop(a: a, b: b, explicitFirst: abExplicitFirst, explicitLast: abExplicitLast); return }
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
        let wasActiveBefore = player.isPlaying || P.playing
        P.nextSentence(sentences.count)
        saveProgressSnapshot()
        if mode == .ls100 { onLS100SentenceChanged(wasActive: wasActiveBefore); return }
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
        let wasActiveBefore = player.isPlaying || P.playing
        P.prevSentence(sentences.count)
        saveProgressSnapshot()
        if mode == .ls100 { onLS100SentenceChanged(wasActive: wasActiveBefore); return }
        if mode == .freeListen { afterFreeSentenceSwitch(); return }
        ccOn = Steps.CC[P.step]
        startStep()
    }

    func jumpToSentence(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        epoch += 1; scheduleTask?.cancel()
        shadowPending = false; replayOnce = false
        preview.stop()
        let wasActiveBefore = player.isPlaying || P.playing
        P.s = idx; P.repeatCount = 0; P.elapsedMs = 0; P.recording = false
        saveProgressSnapshot()
        if mode == .ls100 { onLS100SentenceChanged(wasActive: wasActiveBefore); return }
        if mode == .freeListen { afterFreeSentenceSwitch(); return }
        P.cc = Steps.CC[P.step]; ccOn = P.cc
        subMode = ccOn ? .english : .hidden
        startStep()
    }

    private func afterFreeSentenceSwitch() {
        let wasActive = player.isPlaying || P.playing
        // 参考 leaveLoopIfOutside：点在循环区间外才解除 AB；点在区间内则保留 AB 并定位到该句
        if abLoopOn, let cur = curSentence,
           IntervalModel.shouldKeepLoopOnJump(sentence: cur, startMs: abA, endMs: abB, delayMs: subtitleDelayMs),
           let a = abA, let b = abB {
            if wasActive {
                epoch += 1; scheduleTask?.cancel()
                P.playing = true; P.paused = false
                player.seek(toAbsMs: max(a, min(cur.startMs + subtitleDelayMs, b - 150)))
                lapLabel = "区间内定位第 \(P.s + 1) 句 · 循环 \(Fmt.fmtTenths(a))–\(Fmt.fmtTenths(b))"
            } else {
                P.paused = false
                lapLabel = "已选第 \(P.s + 1) 句（位于 AB 区间内）· 空格继续"
            }
            return
        }
        if abLoopOn { abLoopOn = false; abExplicitFirst = nil; abExplicitLast = nil; player.stopRepeat() }
        threePassStage = threePassStage == 3 ? 3 : (threePassStage == 0 ? 0 : threePassStage)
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

    func startShadowRecording() { startShadowRecording(playOriginalFirst: true) }

    func startShadowRecording(playOriginalFirst: Bool) {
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

            if streamReady, !proxyPath.isEmpty, playOriginalFirst {
                // 先播一遍原声，播完自动开始录音（也可直接开始录）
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
        // 尊重当前字幕显隐（支持隐藏字幕盲跟读，不强制亮字幕）；词匹配以录音为准
        compareToken += 1
        shadowCompare = nil
        compareLoading = false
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
        if mode == .ls100 { creditLS100FromRecording(sc: sc) }
        saveProgressSnapshot()
        launchCompareBuild(s: s, rec: r, score: sc)
    }

    func launchCompareBuild(s: Sentence, rec: MicRecorder.RecordingResult, score: ShadowScore.Result) {
        compareToken += 1
        let myToken = compareToken
        compareLoading = true
        let cacheKey = "\(course.id)_\(s.startMs + subtitleDelayMs)_\(s.endMs + subtitleDelayMs)"
        let local = localAudioURL ?? localCacheHit()
        let delay = subtitleDelayMs
        let nextA: Int? = sentences.indices.contains(P.s + 1) ? sentences[P.s + 1].startMs + delay : nil
        let wc = max(1, s.text.split(whereSeparator: { $0.isWhitespace }).count)
        Task { [weak self] in
            var refOverride: (startMs: Int, endMs: Int)? = nil
            if let local {
                let a = max(0, s.startMs + delay), b = max(a + 200, s.endMs + delay)
                if let clip = await SentenceClipBuilder.shared.build(source: local, approxA: a, approxB: b, nextA: nextA, wordCount: wc) {
                    refOverride = (clip.cutStartMs, clip.cutEndMs)
                }
            }
            let built = await ShadowCompareEngine.build(s: s, rec: rec, score: score, localAudio: local, delayMs: delay, cacheKey: cacheKey, refRangeOverride: refOverride)
            guard let self, self.compareToken == myToken, self.curSentence?.startMs == s.startMs else { return }
            self.shadowCompare = built
            self.compareLoading = false
        }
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
        guard streamReady, effectiveAudioURL() != nil else {
            app.showToast("音频尚未就绪，请先重试取流")
            return
        }
        previewToken += 1
        if urlPreview.isPlaying { urlPreview.pause(); return }
        let myTok = previewToken
        let idx = sentences.firstIndex(where: { $0.startMs == s.startMs && $0.endMs == s.endMs })
        playExactSentence(s: s, idx: idx, on: urlPreview, rate: 1.0, repeatRange: false,
                          isStillCurrent: { [weak self] in
                              guard let self else { return false }
                              return self.previewToken == myTok
                          }, onEnd: {})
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
        abLoopOn = false; abA = nil; abB = nil; abExplicitFirst = nil; abExplicitLast = nil; loopCurrentSentence = false
        isSelectingLoopRange = false; loopSelAnchor = nil
        compareToken += 1; shadowCompare = nil; compareLoading = false
        urlPreview.stop()
        player.stop()
        P.playing = false; P.paused = false; P.recording = false
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        mode = newMode
        if newMode == .ls100 {
            ls100Progress = app.loadLS100Progress(vid: course.id, sec: section.n)
            ls100Progress.sentenceIndex = P.s
            abLoopOn = false
            enterLS100Stage(ls100Progress.stage, autoplay: ls100Progress.lsStage != .transcriptStudy)
        } else if newMode == .freeListen {
            threePassStage = 2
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

    func playFreeCurrent() {
        guard !sentences.isEmpty else { toggleSegmentPlay(); return }
        guard streamReady, effectiveAudioURL() != nil else { retryStream(); return }
        guard let s = curSentence else { return }
        epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
        sentencePlayToken += 1
        if abLoopOn, let a = abA, let b = abB { startABLoop(a: a, b: b); return }
        currentExactClip = nil
        P.playing = true; P.paused = false; P.recording = false
        let playEpoch = epoch
        let myTok = sentencePlayToken
        playExactSentence(s: s, idx: P.s, on: player, rate: speed, repeatRange: loopCurrentSentence,
                          isStillCurrent: { [weak self] in
                              guard let self else { return false }
                              return self.epoch == playEpoch && self.sentencePlayToken == myTok
                          }) { [weak self] in
            guard let self, self.epoch == playEpoch else { return }
            if self.loopCurrentSentence { return } // repeatRange 模式下由 SegmentPlayer 内部循环
            // 连续通读（对齐参考连续流式 tick 自动推进下一行）：未开循环且开启 autoAdvanceSentence 时自动接下一句
            if self.autoAdvanceSentence, !self.abLoopOn, self.mode == .freeListen, self.P.s + 1 < self.sentences.count {
                self.P.s += 1
                self.P.repeatCount = 0
                self.saveProgressSnapshot()
                self.lapLabel = "连续通读 · 第 \(self.P.s + 1)/\(self.sentences.count) 句"
                self.playFreeCurrent()
                return
            }
            self.P.playing = false; self.P.paused = true
            self.lapLabel = (self.autoAdvanceSentence && self.P.s + 1 >= self.sentences.count) ? "本节连续通读完成 · 空格重听" : "本句播放完成 · 空格重听"
        }
        prefetchSentenceClip(at: P.s + 1)
        if loopCurrentSentence { lapLabel = "单句循环中 · 第 \(max(1, player.loopIteration + 1)) 遍" }
        else if autoAdvanceSentence { lapLabel = "连续通读 · 第 \(P.s + 1)/\(sentences.count) 句" }
        else { lapLabel = "自由精听 · 播放第 \(P.s + 1) 句" }
    }

    func toggleFreePlay() {
        if sentences.isEmpty {
            toggleSegmentPlay()
            return
        }
        if player.isPlaying { pausePlayback(); return }
        // 若暂停发生在当前句播放区间内，断点恢复
        if P.paused, !player.isSeeking, !player.isPreparing, !abLoopOn, let s = curSentence {
            let pos = Int(player.currentAbsMs)
            if let clip = currentExactClip, pos >= clip.cutStartMs + 30, pos < clip.cutEndMs - 60 {
                P.paused = false; P.playing = true
                let myEpoch = epoch
                sentencePlayToken += 1
                player.prepareAndPlayClip(url: clip.wavURL, cutStartMs: clip.cutStartMs, cutEndMs: clip.cutEndMs,
                                          speed: speed, repeatRange: loopCurrentSentence,
                                          fromOffsetMs: pos - clip.cutStartMs) { [weak self] in
                    guard let self, self.epoch == myEpoch, !self.loopCurrentSentence else { return }
                    self.P.playing = false; self.P.paused = true
                    self.lapLabel = "本句播放完成 · 空格重听"
                }
                lapLabel = "继续播放第 \(P.s + 1) 句"
                return
            }
            let tight = tightRange(for: s, idx: P.s)
            if pos >= tight.startMs + 40 && pos < tight.endMs - 100, let url = effectiveAudioURL() {
                P.paused = false; P.playing = true
                let myEpoch = epoch
                sentencePlayToken += 1
                player.pause()
                player.prepareAndPlay(url: url, startMs: pos, endMs: tight.endMs, speed: speed, repeatRange: loopCurrentSentence) { [weak self] in
                    guard let self, self.epoch == myEpoch, !self.loopCurrentSentence else { return }
                    self.P.playing = false; self.P.paused = true
                    self.lapLabel = "本句播放完成 · 空格重听"
                }
                lapLabel = "继续播放第 \(P.s + 1) 句"
                return
            }
        }
        playFreeCurrent()
    }

    func startABLoop(a: Int, b: Int, explicitFirst: Int? = nil, explicitLast: Int? = nil) {
        guard streamReady, let url = effectiveAudioURL() else { retryStream(); return }
        let durBound = player.durationSec > 0 ? Int(player.durationSec * 1000) : max(timelineMaxMs + 60_000, b + 10_000)
        let clampedA = max(0, min(max(0, durBound - 200), min(a, b)))
        let clampedB = min(max(clampedA + 200, max(a, b)), max(clampedA + 200, durBound))
        epoch += 1; scheduleTask?.cancel()
        abA = clampedA; abB = clampedB
        abExplicitFirst = explicitFirst; abExplicitLast = explicitLast
        abLoopOn = true; loopCurrentSentence = false
        isSelectingLoopRange = false; loopSelAnchor = nil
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
        startABLoop(a: s.startMs + subtitleDelayMs, b: s.endMs + subtitleDelayMs, explicitFirst: idx, explicitLast: idx)
    }

    func toggleABLoop() {
        if abLoopOn { exitLoopAtStart() } else {
            if let s = curSentence { startABLoop(a: s.startMs + subtitleDelayMs, b: s.endMs + subtitleDelayMs, explicitFirst: P.s, explicitLast: P.s) }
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

    /// 参考 exitLoopAtStart：退出 AB 循环并把播放头定位回 A 点（不再迷失在上次播到的位置）
    func exitLoopAtStart() {
        let start = abA
        stopABLoop(silent: true)
        abA = nil; abB = nil
        abExplicitFirst = nil; abExplicitLast = nil
        if let start {
            player.seek(toAbsMs: max(0, start))
            player.pause()
            P.playing = false; P.paused = true
            lapLabel = "已退出 AB 循环 · 回到 \(Fmt.fmtTenths(start))"
        } else {
            lapLabel = "已退出 AB 循环"
        }
    }

    func clearABRange() {
        abLoopOn = false
        abA = nil; abB = nil
        abExplicitFirst = nil; abExplicitLast = nil
        isSelectingLoopRange = false; loopSelAnchor = nil
        player.stopRepeat()
        player.pause()
        P.playing = false; P.paused = true
        lapLabel = "已清除 AB 区间"
    }

    func updateABRange(a: Int, b: Int) {
        let lo = max(0, min(a, b - 200)), hi = max(lo + 200, b)
        abA = lo; abB = hi
        abExplicitFirst = nil; abExplicitLast = nil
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

    /// 时间轴拖动定位：AB 开启时拖动点落在区间内只在循环内 seek（绝不篡改 A 边界）；
    /// 落在区间外则像参考 leaveLoopIfOutside 一样自动退出循环并跳过去。
    func scrubTimeline(toMs ms: Int) {
        guard let url = effectiveAudioURL() else { return }
        let hiLimit = max(timelineMaxMs, player.durationSec > 0 ? Int(player.durationSec * 1000) - 100 : timelineMaxMs)
        let clamped = max(0, min(ms, max(timelineMinMs, hiLimit)))
        let wasPlaying = player.isPlaying
        if abLoopOn, let a = abA, let b = abB, b > a {
            if IntervalModel.shouldExitLoopOnSeek(targetMs: clamped, startMs: a, endMs: b) {
                abLoopOn = false
                abExplicitFirst = nil; abExplicitLast = nil
                player.stopRepeat()
                player.prepareAndPlay(url: url, startMs: clamped, endMs: max(clamped + 500, hiLimit), speed: speed, repeatRange: false) { [weak self] in
                    self?.P.playing = false; self?.P.paused = true
                }
                if !wasPlaying { player.pause(); P.playing = false; P.paused = true } else { P.playing = true; P.paused = false }
                lapLabel = "已离开 AB 循环区间 · 自由播放"
                return
            }
            // 区间内 seek：segStartSec 保持 A 不变，下一轮仍从 A 循环
            player.seek(toAbsMs: max(a, min(clamped, b - 100)))
            P.playing = player.isPlaying; P.paused = !player.isPlaying
            return
        }
        sentencePlayToken += 1
        currentExactClip = nil
        let endLimit = max(clamped + 500, timelineMaxMs + 60)
        player.prepareAndPlay(url: url, startMs: clamped, endMs: endLimit, speed: speed, repeatRange: false) { [weak self] in
            self?.P.playing = false; self?.P.paused = true
        }
        if !wasPlaying {
            player.pause()
            P.playing = false; P.paused = true
        } else {
            P.playing = true; P.paused = false
        }
    }

    /// 拖动 A/B 圆点手柄：实时暂停预览边界（A 预览起点、B 预览终点前一刻），松手后按新边界循环
    func previewABHandle(isStart: Bool, newMs: Int) {
        if abHandleSnapshot == nil { abHandleSnapshot = (abA, abB, abLoopOn) }
        let curA = abA ?? timelineMinMs
        let curB = abB ?? max(curA + 1000, timelineMaxMs)
        let adj = IntervalModel.adjustedRange(movingA: isStart, newValue: newMs, currentA: curA, currentB: curB,
                                              minMs: max(0, timelineMinMs), maxMs: max(timelineMaxMs, curB))
        abA = adj.startMs; abB = adj.endMs
        abExplicitFirst = nil; abExplicitLast = nil
        player.pause(); P.playing = false; P.paused = true
        player.seek(toAbsMs: IntervalModel.previewTargetMs(startMs: adj.startMs, endMs: adj.endMs, movedStart: isStart))
        player.pause()
        lapLabel = "预览边界 \(isStart ? "A" : "B")：\(Fmt.fmtTenths(adj.startMs)) – \(Fmt.fmtTenths(adj.endMs))"
    }

    func commitABHandle() {
        guard abHandleSnapshot != nil, let a = abA, let b = abB, b > a else { abHandleSnapshot = nil; return }
        abHandleSnapshot = nil
        startABLoop(a: a, b: b)
    }

    func fineSeek(byDeltaMs delta: Int) {
        guard mode == .freeListen else { return }
        let target = Int(player.currentAbsMs) + delta
        if abLoopOn, let a = abA, let b = abB {
            if IntervalModel.shouldExitLoopOnSeek(targetMs: target, startMs: a, endMs: b) {
                abLoopOn = false; abExplicitFirst = nil; abExplicitLast = nil; player.stopRepeat()
            }
        }
        let endLimit = (abLoopOn ? abB : nil) ?? max(timelineMaxMs + 60, target + 1000)
        // 若当前播放器装载的是单句精剪 WAV（短文件），快退/快进需切回完整原声 URL 才能跨句定位
        if let fullURL = effectiveAudioURL(), player.preparedUrlString == fullURL.absoluteString {
            player.seek(toAbsMs: target, endMs: endLimit)
        } else if let fullURL = effectiveAudioURL() {
            sentencePlayToken += 1
            currentExactClip = nil
            player.prepareAndPlay(url: fullURL, startMs: max(0, target), endMs: endLimit, speed: speed, repeatRange: abLoopOn) { [weak self] in
                guard let self else { return }
                self.P.playing = false; self.P.paused = true
            }
            P.paused = !player.isPlaying
        }
        P.paused = !player.isPlaying
    }

    // MARK: - 选择句子区间循环（参考「选择循环区间」两步点选）

    var loopLineRange: (first: Int, last: Int)? {
        IntervalModel.effectiveLoopLineRange(sentences: sentences, startMs: abA, endMs: abB,
                                             explicitFirst: abExplicitFirst, explicitLast: abExplicitLast,
                                             delayMs: subtitleDelayMs)
    }

    func loopLabelForCard(_ idx: Int) -> String? {
        IntervalModel.loopLabel(forIndex: idx, sentences: sentences, startMs: abA, endMs: abB,
                                explicitFirst: abExplicitFirst, explicitLast: abExplicitLast, delayMs: subtitleDelayMs)
    }

    func isInSelectionRange(_ idx: Int) -> Bool {
        guard isSelectingLoopRange, let f = loopSelFirst, let l = loopSelLast else { return false }
        return idx >= min(f, l) && idx <= max(f, l)
    }

    func beginLoopSelection() {
        if mode != .freeListen { switchMode(.freeListen) }
        player.pause(); P.playing = false; P.paused = true
        urlPreview.stop()
        isSelectingLoopRange = true
        if subMode == .hidden { setSubMode(.english) } // 参考：隐藏字幕进入选区间自动恢复显示
        loopSelFirst = nil; loopSelLast = nil; loopSelAnchor = nil // 不预置锚点，保证用户第一下点的就是首句
        lapLabel = "选择循环区间：点击首句，再点击末句"
    }

    func tapLoopLineForSelection(_ idx: Int) {
        guard isSelectingLoopRange, (0..<sentences.count).contains(idx) else { return }
        let st = IntervalModel.selectionStep(anchor: loopSelAnchor, first: loopSelFirst, last: loopSelLast, tap: idx)
        loopSelAnchor = st.anchor; loopSelFirst = st.first; loopSelLast = st.last
        P.s = idx
        let r = IntervalModel.rangeForLines(sentences: sentences, first: st.first, last: st.last, delayMs: subtitleDelayMs)
        let durTxt = r.map { String(format: "%.1f 秒", Double($0.endMs - $0.startMs) / 1000.0) } ?? ""
        lapLabel = st.anchor == nil
            ? "已选 \(st.last - st.first + 1) 句（\(durTxt)）· 点「开始循环」或继续点新起点"
            : "起点第 \(idx + 1) 句 · 再点结束句确定范围"
    }

    func confirmLoopSelection() {
        guard let f = loopSelFirst, let l = loopSelLast,
              let r = IntervalModel.rangeForLines(sentences: sentences, first: f, last: l, delayMs: subtitleDelayMs) else {
            app.showToast("请先点击选择要循环的句子")
            return
        }
        let lo = min(f, l), hi = max(f, l)
        isSelectingLoopRange = false; loopSelAnchor = nil
        P.s = lo
        saveProgressSnapshot()
        startABLoop(a: r.startMs, b: r.endMs, explicitFirst: lo, explicitLast: hi)
        app.showToast("已开启 \(hi - lo + 1) 句连续区间循环")
    }

    func cancelLoopSelection() {
        isSelectingLoopRange = false; loopSelAnchor = nil
        lapLabel = "自由精听 · 点句即播"
    }

    // MARK: - 字幕偏移、连续通读与三遍学习法

    func adjustSubtitleDelay(by deltaMs: Int) {
        let next = IntervalModel.clampSubtitleDelay(subtitleDelayMs + deltaMs)
        guard next != subtitleDelayMs else { app.showToast("字幕偏移已到 ±3.0s 边界"); return }
        let diff = next - subtitleDelayMs
        subtitleDelayMs = next
        app.prefs.subtitleDelayMs = next
        app.savePrefs()
        if abLoopOn, let a = abA, let b = abB {
            startABLoop(a: max(0, a + diff), b: max(a + diff + 200, b + diff), explicitFirst: abExplicitFirst, explicitLast: abExplicitLast)
        }
        app.showToast(next == 0 ? "字幕偏移已归零" : "字幕时间偏移 \(next > 0 ? "+" : "")\(String(format: "%.1f", Double(next) / 1000.0))s（音频点播放区间同步平移）")
    }

    func setAutoAdvanceSentence(_ on: Bool) {
        autoAdvanceSentence = on
        app.prefs.autoAdvanceSentence = on
        app.savePrefs()
        app.showToast(on ? "已开启连续通读：播完当前句自动接下一整句" : "已切回逐句精听：每句播完暂停，便于反复琢磨")
    }

    static func threePassTitle(_ pass: Int) -> String {
        switch pass {
        case 1: return "第 1 遍 · 看懂剧情"
        case 2: return "第 2 遍 · 听清表达"
        case 3: return "第 3 遍 · 开口模仿"
        default: return "自由精听"
        }
    }

    static func threePassDesc(_ pass: Int) -> String {
        switch pass {
        case 1: return "词下释义 + 连续通读，先不暂停不查词，弄清这段在讲什么"
        case 2: return "英文字幕 + 逐句精听，听不清的句子反复听或圈选区间循环"
        case 3: return "隐藏字幕 + 跟读模仿，每次挑 3～5 个重点句录音对照"
        default: return "自由精听"
        }
    }

    func applyThreePass(_ pass: Int) {
        if mode != .freeListen { switchMode(.freeListen) }
        threePassStage = pass
        epoch += 1; scheduleTask?.cancel()
        switch pass {
        case 1:
            setSubMode(.gloss)
            setAutoAdvanceSentence(true)
        case 2:
            setSubMode(.english)
            setAutoAdvanceSentence(false)
        case 3:
            setSubMode(.hidden)
            setAutoAdvanceSentence(false)
        default:
            threePassStage = 0
        }
        lapLabel = "已应用「\(Self.threePassTitle(pass))」：\(Self.threePassDesc(pass))"
        app.showToast("\(Self.threePassTitle(pass)) · \(Self.threePassDesc(pass))")
    }

    // MARK: - 区间原声物理导出与词级回放

    func exportCurrentSentenceClip() {
        guard let s = curSentence else { app.showToast("当前无字幕句子可导出"); return }
        let name = "句子\(P.s + 1)_\(s.startMs)ms"
        guard let local = localAudioURL ?? localCacheHit() else {
            app.showToast("原声尚未缓存到本机：请先完整播放一次本课程缓存音频，再导出精确片段")
            return
        }
        let a = max(0, s.startMs + subtitleDelayMs), b = max(a + 200, s.endMs + subtitleDelayMs)
        let na = nextSentenceStartMs(forIndex: P.s)
        let wc = max(1, s.text.split(whereSeparator: { $0.isWhitespace }).count)
        Task { [weak self] in
            guard let self else { return }
            if let clip = await SentenceClipBuilder.shared.build(source: local, approxA: a, approxB: b, nextA: na, wordCount: wc) {
                self.exportLocalAudioClip(startMs: clip.cutStartMs, endMs: clip.cutEndMs, defaultName: name)
            } else {
                let tight = IntervalModel.tightSentenceRange(for: s, delayMs: self.subtitleDelayMs, nextStartMs: na)
                self.exportLocalAudioClip(startMs: tight.startMs, endMs: tight.endMs, defaultName: name)
            }
        }
    }

    func exportABRangeClip() {
        guard let a = abA, let b = abB, b > a else { app.showToast("请先设置 AB 区间"); return }
        exportLocalAudioClip(startMs: a, endMs: b, defaultName: "AB区间_\(a)_\(b)")
    }

    func exportLocalAudioClip(startMs: Int, endMs: Int, defaultName: String) {
        guard let local = localAudioURL ?? localCacheHit() else {
            app.showToast("原声尚未缓存到本机：请先完整播放一次本课程缓存音频，再导出精确片段")
            return
        }
        let panel = NSSavePanel()
        panel.title = "导出原声音频片段（m4a）"
        panel.nameFieldStringValue = "\(course.id)_\(defaultName).m4a"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        Task { [weak self] in
            do {
                _ = try await ClipExtractor.exportM4A(source: local, startMs: startMs, endMs: endMs, to: dest)
                self?.app.showToast("已导出原声片段到 \(dest.lastPathComponent)")
            } catch {
                self?.app.showToast(error.localizedDescription)
            }
        }
    }

    func playWordExcerpt(_ w: AlignedRefWord) {
        // 漏读或词时间不可用：用英文 TTS 示范该词读音，绝不拿邻近词的录音冒充
        if w.status == .missing || w.audioRange == nil || shadowCompare == nil {
            wordSpeaker.synth.rate = 152
            wordSpeaker.speak(w.text)
            app.showToast("示范读音（未识别到该词）：\(w.text)")
            return
        }
        guard let range = w.audioRange else { return }
        let recPath = shadowCompare!.recPath
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: recPath)),
              let parsed = AudioSignal.parseWavPCM16(data) else {
            wordSpeaker.synth.rate = 152
            wordSpeaker.speak(w.text)
            return
        }
        do {
            let path = try ClipExtractor.writeWordExcerpt(samples: parsed.samples, sampleRate: parsed.sampleRate,
                                                          startMs: range.startMs, endMs: range.endMs,
                                                          paddingMs: 60, tag: w.text)
            preview.play(path: path)
        } catch {
            app.showToast("片段回放失败：\(error.localizedDescription)")
        }
    }

    func speakShadowTips() {
        let tips = shadowCompare?.tips ?? lastScore?.tips ?? []
        guard !tips.isEmpty else { app.showToast("暂无跟读建议，先录一遍跟读"); return }
        if tipSynth.isSpeaking { tipSynth.stopSpeaking() }
        if let zh = NSSpeechSynthesizer.availableVoices.first(where: { $0.rawValue.contains("zh_CN") || $0.rawValue.contains("zh-CN") }) {
            tipSynth.setVoice(zh)
        }
        tipSynth.rate = 175
        tipSynth.startSpeaking(tips.joined(separator: "；"))
    }

    func playReferenceClip() {
        if let cmp = shadowCompare, !cmp.refWavPath.isEmpty, FileManager.default.fileExists(atPath: cmp.refWavPath) {
            preview.play(path: cmp.refWavPath) // 精确截取的本地原声片段，零 seek 延迟
            return
        }
        if let s = curSentence { previewSentenceAudio(s) }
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

// MARK: - 100LS 听说模式（复用播放、字幕、词卡、语速与录音评分，仅学习推进逻辑不同）

extension PracticeSession {
    var ls100StageTitle: String { ls100Progress.lsStage.shortTitle }
    var lsSentenceProgress: LS100SentenceProgress { ls100Progress.progress(forSentence: P.s) }
    var lsIsTargetMet: Bool { lsSentenceProgress.isTargetMet(target: ls100Progress.targetPasses) }

    func enterLS100Stage(_ stageRaw: Int, autoplay: Bool) {
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
        abLoopOn = false; abA = nil; abB = nil; abExplicitFirst = nil; abExplicitLast = nil
        loopCurrentSentence = false
        player.stopRepeat()
        player.stop()
        P.playing = false; P.paused = false; P.recording = false
        ls100Progress.stage = min(LS100Stage.sectionShadowing.rawValue, max(0, stageRaw))
        ls100Progress.sentenceIndex = P.s
        lsPhase = .idle
        lsSpeakRemaining = 0
        persistLS100()

        switch ls100Progress.lsStage {
        case .blindOverview, .sectionShadowing:
            setSubMode(.hidden)
            lapLabel = ls100Progress.lsStage == .blindOverview
                ? "100LS ① 盲听通览 · 无字幕完整听本节一遍"
                : "100LS ④ 整节盲跟 · 无字幕连续影子跟读"
        case .transcriptStudy:
            if subMode == .hidden { setSubMode(.english) }
            lapLabel = "100LS ② 字幕精解 · 点句即播、点词查义、AI 讲句"
        case .sentenceLoop:
            setSubMode(.hidden)
            let p = lsSentenceProgress
            lapLabel = "100LS ③ 单句循环 · 当前 \(p.completedPasses)/\(ls100Progress.targetPasses) 遍（听 \(p.listenCount)·说 \(p.speakCount)）"
        }

        guard autoplay, streamReady else { return }
        switch ls100Progress.lsStage {
        case .blindOverview, .sectionShadowing: playLS100Range()
        case .sentenceLoop: playLS100ListenPass()
        case .transcriptStudy: break
        }
    }

    func advanceLS100ToNextStage() {
        let next = min(LS100Stage.sectionShadowing.rawValue, ls100Progress.stage + 1)
        enterLS100Stage(next, autoplay: next != LS100Stage.transcriptStudy.rawValue)
    }

    func playLS100Range() {
        guard streamReady, let url = effectiveAudioURL() else { retryStream(); return }
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
        sentencePlayToken += 1
        let myEpoch = epoch
        let myStage = ls100Progress.lsStage
        player.stopRepeat()
        P.playing = true; P.paused = false; P.recording = false
        lsPhase = .listen
        setSubMode(.hidden)
        lapLabel = myStage == .blindOverview ? "盲听通览播放中 · 不看字幕抓整体剧情" : "整节盲跟影子跟读中 · 脱稿大声跟读"
        player.prepareAndPlay(url: url, startMs: max(0, section.startMs), endMs: max(section.startMs + 1000, section.endMs), speed: speed) { [weak self] in
            guard let self, self.epoch == myEpoch, self.mode == .ls100 else { return }
            self.P.playing = false; self.P.paused = false
            self.lsPhase = .done
            if myStage == .sectionShadowing {
                self.app.markSectionDone(self.course.id, self.section.n)
                self.lapLabel = "整节盲跟完成！本节已标记完成"
                self.app.showToast("100LS 整节盲跟完成，本节已标记为已学习")
            } else {
                self.lapLabel = "盲听完成 · 点空格或「下一步」进入字幕精解"
            }
        }
    }

    func playLS100ListenPass() {
        guard !sentences.isEmpty, let s = curSentence else { return }
        guard streamReady else { retryStream(); return }
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
        sentencePlayToken += 1
        let myTok = sentencePlayToken
        let playEpoch = epoch
        lsPhase = .listen
        P.playing = true; P.paused = false; P.recording = false
        setSubMode(.hidden)
        let nextListen = min(ls100Progress.targetPasses, max(1, lsSentenceProgress.listenCount + 1))
        lapLabel = "盲听原声第 \(nextListen)/\(ls100Progress.targetPasses) 遍（字幕已隐藏，专心听音）"
        playExactSentence(s: s, idx: P.s, on: player, rate: speed, repeatRange: false,
                          isStillCurrent: { [weak self] in
                              guard let self else { return false }
                              return self.epoch == playEpoch && self.sentencePlayToken == myTok && self.mode == .ls100
                          }) { [weak self] in
            guard let self, self.epoch == playEpoch, self.mode == .ls100 else { return }
            self.ls100OnListenFinished()
        }
        prefetchSentenceClip(at: P.s + 1)
    }

    /// 纯重听（按 R / 重听按钮）：重新听一遍当前句并进入跟读留白，不额外乱序改遍数（本遍听次数由完成时累计）
    func ls100ReplayListenOnly() {
        playLS100ListenPass()
    }

    private func ls100OnListenFinished() {
        P.playing = false; P.paused = false
        ls100Progress.recordListen(si: P.s)
        persistLS100()
        guard ls100Progress.lsStage == .sentenceLoop else { return }

        if ls100Progress.autoSpeakWindow {
            lsPhase = .speak
            let total = LS100SectionProgress.speakWindowSeconds(sentenceDurMs: curSentence?.durMs ?? 3000, speed: speed)
            lsSpeakTotal = total
            lsSpeakRemaining = total
            if ls100Progress.showSubtitleOnSpeak { setSubMode(.english) } else { setSubMode(.hidden) }
            lapLabel = "轮到你开口复述（剩余 \(String(format: "%.1f", lsSpeakRemaining))s）· 空格提前完成本遍"
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] t in
                Task { @MainActor [weak self] in
                    guard let self, self.mode == .ls100, self.lsPhase == .speak, !self.P.recording else {
                        t.invalidate()
                        return
                    }
                    self.lsSpeakRemaining = max(0, self.lsSpeakRemaining - 0.05)
                    if self.lsSpeakRemaining <= 0 {
                        self.completeLSSpeakWindow()
                    } else if Int(self.lsSpeakRemaining * 20) % 20 == 0 {
                        self.lapLabel = "轮到你开口复述（剩余 \(String(format: "%.1f", self.lsSpeakRemaining))s）· 空格提前完成本遍"
                    }
                }
            }
            lsSpeakTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else {
            lsPhase = .idle
            if ls100Progress.showSubtitleOnSpeak { setSubMode(.english) }
            lapLabel = "听原声完毕 · 大声复述后按空格（或点录音评分）计 1 遍说"
        }
    }

    func completeLSSpeakWindow() {
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        guard mode == .ls100 else { return }
        let outcome = ls100Progress.creditSpeakAndAdvance(si: P.s, sentenceDurMs: curSentence?.durMs ?? 3000, speed: speed)
        persistLS100()
        switch outcome {
        case .continueLoop(let nextListenNumber):
            lsPhase = .idle
            setSubMode(.hidden)
            let p = lsSentenceProgress
            lapLabel = "第 \(p.completedPasses)/\(ls100Progress.targetPasses) 遍听说完成（下一遍听第 \(nextListenNumber) 遍）…"
            schedule(afterMs: 280) { [weak self] in
                guard let self, self.mode == .ls100, self.lsPhase == .idle else { return }
                self.playLS100ListenPass()
            }
        case .reachedTarget:
            lsPhase = .done
            setSubMode(.english)
            let p = lsSentenceProgress
            lapLabel = "🎉 本句已达 \(ls100Progress.targetPasses) 遍听说！听 \(p.listenCount) · 说 \(p.speakCount)"
            if P.s == sentences.count - 1, !sentences.isEmpty {
                app.markSectionDone(course.id, section.n)
            }
            app.showToast("本句 100LS 已练满 \(ls100Progress.targetPasses) 遍听说！按 → 下一句继续")
        }
    }

    func handleLS100Primary() {
        if P.recording { finishRecordingAndScore(); return }
        guard !sentences.isEmpty else { toggleSegmentPlay(); return }
        guard streamReady else { retryStream(); return }
        switch ls100Progress.lsStage {
        case .blindOverview, .sectionShadowing:
            if lsPhase == .done {
                if ls100Progress.lsStage == .blindOverview { enterLS100Stage(LS100Stage.transcriptStudy.rawValue, autoplay: false) }
                else { playLS100Range() }
            } else if player.isPlaying {
                pausePlayback()
            } else if P.paused {
                P.paused = false; P.playing = true
                player.resume()
            } else {
                playLS100Range()
            }
        case .transcriptStudy:
            toggleFreePlay()
        case .sentenceLoop:
            if lsPhase == .speak {
                completeLSSpeakWindow()
            } else if lsPhase == .listen && player.isPlaying {
                pausePlayback()
            } else if lsPhase == .done {
                // 已达标后按空格：亮字幕复看一遍当前句
                if subMode == .hidden { setSubMode(.english) } else { setSubMode(.hidden) }
            } else if lsSentenceProgress.listenCount > lsSentenceProgress.speakCount {
                completeLSSpeakWindow()
            } else {
                playLS100ListenPass()
            }
        }
    }

    private func onLS100SentenceChanged(wasActive: Bool) {
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        ls100Progress.sentenceIndex = P.s
        persistLS100()
        switch ls100Progress.lsStage {
        case .sentenceLoop:
            lsPhase = .idle
            let p = lsSentenceProgress
            if wasActive {
                playLS100ListenPass()
            } else {
                setSubMode(.hidden)
                lapLabel = "100LS 单句循环 · 第 \(P.s + 1)/\(sentences.count) 句 · 当前 \(p.completedPasses)/\(ls100Progress.targetPasses) 遍（空格开始）"
            }
        case .transcriptStudy:
            lsPhase = .idle
            if wasActive { playFreeCurrent() } else { lapLabel = "字幕精解 · 已选第 \(P.s + 1) 句，空格播放" }
        case .blindOverview, .sectionShadowing:
            break
        }
    }

    func setLS100TargetPasses(_ n: Int) {
        ls100Progress.setTarget(n)
        persistLS100()
        if lsPhase == .done && !lsIsTargetMet { lsPhase = .idle }
        if ls100Progress.lsStage == .sentenceLoop {
            lapLabel = "100LS 目标已设为 \(ls100Progress.targetPasses) 遍 · 当前 \(lsSentenceProgress.completedPasses)/\(ls100Progress.targetPasses) 遍"
        }
    }

    func setLS100AutoSpeakWindow(_ on: Bool) {
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        ls100Progress.autoSpeakWindow = on
        if !on && lsPhase == .speak { lsPhase = .idle }
        persistLS100()
    }

    func setLS100ShowSubOnSpeak(_ on: Bool) {
        ls100Progress.showSubtitleOnSpeak = on
        persistLS100()
    }

    func resetCurrentLSSentence() {
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        ls100Progress.resetSentence(P.s)
        lsPhase = .idle
        persistLS100()
        if streamReady { playLS100ListenPass() } else { retryStream() }
        app.showToast("已重置本句 100LS 遍数，从第 1 遍重新开始")
    }

    func jumpToLSSentenceFromLoop(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        jumpToSentence(idx)
    }

    private func creditLS100FromRecording(sc: ShadowScore.Result) {
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        ls100Progress.recordSpeak(si: P.s)
        persistLS100()
        let p = lsSentenceProgress
        if ls100Progress.lsStage == .sentenceLoop {
            if p.isTargetMet(target: ls100Progress.targetPasses) {
                lsPhase = .done
                setSubMode(.english)
            } else {
                lsPhase = .idle
            }
            lapLabel = "录音已计开口 · 累计听说 \(p.completedPasses)/\(ls100Progress.targetPasses) 遍（\(sc.valid ? "\(sc.total)分" : sc.grade)）"
        }
    }

    private func persistLS100() {
        app.saveLS100Progress(ls100Progress, vid: course.id, sec: section.n)
    }
}
