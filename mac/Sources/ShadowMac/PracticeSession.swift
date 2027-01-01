import Foundation
import SwiftUI
import ShadowCore


/// 单句卡片内的即时操作回执（直接显示在被点击的那张卡片上，而不是只出现在全局角落）。
struct CardActionNotice: Equatable {
    var icon: String
    var text: String
    var tone: String
    var serial: Int
}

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
    /// 英文（或词下释义）字幕下方是否附带中文字幕译文；默认关闭，用户手动开启后持久化
    @Published var showChineseUnderEnglish: Bool = AppSettings.bool("shadow.showChineseUnderEnglish", default: true)
    /// 用户在本学习页手动修改过字幕显示后锁定：后续点播放、切句、录音或自动推进绝不再偷偷覆盖字幕
    @Published private(set) var userCustomizedSubMode: Bool = false
    /// 用户在本学习页手动开关过单句循环后保持粘性（仅在允许单句循环的阶段不自动关闭）
    private var userCustomizedLoopSingle: Bool = false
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
    @Published var rangeDisplayIdx: Int? // 区间/连续跟播（100LS 整节、多句 AB、进度条连续播放、跨句快进）时字幕卡与右侧逐句列表共同跟随声音所在的句下标
    private var rangeFollowTimer: Timer?
    private var autoplayOnEnter: Bool
    private var micRequestToken = 0
    private var hardCheckedForStep: Int?
    @Published var zhProgressText: String = ""
    /// 100LS 第2遍：本节中文字幕未全部就绪时挂起播放（视频与声音均保持暂停），全部就绪后自动起播
    @Published var waitingForZhSubtitles: Bool = false
    @Published var zhWaitError: String = ""
    /// 用户显式点了「不等字幕直接播放」后本次阶段内不再拦截
    @Published var zhAllowPlayEarly: Bool = false
    var zhWaitToken = 0
    /// 原视频画面就绪闸门：原视频拉流/首帧未上屏时不先放声音，就绪后自动执行挂起的播放动作
    @Published var originalVideoExpected: Bool = false
    @Published var originalVideoReady: Bool = false
    @Published var originalVideoPreparing: Bool = false
    @Published var waitingForOriginalVideo: Bool = false
    /// 用户显式点「不等画面，先听声音」后本次会话内不再被画面闸门拦截
    @Published var videoAllowPlayEarly: Bool = false
    var pendingAfterOriginalVideo: (() -> Void)?
    @Published var autoRepeatBlind = false
    private var lsSpeakTimer: Timer?
    private var zhPollTask: Task<Void, Never>?

    // 腾讯云口语评测（SOE）与字幕重校状态
    @Published var soeResultsByStart: [Int: SOEEvaluation] = [:]
    /// 最近一次起播是否为单句播放（←/→ 切句或第3/4步）；用于暂停后按空格恢复当前句而不是跳回整节开头
    private var lastPlaybackWasSingleSentence = false
    @Published var soeLoading = false
    @Published var soeErr: String = ""
    private var soeToken = 0

    // 单句列表原位反馈状态（v1.6.1：每个按钮点击后都有明确的卡片内状态与视觉反馈）
    @Published var cardNotices: [Int: CardActionNotice] = [:]
    @Published var preparingSentenceIdx: Int?
    @Published var micStartingSentenceIdx: Int?
    @Published var recordingSentenceIdx: Int?
    @Published var previewSentenceStartMs: Int?
    @Published var lastScoreStartMs: Int?
    private var noticeSerialCounter = 0
    private var noticeClearTasks: [Int: Task<Void, Never>] = [:]
    private var preparingWatchTask: Task<Void, Never>?
    @Published var repairJobId: String = ""
    @Published var repairStatusText: String = ""
    @Published var repairingCaptions = false

    // 跟读对照台（v1.3.0：去头静音叠加波形 + 本机词匹配 + 词片段回放）
    @Published var shadowCompare: ShadowCompareData?
    @Published var compareLoading = false
    let wordSpeaker = SpeechSpeaker()
    private let tipSynth = NaturalSpeechHandle()
    private var compareToken = 0
    private var abHandleSnapshot: (a: Int?, b: Int?, on: Bool)?

    // 三卡精讲
    @Published var activeLesson: IntensiveLesson?
    @Published var lessonLoading = false
    // v2.0 增量：一键跟读姿势、临时揭晓、右侧对话与自定义 Prompt 运行态
    @Published var poseState = ShadowPoseState()
    @Published var revealedStartMs: Int? = nil
    var reconcilingPose = false
    @Published var chatMessages: [PracticeChatTurn] = []
    @Published var chatLoading = false
    @Published var promptOutput = ""
    @Published var promptLoading = false
    @Published var activePromptTitle = ""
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
    @Published var phraseSelection = PhraseSelectionState()
    @Published var showLoopSheet = false
    @Published var aiSheetOpen = false
    @Published var aiSections: [AISection] = []
    @Published var aiTag: String = AiTemplates.TAG_LOCAL
    @Published var aiPromptText: String = ""
    @Published var aiShowPrompt = false
    @Published var aiLoading = false
    @Published var aiErr: String = ""
    @Published var aiIsDeep: Bool = false

    // 录音评分结果与小结
    @Published var lastScore: ShadowScore.Result?
    @Published var summaryOpen = false
    @Published var nextSectionCandidate: CourseSection?
    /// 「完整开始 / 全课完整模式」：整门课合并为一个完整学习单元（不分小节），本节列表为全课全部字幕句、时间轴覆盖整条视频
    @Published var fullCourseMode: Bool = false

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

    init(app: AppState, full: Video, section: CourseSection, resumeS: Int = 0, quick: Bool = false, mode: PracticeMode = .sevenStep,
         resumeStep: Int? = nil, autoplayOnEnter: Bool = true, fullCourseMode: Bool = false) {
        self.app = app
        self.course = full
        let effectiveSection: CourseSection = fullCourseMode
            ? (FullCoursePlanner.mergedSection(in: full.sections, courseDurationSec: full.durationSec) ?? section)
            : section
        self.section = effectiveSection
        self.autoplayOnEnter = autoplayOnEnter
        self.mode = effectiveSection.sentences.isEmpty ? .freeListen : mode
        let initialS = min(max(0, resumeS), max(0, effectiveSection.sentences.count - 1))
        let initialStep = ModePolicy.validResumeStep(resumeStep ?? 0, quick: quick)
        var p = PracticeState(s: initialS, step: initialStep)
        if quick { p.resetQuick(s: initialS); p.step = initialStep; p.cc = Steps.CC[p.step] } else { p.reset(s: initialS, step: initialStep) }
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
        if mode == .ls100 {
            self.subMode = initialLS.lsStage.defaultSubtitleMode
            self.ccOn = self.subMode != .hidden
            self.P.cc = self.ccOn
        }
        self.fontSize = app.prefs.fontSize
        self.speed = Float(app.prefs.defaultSpeed)
        self.subtitleDelayMs = app.prefs.subtitleDelayMs
        self.autoAdvanceSentence = app.prefs.autoAdvanceSentence || fullCourseMode
        self.fullCourseMode = fullCourseMode
        // 本地视频在原生模式下 ensureStreamAndStart() 毫秒级返回，早于 VideoStageView.onAppear：
        // 在 init 阶段就登记 originalVideoExpected，防止先抢跑起播再被 videoGateLoadingStarted 打断导致无声无画。
        let normBase = APIClient.shared.normalizeBase(app.baseURL)
        let isHeadlessAudit = CommandLine.arguments.contains("--mode-audit")
        if !isHeadlessAudit && full.isLocalVideo && !full.noOriginalVideo && LocalEngine.isLocalhostURL(normBase) {
            self.originalVideoExpected = true
            self.originalVideoReady = false
            self.originalVideoPreparing = true
        }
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
    var displaySentenceIndex: Int {
        if let r = rangeDisplayIdx, (0..<sentences.count).contains(r) { return r }
        return P.s
    }
    var displaySentence: Sentence? {
        sentences.indices.contains(displaySentenceIndex) ? sentences[displaySentenceIndex] : nil
    }
    var isShadowPending: Bool { shadowPending }
    /// 100LS 整节听读阶段（第1/2/5遍）保护原书理论，不开单句/AB 自由循环；第3/4步与七步/自由精听可用。
    var canUseSentenceLoopTools: Bool {
        mode != .ls100 || ModePolicy.ls100AllowsLoopTools(ls100Progress.lsStage)
    }
    var secWpm: Int { section.wpm > 0 ? section.wpm : course.wpm }
    var stepLabel: String { P.quick ? Steps.quickName(P.step) : Steps.name(P.step, loopCfg) }
    /// 原视频初始定位秒数：优先取音频当前时钟，尚未起播时直接定位到本节/本句起点（避免先 seek 到 0.0s 黑屏再二次重定位）
    var initialVideoStartSec: Double {
        if player.currentAbsMs > 10 {
            return player.currentAbsMs / 1000.0
        }
        let ms = curSentence?.startMs ?? section.startMs
        return Double(max(0, ms)) / 1000.0
    }

    var shouldHoldOriginalVideo: Bool {
        ModePolicy.shouldHoldForOriginalVideo(videoExpected: originalVideoExpected, videoReady: originalVideoReady, allowEarly: videoAllowPlayEarly)
    }
    var primaryButtonTitle: String {
        if waitingForOriginalVideo && !player.isPlaying { return "画面准备中…" }
        if mode == .ls100 {
            if streamFailed != nil && !streamReady { return "重试音频" }
            if P.recording { return "结束并评分" }
            switch ls100Progress.lsStage {
            case .blindPass:
                if lsPhase == .done { return "重听第1遍" }
                return player.isPlaying ? "暂停本段" : "播放本节（无字幕）"
            case .zhSubtitle:
                if player.isPlaying { return "暂停本节" }
                return lsPhase == .done ? "再看一遍中文字幕" : "播放本节（中文字幕）"
            case .enSubtitle:
                if player.isPlaying { return "暂停本句" }
                return P.paused ? "继续本句" : "播放本句"
            case .segmentDrill:
                if lsPhase == .speak { return "完成本遍复述" }
                if lsPhase == .listen && player.isPlaying { return "暂停原声" }
                if lsPhase == .done { return "再练一轮" }
                return "开始听说循环"
            case .blindHundred:
                if lsPhase == .done { return ls100Progress.isBlindTargetMet ? "再刷一遍" : "继续下一遍盲跟" }
                return player.isPlaying ? "暂停盲跟" : "播放本节（盲跟）"
            }
        }
        if mode == .freeListen {
            if streamFailed != nil && !streamReady { return "重试音频" }
            if sentences.isEmpty {
                return ModePolicy.intervalPrimaryTitle(playerPlaying: player.isPlaying, paused: P.paused, streamFailed: false)
            }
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
        if focusTimer == nil { startFocusTimer() }
        if mode == .freeListen && speed != 1.0 { player.updateRate(speed) }
        Task { await ensureStreamAndStart() }
    }

    func stopAll() {
        cancelZhWait()
        cancelOriginalVideoHold()
        epoch += 1; sentencePlayToken += 1; previewToken += 1
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        zhPollTask?.cancel(); zhPollTask = nil
        soeToken += 1; soeLoading = false
        scheduleTask?.cancel(); scheduleTask = nil
        focusTimer?.invalidate(); focusTimer = nil
        abLoopOn = false; abExplicitFirst = nil; abExplicitLast = nil
        isSelectingLoopRange = false; loopSelAnchor = nil
        compareToken += 1; compareLoading = false
        shadowPending = false; replayOnce = false
        hardChain = []; hardChainPos = 0
        micRequestToken += 1
        stopRangeFollow()
        flushFocus()
        if recorder.isRecording { _ = recorder.stop() }
        recordingSentenceIdx = nil
        micStartingSentenceIdx = nil
        preparingWatchTask?.cancel(); preparingWatchTask = nil
        preparingSentenceIdx = nil
        previewToken += 1; previewSentenceStartMs = nil
        cardNotices.removeAll()
        noticeClearTasks.values.forEach { $0.cancel() }
        noticeClearTasks.removeAll()
        P.recording = false
        player.releaseAll()
        urlPreview.stop()
        preview.stop()
        app.saveLastSession(LastSession(vid: course.id, sec: self.fullCourseMode ? FullCoursePlanner.fullCourseSectionN : section.n, s: P.s, step: P.step, quick: P.quick, isRest: section.sentences.isEmpty, restIndex: 0))
        app.saveStudyNow()
    }

    func suspendAudioOnBackground() {
        // 切走练习页到后台：停原声与所有辅助试听，取消遍间/句间延迟任务，停 100LS 跟读倒计时；
        // 若正在录音则立即结算出分，避免后台麦克风空录到 30s 后卡死 P.recording。
        epoch += 1
        scheduleTask?.cancel(); scheduleTask = nil
        shadowPending = false; replayOnce = false
        micRequestToken += 1
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        if lsPhase == .speak || lsPhase == .listen { lsPhase = .idle }
        stopRangeFollow()
        cancelZhWait()
        cancelOriginalVideoHold()
        if player.isPlaying || player.isPreparing {
            pausePlayback()
        } else {
            player.pause(); P.playing = false; P.paused = true
        }
        stopAuxiliaryPlayback()
        if recorder.isRecording || P.recording { finishRecordingAndScore() }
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
            if !autoplayOnEnter {
                autoplayOnEnter = false
                prepareIdleReadyLabel()
                return
            }
            if holdPlaybackForOriginalVideo({ [weak self] in self?.startEntryPlaybackAfterStreamReady() }) { return }
            startEntryPlaybackAfterStreamReady()
            return
        }
        if streamPreparing { return }
        streamPreparing = true
        streamFailed = nil
        lapLabel = "正在在线取流…"
        do {
            let info = try await APIClient.shared.stream(app.baseURL, course.id)
            proxyPath = info.resolvedURLPath
            if let u = app.audioProxyURL(info.resolvedURLPath), u.isFileURL, FileManager.default.fileExists(atPath: u.path) {
                localAudioURL = u
                cacheDone = true
                cacheFraction = 1
                cacheText = "本机音频已就绪"
            }
            streamReady = true
            streamPreparing = false
            lapLabel = ""
            if !autoplayOnEnter {
                autoplayOnEnter = false
                prepareIdleReadyLabel()
                startCachingAudio(proxyPath: info.resolvedURLPath)
                return
            }
            startCachingAudio(proxyPath: info.resolvedURLPath)
            if holdPlaybackForOriginalVideo({ [weak self] in self?.startEntryPlaybackAfterStreamReady() }) { return }
            startEntryPlaybackAfterStreamReady()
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
                // 不在缓存完成瞬间 releaseAll 打断当前播放（原先 100LS 会被 startStep 重置暂停）；
                // localAudioURL 已更新，下一次单句/区间起播会自动切到本地精剪与物理切片。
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

    /// 全课程所有带字幕句子（按时间升序），用于跨小节查找下一句起点，修复小节末句 nextA=nil 带进下一段首词的问题。
    var allCourseSentences: [Sentence] {
        course.sections.flatMap(\.sentences).sorted { $0.startMs < $1.startMs }
    }

    private func nextSentenceStartMs(forIndex idx: Int?) -> Int? {
        guard let idx, sentences.indices.contains(idx) else { return nil }
        let curStart = sentences[idx].startMs
        let baseA = curStart + subtitleDelayMs
        let nextAbs = allCourseSentences.first(where: { $0.startMs > curStart + 50 })?.startMs
            ?? (sentences.indices.contains(idx + 1) ? sentences[idx + 1].startMs : nil)
        guard let nAbs = nextAbs else { return nil }
        let na = nAbs + subtitleDelayMs
        return na > baseA + 250 ? na : nil
    }

    private func prevSentenceEndMs(forIndex idx: Int?) -> Int? {
        guard let idx, sentences.indices.contains(idx) else { return nil }
        let curStart = sentences[idx].startMs
        let prevAbs = allCourseSentences.last(where: { $0.endMs <= curStart + 50 && $0.startMs < curStart - 20 })?.endMs
            ?? (idx > 0 ? sentences[idx - 1].endMs : nil)
        guard let pAbs = prevAbs else { return nil }
        let pe = max(0, pAbs + subtitleDelayMs)
        let baseA = max(0, curStart + subtitleDelayMs)
        return pe <= baseA ? pe : nil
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
        let pe = prevSentenceEndMs(forIndex: idx)
        let wc = max(1, s.text.split(whereSeparator: { $0.isWhitespace }).count)
        let lwStart = s.words.last.map { a + $0.t }
        let lwEnd = s.words.last?.e.map { a + $0 }
        let lwText = s.words.last?.w ?? ""
        Task.detached(priority: .utility) {
            _ = await SentenceClipBuilder.shared.build(source: local, approxA: a, approxB: b, nextA: na, wordCount: wc, lastWordStartAbsMs: lwStart, lastWordText: lwText, lastWordEndAbsMs: lwEnd, prevEndAbsMs: pe)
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
        let pe = prevSentenceEndMs(forIndex: idx)
        let wc = max(1, s.text.split(whereSeparator: { $0.isWhitespace }).count)
        let lwStart = s.words.last.map { a + $0.t }
        let lwEnd = s.words.last?.e.map { a + $0 }
        let lwText = s.words.last?.w ?? ""
        // 先停旧声，避免解码窗口期间上一句尾巴还在响
        targetPlayer.pause()
        // 超长单句（> 15s，如电影大段独白）直接由本机 AVPlayer 精确区间直播（毫秒级秒开），避免阻塞解码 200MB 音轨 1 秒+
        if (b - a) <= 15_000, let local = localAudioURL ?? localCacheHit() {
            Task { [weak self] in
                let clip = await SentenceClipBuilder.shared.build(source: local, approxA: a, approxB: b, nextA: na, wordCount: wc, lastWordStartAbsMs: lwStart, lastWordText: lwText, lastWordEndAbsMs: lwEnd, prevEndAbsMs: pe)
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

    private func startEntryPlaybackAfterStreamReady() {
        if mode == .ls100 {
            enterLS100Stage(ls100Progress.stage, autoplay: ls100Progress.lsStage != .enSubtitle)
        } else if mode == .freeListen {
            if sentences.isEmpty { startSegmentLap() }
            else { lapLabel = "自由精听就绪 · 点句子即播，空格暂停/播放" }
        } else if P.isUserStep || !sentences.isEmpty {
            startStep()
        } else {
            startSegmentLap()
        }
    }

    private func playRange(startMs: Int, endMs: Int, onEnd: @escaping () -> Void) {
        if holdPlaybackForOriginalVideo({ [weak self] in self?.playRange(startMs: startMs, endMs: endMs, onEnd: onEnd) }) { return }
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
        if recorder.isRecording || P.recording { finishRecordingAndScore() }
        stopAuxiliaryPlayback()
        stopRangeFollow()
        isSelectingLoopRange = false
        guard mode == .sevenStep, !section.sentences.isEmpty else { startSegmentLap(); return }
        epoch += 1
        scheduleTask?.cancel()
        replayOnce = false
        shadowPending = false
        hardChain = []; hardChainPos = 0
        abLoopOn = false
        player.pause()
        P.playing = false; P.paused = false; P.recording = false
        let stepSub: SubtitleDisplayMode = Steps.CC[P.step] ? (subMode == .gloss ? .gloss : .english) : .hidden
        applyAutomaticSubMode(stepSub)
        P.elapsedMs = 0

        if P.isUserStep {
            if hardCheckedForStep != P.step {
                initHardChecked()
                hardCheckedForStep = P.step
            }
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
        // 状态机已立即推进 P.step / repeatCount；若用户未手动锁定字幕则同步步默认字幕，已锁定则保持用户选择
        applyAutomaticSubMode(Steps.CC[P.step] ? (subMode == .gloss ? .gloss : .english) : .hidden)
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
            completeCurrentSectionFlow()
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
        applyAutomaticSubMode(Steps.CC[P.step] ? (subMode == .gloss ? .gloss : .english) : .hidden)
        lapLabel = "无音频字幕练习 · 已推进到「\(stepLabel)」"
        if P.step >= 6 { completeCurrentSectionFlow() }
    }

    /// 练习流程完成出口：
    /// - 单节模式：标记本节完成并弹本节总结；
    /// - 全课完整模式（整课合并为一个大节）：中途句子走完当前七步流程自动进入下一句，只有学到全课最后一句才标记整课完成并弹整课总结。
    func completeCurrentSectionFlow() {
        if fullCourseMode {
            if P.s < sentences.count - 1 {
                let wasQuick = P.quick
                let nextIdx = P.s + 1
                P.reset(s: nextIdx, step: 0)
                P.quick = wasQuick
                applyAutomaticSubMode(P.cc ? (subMode == .gloss ? .gloss : .english) : .hidden)
                saveProgressSnapshot()
                lapLabel = "整课完整模式 · 自动进入全课第 \(P.s + 1)/\(sentences.count) 句"
                startStep()
            } else {
                app.markSectionDone(course.id, FullCoursePlanner.fullCourseSectionN)
                nextSectionCandidate = nil
                P.playing = false; P.paused = true
                saveProgressSnapshot()
                lapLabel = "🎉 整课完整学习完成 · 全课 \(sentences.count) 句已全部学完"
                app.showToast("恭喜完成整课完整学习！")
                summaryOpen = true
            }
            return
        }
        app.markSectionDone(course.id, section.n)
        nextSectionCandidate = app.findNextSectionInFull(course, afterN: section.n)
        schedule(afterMs: 350) { [weak self] in
            self?.summaryOpen = true
        }
    }

    /// 退出全课完整模式：按当前句所属的真实小节切回单节会话（保留句子学习位置）
    func exitFullCourseMode() {
        guard fullCourseMode else { return }
        let startMs = curSentence?.startMs ?? section.startMs
        guard let realSec = FullCoursePlanner.containingSection(forStartMs: startMs, in: course.sections) else {
            fullCourseMode = false
            return
        }
        let realIdx = realSec.sentences.firstIndex(where: { $0.startMs == startMs }) ?? 0
        app.showToast("已退出全课完整模式，回到第 \(realSec.n) 节单节练习")
        app.startPractice(full: course, section: realSec, resumeS: realIdx, resumeStep: P.step)
    }

    /// 从头开始学习整课（重新创建干净的整课合并会话）
    func restartFullCourseFromBeginning() {
        app.startFullCoursePractice(full: course)
    }

    var fullCoursePositionText: String {
        "整课第 \(P.s + 1)/\(sentences.count) 句"
    }

    /// 点击视频中央大播放键：在七步跟读的「用户步骤（勾选难点/录音前）」直接播当前句，避免误把播放键当成「跳过/下一步」；其余模式走主播放逻辑。
    func playFromVideoCenter() {
        if mode == .sevenStep, Steps.USER[P.step], !P.recording {
            if !streamReady { retryStream(); return }
            if let s = curSentence {
                previewSentenceAudio(s)
            } else {
                handlePrimary()
            }
            return
        }
        handlePrimary()
    }

    func handlePrimary() {
        if waitingForOriginalVideo && !player.isPlaying {
            app.showToast("原视频画面还在准备，画面出来后自动播放；想先听声音可点「不等画面，先听声音」")
            return
        }
        if !streamReady {
            retryStream()
            return
        }
        if P.recording { finishRecordingAndScore(); return }
        if abLoopOn { toggleFreePlay(); return }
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
        if abLoopOn || mode == .freeListen { toggleFreePlay(); return }
        if mode == .ls100 { handleLS100Primary(); return }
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
        if holdPlaybackForOriginalVideo({ [weak self] in self?.resumePausedLap() }) { return }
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
        // 取消遍间/步间待执行的延迟任务与待录原声，防止暂停后自动响起或突然开始录音
        epoch += 1
        scheduleTask?.cancel()
        scheduleTask = nil
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        if shadowPending { shadowPending = false; micRequestToken += 1 }
        cancelZhWait()
        cancelOriginalVideoHold()
        // 区间跟播中暂停：把当前正在播放的句子落定为当前句，避免暂停瞬间字幕/右侧列表跳回旧句（尤其 97 遍整节播放）
        let pausedRangeIdx = rangeDisplayIdx
        stopRangeFollow(commitPosition: true)
        if mode == .ls100, let r = pausedRangeIdx, sentences.indices.contains(r) {
            P.s = r
            ls100Progress.sentenceIndex = r
            persistLS100()
        }
        stopAuxiliaryPlayback()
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
            case .blindPass, .zhSubtitle, .blindHundred: playLS100Range()
            case .enSubtitle: playFreeCurrent()
            case .segmentDrill: ls100ReplayListenOnly()
            }
            return
        }
        stopAuxiliaryPlayback()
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
        if fullCourseMode, P.s >= sentences.count - 1 {
            player.stop()
            P.playing = false; P.paused = true
            lapLabel = "已到全课最后一句（共 \(sentences.count) 句）"
            app.showToast("已经是全课的最后一句了")
            return
        }
        P.nextSentence(sentences.count)
        saveProgressSnapshot()
        if mode == .ls100 {
            if abLoopOn { abLoopOn = false; abExplicitFirst = nil; abExplicitLast = nil; player.stopRepeat() }
            onLS100SentenceChanged(wasActive: wasActiveBefore)
            return
        }
        if mode == .freeListen || abLoopOn { afterFreeSentenceSwitch(); return }
        applyAutomaticSubMode(Steps.CC[P.step] ? (subMode == .gloss ? .gloss : .english) : .hidden)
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
        if fullCourseMode, P.s <= 0 {
            app.showToast("已经是全课的第一句了")
            return
        }
        P.prevSentence(sentences.count)
        saveProgressSnapshot()
        if mode == .ls100 {
            if abLoopOn { abLoopOn = false; abExplicitFirst = nil; abExplicitLast = nil; player.stopRepeat() }
            onLS100SentenceChanged(wasActive: wasActiveBefore)
            return
        }
        if mode == .freeListen || abLoopOn { afterFreeSentenceSwitch(); return }
        applyAutomaticSubMode(Steps.CC[P.step] ? (subMode == .gloss ? .gloss : .english) : .hidden)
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
        if mode == .ls100 {
            if abLoopOn { abLoopOn = false; abExplicitFirst = nil; abExplicitLast = nil; player.stopRepeat() }
            onLS100SentenceChanged(wasActive: wasActiveBefore)
            return
        }
        if mode == .freeListen || abLoopOn { afterFreeSentenceSwitch(); return }
        applyAutomaticSubMode(Steps.CC[P.step] ? (subMode == .gloss ? .gloss : .english) : .hidden)
        startStep()
    }

    private func afterFreeSentenceSwitch() {
        let wasActive = player.isPlaying || P.playing
        stopRangeFollow(commitPosition: false)
        // 参考 leaveLoopIfOutside：点在循环区间外才解除 AB；点在区间内则保留 AB 并定位到该句
        if abLoopOn, let cur = curSentence,
           IntervalModel.shouldKeepLoopOnJump(sentence: cur, startMs: abA, endMs: abB, delayMs: subtitleDelayMs),
           let a = abA, let b = abB {
            if wasActive {
                epoch += 1; scheduleTask?.cancel()
                P.playing = true; P.paused = false
                let targetMs = max(a, min(cur.startMs + subtitleDelayMs, b - 150))
                player.seek(toAbsMs: targetMs)
                startRangeFollow(initialAbsMs: Double(targetMs))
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
        isSelectingLoopRange = false
        summaryOpen = false
        applyAutomaticSubMode(P.cc ? (subMode == .gloss ? .gloss : .english) : .hidden)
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
        applyAutomaticSubMode(P.cc ? (subMode == .gloss ? .gloss : .english) : .hidden)
        saveProgressSnapshot()
        startStep()
    }

    func setSpeed(_ v: Float) {
        speed = v
        P.speed = v
        player.updateRate(v)
        if !reconcilingPose {
            app.prefs.defaultSpeed = Double(v)
            app.savePrefs()
        }
        reconcileShadowPoseAfterManualChange()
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
        hardCheckedForStep = P.step
    }

    func confirmHardAndContinue() {
        epoch += 1; scheduleTask?.cancel()
        P.hardDone()
        applyAutomaticSubMode(Steps.CC[P.step] ? (subMode == .gloss ? .gloss : .english) : .hidden)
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
        app.saveLastSession(LastSession(vid: course.id, sec: self.fullCourseMode ? FullCoursePlanner.fullCourseSectionN : section.n, s: P.s, step: P.step, quick: P.quick, isRest: section.sentences.isEmpty, restIndex: 0))
    }

    // MARK: - 跟读录音与评分

    func startShadowRecording() { startShadowRecording(playOriginalFirst: true) }

    func startShadowRecording(playOriginalFirst: Bool) {
        if P.recording { finishRecordingAndScore(); return }
        guard !sentences.isEmpty, let s = curSentence else {
            app.showToast("当前为无字幕区间泛听，暂无可跟读的单句")
            return
        }
        // 已处于「先听原声待自动录音」时再次按 S：跳过原声直接开录，不叠播也不重开权限请求
        if shadowPending {
            epoch += 1; scheduleTask?.cancel(); micRequestToken += 1
            player.pause(); player.stopRepeat(); abLoopOn = false
            P.playing = false; P.paused = false
            beginRecordingNow()
            return
        }
        micRequestToken += 1
        let myToken = micRequestToken
        let myS = P.s
        let mySectionN = section.n
        let myCourseID = course.id
        let myEpoch = epoch

        Task { [weak self] in
            guard let self else { return }
            var granted = MicRecorder.micPermissionStatus == .authorized
            if !granted { granted = await MicRecorder.requestMicPermission() }
            // 权限弹窗期间若用户已切模式/切节/切句/暂停/离开页面，本异步请求直接作废，绝不后台发声或偷开麦克风
            guard granted, myToken == self.micRequestToken, myEpoch == self.epoch,
                  myS == self.P.s, mySectionN == self.section.n, myCourseID == self.course.id else { return }

            if self.recorder.isRecording { _ = self.recorder.stop() }
            self.player.pause()
            self.player.stopRepeat()
            if self.abLoopOn { self.abLoopOn = false; self.abExplicitFirst = nil; self.abExplicitLast = nil }
            self.P.playing = false; self.P.paused = false
            self.stopAuxiliaryPlayback()
            // 录音只是当前步骤上的辅助工具：保留当前七步步骤号，由 beginRecording 保证不跳步
            self.epoch += 1; self.scheduleTask?.cancel()
            self.shadowPending = true

            if self.streamReady, !self.proxyPath.isEmpty, playOriginalFirst {
                // 先播一遍原声，播完自动开始录音（再次按 S 可跳过原声立即开录）
                self.lapLabel = "先听原声，播完自动开始录音…（再按 S 立即开录）"
                self.playRange(startMs: s.startMs, endMs: s.endMs) {}
            } else {
                self.beginRecordingNow()
            }
        }
    }

    /// 跳过听原声，立刻开口录（跟读录音中的快捷入口）
    func startRecordingImmediately() {
        guard !sentences.isEmpty else { return }
        micRequestToken += 1
        let myToken = micRequestToken
        Task { [weak self] in
            guard let self else { return }
            var granted = MicRecorder.micPermissionStatus == .authorized
            if !granted { granted = await MicRecorder.requestMicPermission() }
            guard granted, myToken == self.micRequestToken, self.recorder.isRecording == false else { return }
            self.player.pause(); self.P.playing = false
            self.beginRecordingNow()
        }
    }

    private func beginRecordingNow() {
        shadowPending = false
        stopRangeFollow()
        stopAuxiliaryPlayback()
        scheduleTask?.cancel(); scheduleTask = nil
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        if mode == .ls100 { lsPhase = .idle }
        player.pause()
        preview.stop()
        P.beginRecording()
        // 尊重当前字幕显隐（支持隐藏字幕盲跟读，不强制亮字幕）；词匹配以录音为准
        compareToken += 1
        shadowCompare = nil
        compareLoading = false
        micStartingSentenceIdx = nil
        if let err = recorder.start(maxSeconds: 30) {
            P.endRecording()
            recordingSentenceIdx = nil
            lapLabel = err
            app.showToast(err)
            if sentences.indices.contains(P.s) {
                flashCardNotice(P.s, icon: "exclamationmark.triangle.fill", text: "无法开始录音：\(err)", tone: "red", duration: 7)
            }
            return
        }
        recordingSentenceIdx = P.s
        lapLabel = "正在录音… 念完后点「结束并评分」（或按 S / 空格）"
    }

    func finishRecordingAndScore() {
        guard recorder.isRecording || P.recording else { return }
        let targetIdx = (recordingSentenceIdx.flatMap { sentences.indices.contains($0) ? $0 : nil }) ?? P.s
        let targetSentence = sentences.indices.contains(targetIdx) ? sentences[targetIdx] : curSentence
        recordingSentenceIdx = nil
        micStartingSentenceIdx = nil
        let r = recorder.stop()
        P.endRecording()
        if mode == .sevenStep {
            applyAutomaticSubMode(Steps.CC[P.step] ? (subMode == .gloss ? .gloss : .english) : .hidden)
        } else if mode == .ls100 {
            applyAutomaticSubMode(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: ls100Progress.lsStage, current: subMode))
        }
        guard let r, r.ok, let s = targetSentence else {
            lapLabel = r?.error ?? "录音未完成"
            app.showToast(lapLabel)
            if sentences.indices.contains(targetIdx) {
                flashCardNotice(targetIdx, icon: "exclamationmark.triangle.fill", text: "录音未完成：\(r?.error ?? "请重试")", tone: "amber", duration: 6)
            }
            return
        }
        P.s = targetIdx
        var sc = ShadowScore.score(s: s, recDurMs: r.durMs, onsetMs: r.onsetMs,
                                   avgDb: r.avgDb, peakDb: r.peakDb, pauseRatioIn: r.pauseRatio, env: r.env)
        sc.recPath = r.path
        lastScore = sc
        lastScoreStartMs = s.startMs
        app.recordAttempt(vid: course.id, sec: section.n, si: targetIdx, s: s, path: r.path, durMs: r.durMs, sc: sc)
        lapLabel = sc.valid ? "跟读评分完成 · 详情见右侧评分卡" : "未检测到人声 · 可重新录音"
        flashCardNotice(targetIdx,
                        icon: sc.valid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                        text: sc.valid ? "跟读评分完成 · 详情见顶部评分卡与波形对照" : "未检测到人声（麦克风音量过低？）· 可点「听我的录音」检查或重录",
                        tone: sc.valid ? "green" : "amber", duration: 8)
        if mode == .ls100 { creditLS100FromRecording(sc: sc) }
        saveProgressSnapshot()
        launchCompareBuild(s: s, rec: r, score: sc)
        launchSOEEvaluation(s: s, audioPath: r.path)
    }

    private func launchSOEEvaluation(s: Sentence, audioPath: String) {
        guard app.soeUsable else { return }
        soeToken += 1
        let myTok = soeToken
        soeLoading = true
        soeErr = ""
        let text = s.text
        let sStart = s.startMs
        Task { [weak self] in
            do {
                let res = try await APIClient.shared.evaluateSOE(refText: text, audioPath: audioPath)
                await MainActor.run {
                    guard let self, self.soeToken == myTok else { return }
                    self.soeResultsByStart[sStart] = res
                    self.soeLoading = false
                    self.lapLabel = "腾讯云 SOE 评测完成 · 详情见右侧评分卡"
                    if let rowIdx = self.sentences.firstIndex(where: { $0.startMs == sStart }) {
                        self.flashCardNotice(rowIdx, icon: "star.circle.fill", text: "腾讯云 SOE 评测完成 · 详情见顶部评分卡与逐词色块", tone: "green", duration: 9)
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self, self.soeToken == myTok else { return }
                    self.soeLoading = false
                    self.soeErr = "腾讯云口语评测暂不可用：\(error.localizedDescription)"
                    if let rowIdx = self.sentences.firstIndex(where: { $0.startMs == sStart }) {
                        self.flashCardNotice(rowIdx, icon: "wifi.exclamationmark", text: "SOE 云端评分未完成（本地评分仍有效）：\(error.localizedDescription)", tone: "amber", duration: 8)
                    }
                }
            }
        }
    }

    var currentSOEResult: SOEEvaluation? {
        guard let s = curSentence else { return nil }
        return soeResultsByStart[s.startMs]
    }

    func launchCompareBuild(s: Sentence, rec: MicRecorder.RecordingResult, score: ShadowScore.Result) {
        compareToken += 1
        let myToken = compareToken
        compareLoading = true
        let cacheKey = "\(course.id)_\(s.startMs + subtitleDelayMs)_\(s.endMs + subtitleDelayMs)"
        let local = localAudioURL ?? localCacheHit()
        let delay = subtitleDelayMs
        let nextA: Int? = nextSentenceStartMs(forIndex: P.s)
        let prevE: Int? = prevSentenceEndMs(forIndex: P.s)
        let wc = max(1, s.text.split(whereSeparator: { $0.isWhitespace }).count)
        Task { [weak self] in
            var refOverride: (startMs: Int, endMs: Int)? = nil
            if let local {
                let a = max(0, s.startMs + delay), b = max(a + 200, s.endMs + delay)
                let lwStart = s.words.last.map { a + $0.t }
                let lwEnd = s.words.last?.e.map { a + $0 }
                if let clip = await SentenceClipBuilder.shared.build(source: local, approxA: a, approxB: b, nextA: nextA, wordCount: wc, lastWordStartAbsMs: lwStart, lastWordText: s.words.last?.w ?? "", lastWordEndAbsMs: lwEnd, prevEndAbsMs: prevE) {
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

    /// 字幕/全文阅读器统一入口：选短语模式或 Shift+点击走多词选择，普通点击仍查单词词卡。
    func handleWordTap(_ wordText: String, wordIdx: Int, sentIdx: Int, sentence: Sentence?) {
        let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
        if phraseSelection.handleTap(sentenceIdx: sentIdx, wordIdx: wordIdx, shift: shift) {
            objectWillChange.send()
            return
        }
        tapWord(wordText, wordIdx: wordIdx, sentIdx: sentIdx, sentence: sentence)
    }

    func togglePhraseSelectionMode() {
        phraseSelection.toggleMode()
        objectWillChange.send()
    }

    func clearPhraseSelection() {
        phraseSelection.resetAll()
        objectWillChange.send()
    }

    func selectedPhraseText(in s: Sentence) -> String {
        let toks = s.words.isEmpty
            ? s.text.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.map { WordItem(w: $0, t: 0) }
            : s.words
        return phraseSelection.phraseText(words: toks)
            .replacingOccurrences(of: " ,", with: ",")
            .replacingOccurrences(of: " .", with: ".")
            .trimmingCharacters(in: .whitespaces)
    }

    func openSelectedPhraseCard() {
        guard let s = sentences.indices.contains(phraseSelection.sentenceIndex ?? -1)
                ? sentences[phraseSelection.sentenceIndex ?? -1] : displaySentence else { return }
        let phrase = selectedPhraseText(in: s)
        guard !phrase.isEmpty else { return }
        selectedWord = WordCardContext(raw: phrase, ctxS: s, ctxSi: phraseSelection.sentenceIndex ?? P.s,
                                       ctxWi: phraseSelection.sorted.first ?? 0, autoSpeak: true)
    }

    func playSelectedPhraseAudio() {
        guard let s = displaySentence else { return }
        let ws = s.words
        guard let r = phraseSelection.timeRangeMs(words: ws, sentenceStartMs: s.startMs) else { return }
        previewRangeAudio(startMs: r.startMs, endMs: r.endMs)
    }

    func toggleSaveSelectedPhrase() {
        guard phraseSelection.canSavePhrase, let s = displaySentence else { return }
        let phrase = selectedPhraseText(in: s)
        guard SrsCardKind.classify(front: phrase) == .phrase else {
            app.showToast("单个单词请加入生词本，多词才加入短语库")
            return
        }
        let zh = LessonBuilder.phraseGloss(deck: app.deck, text: phrase)
        let range = phraseSelection.timeRangeMs(words: s.words, sentenceStartMs: s.startMs)
        _ = app.togglePhrase(english: phrase, vid: course.id, courseTitle: course.title,
                             sec: section.n, si: phraseSelection.sentenceIndex ?? P.s,
                             startMs: range?.startMs ?? s.startMs, endMs: range?.endMs ?? s.endMs,
                             chinese: zh)
        phraseSelection.clearSelection()
        objectWillChange.send()
    }

    func tapWord(_ wordText: String, wordIdx: Int, sentIdx: Int, sentence: Sentence? = nil) {
        let s = sentence ?? curSentence
        guard let s else { return }
        // 设置中可关闭「查词自动暂停」（默认开启，避免弹卡时原声继续走）
        if app.prefs.pauseOnWordLookup && player.isPlaying { pausePlayback() }
        selectedWord = WordCardContext(raw: wordText, ctxS: s, ctxSi: sentIdx, ctxWi: wordIdx, autoSpeak: true)
    }

    func aiExplainSentence() {
        guard let s = curSentence else { return }
        aiIsDeep = false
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

    /// AI 深度解析：语法结构 + 连读/弱读/失去爆破 + 吞音与字幕有但未发音词。
    /// 先秒出本地规则三板块；配置 Ollama / DeepSeek 后异步用 LLM 覆盖升级，失败自动保留本地解析。
    func aiDeepAnalysis(forSentence sOverride: Sentence? = nil) {
        guard let s = sOverride ?? curSentence else { return }
        let prompt = DeepAnalysis.deepPrompt(s: s)
        aiIsDeep = true
        aiSections = DeepAnalysis.localSections(s: s)
        aiTag = "本地语法与音变规则引擎（离线即时）"
        aiPromptText = prompt
        aiErr = ""
        aiShowPrompt = false
        aiSheetOpen = true
        if app.health?.llm.configured == true {
            aiLoading = true
            let sStart = s.startMs
            let fallback = s
            Task { [weak self] in
                do {
                    let r = try await APIClient.shared.ai(self?.app.baseURL ?? "", kind: "deep", prompt: prompt)
                    await MainActor.run {
                        guard let self else { return }
                        if let text = r.text, !text.isEmpty {
                            self.aiSections = DeepAnalysis.parseLLMDeep(text, fallback: fallback)
                            self.aiTag = AiTemplates.tagLlm(r.model) + " · 三大深解板块"
                        }
                        self.aiLoading = false
                    }
                } catch {
                    await MainActor.run {
                        guard let self else { return }
                        self.aiErr = "大模型深解超时/失败，已保留本地三板块解析：\(error.localizedDescription)"
                        self.aiLoading = false
                    }
                }
            }
            _ = sStart
        }
    }

    func switchToSection(_ target: CourseSection) {
        stopAll()
        // 从区间泛听（freeListen）切回普通字幕小节时回到全局轨道，绝不把 freeListen 带进七步/100LS 页面
        let nextMode = ModePolicy.targetSectionMode(targetIsEmpty: target.sentences.isEmpty, sessionMode: mode, globalTrack: app.learningTrack)
        let newS = PracticeSession(app: app, full: course, section: target, resumeS: 0, quick: false, mode: nextMode,
                                   fullCourseMode: false)
        app.activePractice = newS
        app.saveLastSession(LastSession(vid: course.id, sec: target.n, s: 0, step: newS.P.step, quick: false, isRest: target.sentences.isEmpty, restIndex: 0))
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
        app.saveLastSession(LastSession(vid: course.id, sec: rest.n, s: 0, step: 0, quick: false, isRest: true, restIndex: 0))
        newS.onEnter()
    }

    // MARK: - 区间泛听（无句子全文的 restSections）

    func startSegmentLap() {
        guard streamReady else { Task { await ensureStreamAndStart() }; return }
        if holdPlaybackForOriginalVideo({ [weak self] in self?.startSegmentLap() }) { return }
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
        else if P.paused {
            if holdPlaybackForOriginalVideo({ [weak self] in self?.startSegmentLap() }) { return }
            if player.resume() {
                P.paused = false; P.playing = true
            } else {
                startSegmentLap()
            }
        } else { startSegmentLap() }
    }

    func markRestDone() {
        app.markSectionDone(course.id, section.n)
        app.showToast("已标记第 \(section.n) 节完成")
    }
}

extension PracticeSession {
    /// 独立试听某句原声（或指定时间范围），不影响步骤机进度；点击另一句时直接切播而非静默停止。
    func previewSentenceAudio(_ s: Sentence) {
        if urlPreview.isPlaying && previewSentenceStartMs == s.startMs {
            urlPreview.stop()
            previewSentenceStartMs = nil
            return
        }
        guard streamReady, effectiveAudioURL() != nil else {
            app.showToast("音频尚未就绪，正在重新拉流…")
            retryStream()
            return
        }
        player.pause(); P.playing = false; P.paused = true
        preview.stop()
        previewToken += 1
        let myTok = previewToken
        previewSentenceStartMs = s.startMs
        let idx = sentences.firstIndex(where: { $0.startMs == s.startMs && $0.endMs == s.endMs })
        playExactSentence(s: s, idx: idx, on: urlPreview, rate: 1.0, repeatRange: false,
                          isStillCurrent: { [weak self] in
                              guard let self else { return false }
                              return self.previewToken == myTok && self.previewSentenceStartMs == s.startMs
                          }, onEnd: { [weak self] in
                              guard let self, self.previewToken == myTok else { return }
                              self.previewSentenceStartMs = nil
                          })
    }

    func previewRangeAudio(startMs: Int, endMs: Int) {
        guard streamReady, let url = effectiveAudioURL() else {
            app.showToast("音频尚未就绪，正在重新拉流…")
            retryStream()
            return
        }
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart + 600, endMs)
        player.pause(); P.playing = false; P.paused = true
        preview.stop()
        previewToken += 1
        let myTok = previewToken
        previewSentenceStartMs = safeStart
        urlPreview.prepareAndPlay(url: url, startMs: safeStart, endMs: safeEnd, speed: speed) { [weak self] in
            guard let self, self.previewToken == myTok else { return }
            self.previewSentenceStartMs = nil
        }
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
        abLoopOn = false; abA = nil; abB = nil; abExplicitFirst = nil; abExplicitLast = nil
        let targetAllowsLoop = newMode != .ls100 || ModePolicy.ls100AllowsLoopTools(ls100Progress.lsStage)
        loopCurrentSentence = ModePolicy.resolveAutomaticSingleLoop(
            currentLoop: loopCurrentSentence,
            userCustomized: userCustomizedLoopSingle,
            stageAllowsLoop: targetAllowsLoop
        )
        isSelectingLoopRange = false; loopSelAnchor = nil
        compareToken += 1; shadowCompare = nil; compareLoading = false
        stopRangeFollow()
        stopAuxiliaryPlayback()
        player.stop()
        P.playing = false; P.paused = false; P.recording = false
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        mode = newMode
        if newMode == .ls100 {
            ls100Progress = app.loadLS100Progress(vid: course.id, sec: section.n)
            ls100Progress.sentenceIndex = P.s
            abLoopOn = false
            enterLS100Stage(ls100Progress.stage, autoplay: ls100Progress.lsStage != .enSubtitle)
        } else if newMode == .freeListen {
            threePassStage = 2
            let fallbackSub = app.prefs.defaultSubtitleMode == .hidden ? .english : app.prefs.defaultSubtitleMode
            applyAutomaticSubMode(fallbackSub)
            lapLabel = sentences.isEmpty ? "原声区间精听 · 空格播放/暂停" : "自由精听 · 点句即播，空格暂停"
        } else {
            startStep()
        }
    }

    /// 供学习流程自动应用步骤/阶段默认字幕：若用户已在本页手动修改过字幕，则一律尊重用户设定不覆盖。
    private func applyAutomaticSubMode(_ suggested: SubtitleDisplayMode) {
        let resolved = ModePolicy.resolveAutomaticSubtitleMode(
            suggested: suggested,
            current: subMode,
            userCustomized: userCustomizedSubMode
        )
        subMode = resolved
        ccOn = (resolved != .hidden)
        P.cc = ccOn
    }

    func setSubMode(_ m: SubtitleDisplayMode, userInitiated: Bool = true) {
        if userInitiated {
            userCustomizedSubMode = true
        }
        subMode = m
        ccOn = (m != .hidden)
        P.cc = ccOn
        reconcileShadowPoseAfterManualChange()
    }

    func toggleCc() {
        if subMode != .hidden { setSubMode(.hidden) }
        else if mode == .ls100 { setSubMode(ls100Progress.lsStage.defaultSubtitleMode == .hidden ? .english : ls100Progress.lsStage.defaultSubtitleMode) }
        else { setSubMode(.english) }
    }

    func cycleSubtitleMode() {
        if mode == .ls100 {
            // 字幕严格对应 100LS 原书各遍理论：第1/5遍默认隐藏，第2遍中文字幕（不显示英文），第3/4遍英文字幕
            switch ls100Progress.lsStage {
            case .blindPass, .blindHundred:
                setSubMode(subMode == .hidden ? .english : .hidden)
            case .zhSubtitle:
                setSubMode(subMode == .chinese ? .hidden : .chinese)
            case .enSubtitle, .segmentDrill:
                switch subMode {
                case .english: setSubMode(.gloss)
                case .gloss: setSubMode(.hidden)
                default: setSubMode(.english)
                }
            }
            return
        }
        switch subMode {
        case .english, .chinese: setSubMode(.gloss)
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
        if holdPlaybackForOriginalVideo({ [weak self] in self?.playFreeCurrent() }) { return }
        lastPlaybackWasSingleSentence = true
        stopRangeFollow()
        // 第2遍中文字幕单句播放入口同样遵守「本节字幕未就绪不先放」
        if mode == .ls100, ls100Progress.lsStage == .zhSubtitle, shouldHoldZhPlayback, streamReady {
            beginZhWaitForCurrentSection()
            return
        }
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
            if self.autoAdvanceSentence, !self.abLoopOn, (self.mode == .freeListen || self.mode == .ls100), self.P.s + 1 < self.sentences.count {
                self.P.s += 1
                self.P.repeatCount = 0
                self.saveProgressSnapshot()
                self.lapLabel = "连续播放 · 第 \(self.P.s + 1)/\(self.sentences.count) 句"
                self.playFreeCurrent()
                return
            }
            self.P.playing = false; self.P.paused = true
            if self.mode == .ls100 {
                self.lapLabel = "已播完第 \(self.P.s + 1) 句 · 空格重听，←/→ 切句，可点「AI 深解」"
            } else {
                let tail = self.fullCourseMode ? "整课连续通读完成" : "本节连续通读完成"
                self.lapLabel = (self.autoAdvanceSentence && self.P.s + 1 >= self.sentences.count) ? "\(tail) · 空格重听" : "本句播放完成 · 空格重听"
            }
        }
        prefetchSentenceClip(at: P.s + 1)
        let prefixLabel: String = {
            switch mode {
            case .ls100:
                switch ls100Progress.lsStage {
                case .blindPass: return "第1遍无字幕盲听"
                case .zhSubtitle: return "中文字幕核对"
                case .enSubtitle: return "英文字幕精学"
                case .segmentDrill: return "片段循环"
                case .blindHundred: return "第5步盲跟复诵"
                }
            case .sevenStep: return "七步 · 单句试听"
            case .freeListen: return "自由精听"
            }
        }()
        if loopCurrentSentence { lapLabel = "单句循环中 · 第 \(max(1, player.loopIteration + 1)) 遍" }
        else if autoAdvanceSentence { lapLabel = "连续播放 · 第 \(P.s + 1)/\(sentences.count) 句" }
        else { lapLabel = "\(prefixLabel) · 播放第 \(P.s + 1) 句" }
    }

    func toggleFreePlay() {
        if sentences.isEmpty {
            toggleSegmentPlay()
            return
        }
        if player.isPlaying { pausePlayback(); return }
        if holdPlaybackForOriginalVideo({ [weak self] in self?.toggleFreePlay() }) { return }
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
        guard canUseSentenceLoopTools else {
            app.showToast("当前 100LS 阶段为整节听读，请到第3/4步使用单句或 AB 循环")
            return
        }
        stopRangeFollow()
        guard streamReady, let url = effectiveAudioURL() else { retryStream(); return }
        if holdPlaybackForOriginalVideo({ [weak self] in self?.startABLoop(a: a, b: b, explicitFirst: explicitFirst, explicitLast: explicitLast) }) { return }
        // 注意：刚播过单句精剪 WAV 时 player.durationSec 只是那一句几秒的时长，不能拿它夹紧整段多句 AB 循环边界
        let timelineBound = max(timelineMaxMs + subtitleDelayMs + 30_000, b + 10_000)
        let durBound = max(timelineBound, player.durationSec > 0 ? Int(player.durationSec * 1000) + 30_000 : 0)
        let clampedA = max(0, min(max(0, durBound - 200), min(a, b)))
        let clampedB = min(max(clampedA + 200, max(a, b)), max(clampedA + 200, durBound))
        epoch += 1; scheduleTask?.cancel()
        abA = clampedA; abB = clampedB
        abExplicitFirst = explicitFirst; abExplicitLast = explicitLast
        abLoopOn = true; loopCurrentSentence = false
        isSelectingLoopRange = false; loopSelAnchor = nil
        P.playing = true; P.paused = false
        player.prepareAndPlay(url: url, startMs: clampedA, endMs: clampedB, speed: speed, repeatRange: true) {}
        // AB 循环（尤其跨多句区间）按音频主时钟驱动右侧当前句跟随；单句 AB 自然始终停在当前句
        startRangeFollow(initialAbsMs: Double(clampedA))
        lapLabel = "AB 循环中 · \(Fmt.fmtTenths(clampedA)) – \(Fmt.fmtTenths(clampedB))"
    }

    func loopSentenceAB(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        let s = sentences[idx]
        P.s = idx
        saveProgressSnapshot()
        let tight = tightRange(for: s, idx: idx)
        startABLoop(a: tight.startMs, b: tight.endMs, explicitFirst: idx, explicitLast: idx)
    }

    func toggleABLoop() {
        if !abLoopOn, !canUseSentenceLoopTools {
            app.showToast("当前 100LS 阶段要求整节听读，AB 循环请在第3步英文字幕或第4步片段循环使用")
            return
        }
        if abLoopOn { exitLoopAtStart() } else {
            if let s = curSentence {
                let tight = tightRange(for: s, idx: P.s)
                startABLoop(a: tight.startMs, b: tight.endMs, explicitFirst: P.s, explicitLast: P.s)
            }
            else { startABLoop(a: section.startMs, b: min(section.endMs, section.startMs + 6000)) }
        }
    }

    func stopABLoop(silent: Bool = false) {
        abLoopOn = false
        stopRangeFollow(commitPosition: false)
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
        stopRangeFollow(commitPosition: false)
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
        guard canUseSentenceLoopTools else {
            app.showToast("当前 100LS 整节听读阶段不设置 AB 循环点（可在第3/4步使用）")
            return
        }
        let pos = Int(player.currentAbsMs)
        let a = pos > 0 ? pos : (curSentence?.startMs ?? section.startMs)
        let b = abB ?? (curSentence.map { $0.endMs > a + 200 ? $0.endMs : a + 2000 } ?? a + 2000)
        if abLoopOn { startABLoop(a: a, b: max(a + 200, b)) }
        else { updateABRange(a: a, b: max(a + 200, b)) }
        app.showToast("已设 A 点：\(Fmt.fmtTenths(a))")
    }

    func markPlayheadAsB() {
        guard canUseSentenceLoopTools else {
            app.showToast("当前 100LS 整节听读阶段不设置 AB 循环点（可在第3/4步使用）")
            return
        }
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
        stopRangeFollow(commitPosition: false)
        sentencePlayToken += 1
        let myTok = sentencePlayToken
        let targetSentenceIdx = ModePolicy.sentenceIndex(atAbsMs: Double(clamped), delayMs: subtitleDelayMs, sentences: sentences)
        if mode == .freeListen, let ti = targetSentenceIdx { P.s = ti }

        if abLoopOn, let a = abA, let b = abB, b > a {
            if IntervalModel.shouldExitLoopOnSeek(targetMs: clamped, startMs: a, endMs: b) {
                abLoopOn = false
                abExplicitFirst = nil; abExplicitLast = nil
                player.stopRepeat()
                player.prepareAndPlay(url: url, startMs: clamped, endMs: max(clamped + 500, hiLimit), speed: speed, repeatRange: false,
                                      autoplay: wasPlaying) { [weak self] in
                    guard let self, self.sentencePlayToken == myTok else { return }
                    self.stopRangeFollow(commitPosition: true)
                    self.P.playing = false; self.P.paused = true
                }
                if wasPlaying {
                    P.playing = true; P.paused = false
                    startRangeFollow(initialAbsMs: Double(clamped))
                    lapLabel = "已离开 AB 循环区间 · 自由连续播放"
                } else {
                    P.playing = false; P.paused = true
                    lapLabel = "已离开 AB 循环区间 · 已定位到 \(Fmt.fmtTenths(clamped))"
                }
                return
            }
            // 区间内 seek：segStartSec 保持 A 不变，下一轮仍从 A 循环
            let seekTarget = max(a, min(clamped, b - 100))
            player.seek(toAbsMs: seekTarget)
            P.playing = wasPlaying; P.paused = !wasPlaying
            if wasPlaying { startRangeFollow(initialAbsMs: Double(seekTarget)) }
            return
        }

        currentExactClip = nil
        let endLimit = max(clamped + 500, timelineMaxMs + 60)
        player.prepareAndPlay(url: url, startMs: clamped, endMs: endLimit, speed: speed, repeatRange: false,
                              autoplay: wasPlaying) { [weak self] in
            guard let self, self.sentencePlayToken == myTok else { return }
            self.stopRangeFollow(commitPosition: true)
            self.P.playing = false; self.P.paused = true
        }
        if !wasPlaying {
            // autoplay=false 保证 seek 完成后保持暂停；选中句同步到播放头所在句
            P.playing = false; P.paused = true
            lapLabel = "已定位到 \(Fmt.fmtTenths(clamped))" + (targetSentenceIdx.map { " · 第 \($0 + 1) 句" } ?? "")
        } else {
            P.playing = true; P.paused = false
            startRangeFollow(initialAbsMs: Double(clamped))
            lapLabel = "连续播放中 · 自动跟播当前句"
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
        guard ModePolicy.fineSeekAllowed(mode: mode, abLoopOn: abLoopOn) else { return }
        stopRangeFollow(commitPosition: false)
        let target = Int(player.currentAbsMs) + delta
        if abLoopOn, let a = abA, let b = abB {
            if IntervalModel.shouldExitLoopOnSeek(targetMs: target, startMs: a, endMs: b) {
                abLoopOn = false; abExplicitFirst = nil; abExplicitLast = nil; player.stopRepeat()
            }
        }
        let endLimit = (abLoopOn ? abB : nil) ?? max(timelineMaxMs + 60, target + 1000)
        // 若当前播放器装载的是单句精剪 WAV（短文件），快退/快进需切回完整原声 URL 才能跨句定位；暂停态快进快退不擅自起播
        let wasPlaying = player.isPlaying
        let safeTarget = max(0, target)
        if mode == .freeListen, let ti = ModePolicy.sentenceIndex(atAbsMs: Double(safeTarget), delayMs: subtitleDelayMs, sentences: sentences) {
            P.s = ti
        }
        if let fullURL = effectiveAudioURL(), player.preparedUrlString == fullURL.absoluteString {
            player.seek(toAbsMs: target, endMs: endLimit)
            P.paused = !wasPlaying
            P.playing = wasPlaying
            if wasPlaying { startRangeFollow(initialAbsMs: Double(safeTarget)) }
        } else if let fullURL = effectiveAudioURL() {
            epoch += 1; scheduleTask?.cancel()
            sentencePlayToken += 1
            let myTok = sentencePlayToken
            currentExactClip = nil
            let seekEpoch = epoch
            player.prepareAndPlay(url: fullURL, startMs: safeTarget, endMs: endLimit, speed: speed, repeatRange: abLoopOn,
                                  autoplay: wasPlaying) { [weak self] in
                guard let self, self.epoch == seekEpoch, self.sentencePlayToken == myTok else { return }
                self.stopRangeFollow(commitPosition: true)
                self.P.playing = false; self.P.paused = true
            }
            if !wasPlaying {
                P.playing = false; P.paused = true
            } else {
                P.playing = true; P.paused = false
                startRangeFollow(initialAbsMs: Double(safeTarget))
            }
        }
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
        guard canUseSentenceLoopTools else {
            app.showToast("当前 100LS 阶段为整节听读，区间循环请在第3/4步使用")
            return
        }
        stopRangeFollow()
        stopAuxiliaryPlayback()
        // 区间循环是播放工具，不改变当前学习路线（保持七步 / 100LS 模式互斥）
        player.pause(); P.playing = false; P.paused = true
        urlPreview.stop()
        isSelectingLoopRange = true
        // 若用户未手动锁定字幕，英文字幕阶段进入选区间自动恢复英文显示
        if subMode == .hidden, mode != .ls100 || ls100Progress.lsStage.needsEnglishSubsAllowed {
            applyAutomaticSubMode(.english)
        }
        flashCardNotice(P.s, icon: "text.badge.plus", text: "已进入区间选择：点两句的「区间选择」设为起止点", tone: "blue", duration: 5)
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
        guard canUseSentenceLoopTools else {
            isSelectingLoopRange = false; loopSelAnchor = nil
            app.showToast("当前 100LS 阶段为整节听读，区间循环请在第3/4步使用")
            return
        }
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
        switch mode {
        case .ls100: lapLabel = "已取消选区间 · \(ls100Progress.lsStage.shortTitle)"
        case .sevenStep: lapLabel = "\(stepLabel) · 已取消选区间"
        case .freeListen: lapLabel = "自由精听 · 点句即播"
        }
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
        let pe = prevSentenceEndMs(forIndex: P.s)
        let wc = max(1, s.text.split(whereSeparator: { $0.isWhitespace }).count)
        let lwStart = s.words.last.map { a + $0.t }
        let lwEnd = s.words.last?.e.map { a + $0 }
        let lwText = s.words.last?.w ?? ""
        Task { [weak self] in
            guard let self else { return }
            if let clip = await SentenceClipBuilder.shared.build(source: local, approxA: a, approxB: b, nextA: na, wordCount: wc, lastWordStartAbsMs: lwStart, lastWordText: lwText, lastWordEndAbsMs: lwEnd, prevEndAbsMs: pe) {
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
            player.pause(); P.playing = false; P.paused = true
            urlPreview.stop(); previewSentenceStartMs = nil
            preview.play(path: path)
        } catch {
            app.showToast("片段回放失败：\(error.localizedDescription)")
        }
    }

    func speakShadowTips() {
        let tips = shadowCompare?.tips ?? lastScore?.tips ?? []
        guard !tips.isEmpty else { app.showToast("暂无跟读建议，先录一遍跟读"); return }
        if tipSynth.isSpeaking { tipSynth.stopSpeaking() }
        tipSynth.language = "zh-CN"
        tipSynth.rate = 175
        tipSynth.startSpeaking(tips.joined(separator: "；"))
    }

    func playReferenceClip() {
        if let cmp = shadowCompare, !cmp.refWavPath.isEmpty, FileManager.default.fileExists(atPath: cmp.refWavPath) {
            player.pause(); P.playing = false; P.paused = true
            urlPreview.stop(); previewSentenceStartMs = nil
            preview.toggle(path: cmp.refWavPath) // 精确截取的本地原声片段，零 seek 延迟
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
        if !forceLLM, let shared = app.lessonStore.reusable(english: s.text) {
            // 跨材料原文 Hash 复用：同一句在不同课程/切分里出现时不重复烧 Token
            activeLesson = shared
            lessonError = ""
            app.showToast("已复用同原文精讲（跨材料免 Token）")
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
                let r = try await APIClient.shared.ai(
                    self.app.baseURL, kind: "custom", prompt: prompt,
                    systemPrompt: "你是专业中英双语精讲教练。严格按用户提示输出单个合法 JSON 对象（含 meaning/scene/difficulty/cultural/tips/vocab/cards 字段），不要用 ①②③ 格式，不要输出 JSON 以外的文字。",
                    maxTokens: 2400)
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
        if mode == .freeListen || mode == .ls100 {
            tapQueuePlay(idx)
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

// MARK: - 100LS 听说模式（严格对齐原书前五步：无字幕第1遍 → 中文字幕第2遍 → 英文字幕第3遍 → 片段循环第4步 → 关字幕97遍第5步）

extension PracticeSession {
    var ls100StageTitle: String { ls100Progress.lsStage.shortTitle }
    var lsSentenceProgress: LS100SentenceProgress { ls100Progress.progress(forSentence: P.s) }
    var lsIsTargetMet: Bool {
        switch ls100Progress.lsStage {
        case .segmentDrill: return ls100Progress.isDrillTargetMet(si: P.s)
        case .blindHundred: return ls100Progress.isBlindTargetMet
        default: return false
        }
    }

    func enterLS100Stage(_ stageRaw: Int, autoplay: Bool) {
        // 录音中切换阶段先正常结束并出分，绝不能只改 P.recording=false 让麦克风在后台空录
        if recorder.isRecording || P.recording { finishRecordingAndScore() }
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        cancelZhWait()
        cancelOriginalVideoHold()
        zhAllowPlayEarly = false
        epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
        shadowPending = false; replayOnce = false; micRequestToken += 1
        stopRangeFollow()
        stopAuxiliaryPlayback()
        isSelectingLoopRange = false; loopSelAnchor = nil; loopSelFirst = nil; loopSelLast = nil
        preparingWatchTask?.cancel(); preparingWatchTask = nil; preparingSentenceIdx = nil
        abLoopOn = false; abA = nil; abB = nil; abExplicitFirst = nil; abExplicitLast = nil
        player.stopRepeat()
        player.stop()
        P.playing = false; P.paused = false; P.recording = false
        ls100Progress.stage = min(LS100Stage.blindHundred.rawValue, max(0, stageRaw))
        ls100Progress.sentenceIndex = P.s
        loopCurrentSentence = ModePolicy.resolveAutomaticSingleLoop(
            currentLoop: loopCurrentSentence,
            userCustomized: userCustomizedLoopSingle,
            stageAllowsLoop: ModePolicy.ls100AllowsLoopTools(ls100Progress.lsStage)
        )
        lsPhase = .idle
        lastPlaybackWasSingleSentence = false
        lsSpeakRemaining = 0
        applyAutomaticSubMode(ls100Progress.lsStage.defaultSubtitleMode)
        persistLS100()

        switch ls100Progress.lsStage {
        case .blindPass:
            lapLabel = "100LS 第1遍 · 关掉所有字幕完整看/听本节（不暂停、不查词）"
        case .zhSubtitle:
            lapLabel = "100LS 第2遍 · 只开中文字幕核对意思（英文隐藏）"
            startZhTranslationAndPolling()
        case .enSubtitle:
            lapLabel = "100LS 第3遍 · 英文字幕精学：点词查义，点「AI 深解」拆语法/连读/吞音"
        case .segmentDrill:
            let done = ls100Progress.drillPasses(si: P.s)
            lapLabel = "100LS 第4步 · 单句反复听说 \(done)/\(ls100Progress.segmentTarget) 遍（空格开始）"
        case .blindHundred:
            lapLabel = "100LS 第5步 · 关字幕盲跟复诵 \(ls100Progress.blindPassCount)/\(ls100Progress.targetPasses) 遍（累计 \(ls100Progress.overallHundredCount)/100）"
        }

        guard autoplay, streamReady else { return }
        switch ls100Progress.lsStage {
        case .blindPass, .zhSubtitle, .blindHundred: playLS100Range()
        case .segmentDrill: playLS100ListenPass()
        case .enSubtitle: break
        }
    }

    func advanceLS100ToNextStage() {
        let next = min(LS100Stage.blindHundred.rawValue, ls100Progress.stage + 1)
        enterLS100Stage(next, autoplay: next != LS100Stage.enSubtitle.rawValue)
    }

    func playLS100Range() {
        if holdPlaybackForOriginalVideo({ [weak self] in self?.playLS100Range() }) { return }
        lastPlaybackWasSingleSentence = false
        guard streamReady, let url = effectiveAudioURL() else { retryStream(); return }
        // 100LS 第2遍中文字幕阶段：字幕未全部就绪前绝不先放视频/声音，等就绪后自动开始
        if ls100Progress.lsStage == .zhSubtitle {
            if shouldHoldZhPlayback {
                beginZhWaitForCurrentSection()
                return
            }
            cancelZhWait()
        }
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
        sentencePlayToken += 1
        let myEpoch = epoch
        let myStage = ls100Progress.lsStage
        player.stopRepeat()
        if myStage != .zhSubtitle || subMode == .hidden {
            applyAutomaticSubMode(myStage.defaultSubtitleMode)
        } else {
            applyAutomaticSubMode(.chinese)
        }
        P.playing = true; P.paused = false; P.recording = false
        lsPhase = .listen
        startRangeFollow()
        switch myStage {
        case .blindPass: lapLabel = "第1遍无字幕盲听播放中 · 不看文字，用画面与声音抓大意"
        case .zhSubtitle: lapLabel = "第2遍中文字幕核对播放中 · 英文已隐藏"
        case .blindHundred:
            // 第 5 步：每次新起播即记 1 遍（暂停/继续不重复计数），立即在进度与文案上标记已练遍数
            if !ls100Progress.isBlindTargetMet {
                ls100Progress.creditBlindRound()
                persistLS100()
            }
            lapLabel = "第5步关字幕盲跟中 · 第 \(ls100Progress.blindPassCount)/\(ls100Progress.targetPasses) 遍，大声跟读"
        default: lapLabel = ls100Progress.lsStage.title
        }
        player.prepareAndPlay(url: url, startMs: max(0, section.startMs), endMs: max(section.startMs + 1000, section.endMs), speed: speed) { [weak self] in
            guard let self, self.epoch == myEpoch, self.mode == .ls100, self.ls100Progress.lsStage == myStage else { return }
            self.stopRangeFollow()
            self.P.playing = false; self.P.paused = false
            switch myStage {
            case .blindPass:
                self.lsPhase = .done
                self.lapLabel = "第1遍无字幕盲听完成 · 点「下一阶段 ›」开中文字幕核对"
            case .zhSubtitle:
                self.lsPhase = .done
                self.lapLabel = "第2遍中文字幕核对完成 · 点「下一阶段 ›」切英文字幕精学"
            case .blindHundred:
                self.persistLS100()
                if self.ls100Progress.isBlindTargetMet {
                    self.lsPhase = .done
                    self.app.markSectionDone(self.course.id, self.section.n)
                    self.lapLabel = self.fullCourseMode
                        ? "🎉 整课已凑满 100 遍听说闭环（盲跟 \(self.ls100Progress.blindPassCount) 遍）· 整课完成"
                        : "🎉 已凑满 100 遍听说闭环（盲跟 \(self.ls100Progress.blindPassCount) 遍）· 本节完成"
                    self.app.showToast(self.fullCourseMode ? "恭喜完成整课 100LS 百遍听说闭环！" : "恭喜完成本节 100LS 百遍听说闭环！")
                    if self.fullCourseMode {
                        self.nextSectionCandidate = nil
                        self.summaryOpen = true
                    }
                } else {
                    self.lsPhase = .idle
                    self.lapLabel = "完成第 \(self.ls100Progress.blindPassCount) 遍盲跟 · 已练 \(self.ls100Progress.blindPassCount)/\(self.ls100Progress.targetPasses) 遍（总进度约 \(self.ls100Progress.overallHundredCount)/100）"
                    if self.autoRepeatBlind {
                        self.schedule(afterMs: 1200) { [weak self] in
                            guard let self, self.mode == .ls100, self.ls100Progress.lsStage == .blindHundred, !self.player.isPlaying else { return }
                            self.playLS100Range()
                        }
                    }
                }
            default: break
            }
        }
    }

    func playLS100ListenPass() {
        if holdPlaybackForOriginalVideo({ [weak self] in self?.playLS100ListenPass() }) { return }
        stopRangeFollow()
        guard !sentences.isEmpty, let s = curSentence else { toggleSegmentPlay(); return }
        guard streamReady else { retryStream(); return }
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
        sentencePlayToken += 1
        let myTok = sentencePlayToken
        let playEpoch = epoch
        lsPhase = .listen
        P.playing = true; P.paused = false; P.recording = false
        let done = ls100Progress.drillPasses(si: P.s)
        lapLabel = "第4步片段循环 · 听原声（目标 \(ls100Progress.segmentTarget) 遍，已完成 \(done)）"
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

    func ls100ReplayListenOnly() {
        playLS100ListenPass()
    }

    private func ls100OnListenFinished() {
        P.playing = false; P.paused = false
        ls100Progress.recordListen(si: P.s)
        persistLS100()
        guard ls100Progress.lsStage == .segmentDrill else { return }

        if ls100Progress.autoSpeakWindow {
            lsPhase = .speak
            let total = LS100SectionProgress.speakWindowSeconds(sentenceDurMs: curSentence?.durMs ?? 3000, speed: speed)
            lsSpeakTotal = total
            lsSpeakRemaining = total
            applyAutomaticSubMode(ls100Progress.showSubtitleOnSpeak ? .english : .hidden)
            lapLabel = "轮到你开口跟读（剩余 \(String(format: "%.1f", lsSpeakRemaining))s）· 空格提前完成本遍"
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
                        self.lapLabel = "轮到你开口跟读（剩余 \(String(format: "%.1f", self.lsSpeakRemaining))s）· 空格提前完成本遍"
                    }
                }
            }
            lsSpeakTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else {
            lsPhase = .idle
            applyAutomaticSubMode(.english)
            lapLabel = "听原声完毕 · 大声跟读一遍后按空格计遍（或点录音直接开口评分）"
        }
    }

    func completeLSSpeakWindow() {
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        guard mode == .ls100 else { return }
        let outcome = ls100Progress.creditDrillAndAdvance(si: P.s)
        persistLS100()
        switch outcome {
        case .continueLoop:
            lsPhase = .idle
            applyAutomaticSubMode(.english)
            let done = ls100Progress.drillPasses(si: P.s)
            lapLabel = "已完成第 \(done)/\(ls100Progress.segmentTarget) 遍跟读，下一遍马上开始…"
            schedule(afterMs: 320) { [weak self] in
                guard let self, self.mode == .ls100, self.lsPhase == .idle, self.ls100Progress.lsStage == .segmentDrill else { return }
                self.playLS100ListenPass()
            }
        case .reachedTarget:
            lsPhase = .done
            applyAutomaticSubMode(.english)
            lapLabel = "本句已循环练满 \(ls100Progress.segmentTarget) 遍！按 → 下一句继续，或进入下一阶段"
            app.showToast("本句片段听说已达 \(ls100Progress.segmentTarget) 遍目标！")
        }
    }

    func handleLS100Primary() {
        if P.recording { finishRecordingAndScore(); return }
        if abLoopOn { toggleFreePlay(); return }
        guard !sentences.isEmpty else { toggleSegmentPlay(); return }
        guard streamReady else { retryStream(); return }
        switch ls100Progress.lsStage {
        case .blindPass, .zhSubtitle, .blindHundred:
            if ls100Progress.lsStage == .zhSubtitle && shouldHoldZhPlayback {
                beginZhWaitForCurrentSection()
                return
            }
            if player.isPlaying {
                pausePlayback()
                return
            }
            if P.paused, !player.isSeeking, !player.isPreparing {
                // 单句播放（←/→ 切句后自动起播）暂停：按原句断点恢复，绝不要掉回整节开头
                if currentExactClip != nil || lastPlaybackWasSingleSentence {
                    toggleFreePlay()
                    return
                }
                if holdPlaybackForOriginalVideo({ [weak self] in self?.playLS100Range() }) { return }
                if player.resume() {
                    P.paused = false; P.playing = true; lsPhase = .listen
                    startRangeFollow()
                    if ls100Progress.lsStage == .blindHundred {
                        lapLabel = "第5步关字幕盲跟中 · 第 \(ls100Progress.blindPassCount)/\(ls100Progress.targetPasses) 遍（从暂停处继续）"
                    } else {
                        lapLabel = "继续播放 · \(ls100Progress.lsStage.title)"
                    }
                    return
                }
            }
            playLS100Range()
        case .enSubtitle:
            toggleFreePlay()
        case .segmentDrill:
            if lsPhase == .speak {
                completeLSSpeakWindow()
            } else if lsPhase == .listen && player.isPlaying {
                pausePlayback()
            } else {
                playLS100ListenPass()
            }
        }
    }

    private func onLS100SentenceChanged(wasActive: Bool) {
        _ = wasActive
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        // 先彻底停掉旧句/旧整节音频与暂停状态，避免按空格时恢复旧位置或跳回第一句
        stopRangeFollow()
        player.pause()
        P.playing = false
        P.paused = false
        currentExactClip = nil
        ls100Progress.sentenceIndex = P.s
        lsPhase = .idle
        persistLS100()
        // 未手动修改过字幕时按阶段默认切换；若用户已在本页手动调整字幕，则保持用户设定不变
        applyAutomaticSubMode(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: ls100Progress.lsStage, current: subMode))
        switch ls100Progress.lsStage {
        case .segmentDrill:
            if streamReady { playLS100ListenPass() }
            else { lapLabel = "片段循环 · 第 \(P.s + 1)/\(sentences.count) 句 · 已练 \(ls100Progress.drillPasses(si: P.s))/\(ls100Progress.segmentTarget) 遍（空格开始）" }
        case .enSubtitle:
            if streamReady { playFreeCurrent() }
            else { lapLabel = "英文字幕精学 · 第 \(P.s + 1) 句，空格播放 · 点「AI 深解」拆解" }
        case .zhSubtitle:
            cancelZhWait()
            if streamReady && !shouldHoldZhPlayback { playFreeCurrent(); applyAutomaticSubMode(.chinese) }
            else if streamReady { beginZhWaitForCurrentSection() }
            else { lapLabel = "中文字幕核对 · 第 \(P.s + 1) 句" }
        case .blindPass, .blindHundred:
            applyAutomaticSubMode(.hidden)
            if streamReady {
                // 与前面几遍一致：←/→ 切到下一句后自动开始播放当前句（暂停用空格，不重新从整节第一句开始）
                playFreeCurrent()
                if ls100Progress.lsStage == .blindHundred {
                    lapLabel = "第5步盲跟 · 第 \(P.s + 1)/\(sentences.count) 句（单句播放不增加整节遍数）"
                } else {
                    lapLabel = "第1遍无字幕盲听 · 第 \(P.s + 1)/\(sentences.count) 句"
                }
            } else {
                lapLabel = "\(ls100Progress.lsStage.shortTitle) · 第 \(P.s + 1)/\(sentences.count) 句"
            }
        }
    }

    func setLS100TargetPasses(_ n: Int) {
        ls100Progress.setTarget(n)
        persistLS100()
        if ls100Progress.lsStage == .blindHundred {
            lapLabel = "盲跟目标已设为 \(ls100Progress.targetPasses) 遍 · 当前 \(ls100Progress.blindPassCount) 遍"
        }
    }

    func setLS100SegmentTarget(_ n: Int) {
        ls100Progress.setSegmentTarget(n)
        persistLS100()
        if ls100Progress.lsStage == .segmentDrill {
            if lsPhase == .done && !lsIsTargetMet { lsPhase = .idle }
            lapLabel = "单句循环目标已设为 \(ls100Progress.segmentTarget) 遍 · 当前句已练 \(ls100Progress.drillPasses(si: P.s)) 遍"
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
        if ls100Progress.lsStage == .segmentDrill {
            if streamReady { playLS100ListenPass() } else { retryStream() }
        }
        app.showToast("已重置本句片段循环遍数")
    }

    func jumpToLSSentenceFromLoop(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        jumpToSentence(idx)
    }

    private func creditLS100FromRecording(sc _: ShadowScore.Result) {
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        ls100Progress.recordSpeak(si: P.s)
        if ls100Progress.lsStage == .segmentDrill {
            ls100Progress.creditDrill(si: P.s, by: 1)
            let done = ls100Progress.drillPasses(si: P.s)
            if done >= ls100Progress.segmentTarget {
                lsPhase = .done
                applyAutomaticSubMode(.english)
            } else {
                lsPhase = .idle
            }
            lapLabel = "开口已计遍 · 本句循环 \(done)/\(ls100Progress.segmentTarget) 遍"
        } else {
            lapLabel = "录音已计开口练习"
        }
        persistLS100()
    }

    private func persistLS100() {
        app.saveLS100Progress(ls100Progress, vid: course.id, sec: section.n)
    }

    // MARK: 中文字幕生成（本机 Ollama hy-mt2）与进度刷新

    /// 当前小节中文字幕就绪句数（用于第2遍起播闸门）
    var sectionZhReadyCount: Int {
        section.sentences.filter { !$0.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    var isCurrentSectionZhReady: Bool {
        !section.sentences.isEmpty && sectionZhReadyCount >= section.sentences.count
    }

    var shouldHoldZhPlayback: Bool {
        ModePolicy.shouldHoldForZhSubtitles(sessionMode: mode, lsStage: ls100Progress.lsStage,
                                            zhReadyCount: sectionZhReadyCount,
                                            zhTotalCount: section.sentences.count,
                                            allowEarly: zhAllowPlayEarly)
    }

    func updateZhWaitingText() {
        let done = sectionZhReadyCount
        let total = section.sentences.count
        zhProgressText = "本节中文字幕准备中（\(done)/\(total) 句）· 字幕就绪后自动播放，视频暂不抢跑"
        if !zhWaitError.isEmpty {
            zhProgressText = "中文字幕暂未就绪（本节 \(done)/\(total) 句）"
        }
        lapLabel = "等待中文字幕就位 · 本节 \(done)/\(total) 句（就绪后自动开始第2遍）"
    }

    // MARK: - 原视频画面就绪闸门（v1.6.5：画面未出来不先放声音，画面出来自动起播）

    /// 若当前画面未就绪且需拦截，则挂起声音、登记画面就绪后执行的闭包并返回 true；否则原样放行返回 false。
    @discardableResult
    func holdPlaybackForOriginalVideo(_ resume: @escaping () -> Void) -> Bool {
        guard shouldHoldOriginalVideo else { return false }
        pendingAfterOriginalVideo = resume
        epoch += 1
        scheduleTask?.cancel(); scheduleTask = nil
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        stopRangeFollow()
        player.pause()
        P.playing = false
        if lsPhase == .listen { lsPhase = .idle }
        waitingForOriginalVideo = true
        lapLabel = "原视频画面准备中 · 画面出来后自动播放（也可点「先听声音」）"
        return true
    }

    func cancelOriginalVideoHold() {
        pendingAfterOriginalVideo = nil
        waitingForOriginalVideo = false
    }

    /// 由 VideoSyncController 在开始准备原视频时调用：登记画面尚未就绪，并立即收住任何已抢先起播的声音。
    func videoGateLoadingStarted(expected: Bool) {
        guard expected else {
            disableOriginalVideoGate()
            return
        }
        originalVideoExpected = true
        originalVideoReady = false
        originalVideoPreparing = true
        if shouldHoldOriginalVideo, player.isPlaying || player.isPreparing || P.playing {
            _ = holdPlaybackForOriginalVideo { [weak self] in self?.resumeDefaultPlaybackForVideoGate() }
        }
    }

    /// 原视频已 readyToPlay 且首帧上屏后回调：撤掉闸门并执行挂起的自动播放动作（仅一次）。
    func videoGateBecameReady() {
        originalVideoExpected = true
        originalVideoReady = true
        originalVideoPreparing = false
        let pending = pendingAfterOriginalVideo
        pendingAfterOriginalVideo = nil
        waitingForOriginalVideo = false
        pending?()
    }

    /// 原视频加载失败时回退为纯音频跟读（与失败占位卡承诺一致），不无限卡住用户。
    func videoGateFailed(_ message: String) {
        originalVideoExpected = false
        originalVideoReady = false
        originalVideoPreparing = false
        let pending = pendingAfterOriginalVideo
        pendingAfterOriginalVideo = nil
        waitingForOriginalVideo = false
        if pending != nil, !message.isEmpty {
            app.showToast("原视频画面暂不可用，已自动切为纯音频跟读")
        }
        pending?()
    }

    /// 视频视图退出/非本地引擎不支持视频时关闭闸门，不触发自动起播。
    func disableOriginalVideoGate() {
        originalVideoExpected = false
        originalVideoReady = false
        originalVideoPreparing = false
        pendingAfterOriginalVideo = nil
        waitingForOriginalVideo = false
    }

    /// 用户显式选择「不等画面，先听声音」：本次会话不再被画面闸门拦截；若画面稍后出来会自动对齐当前音频时钟。
    func playIgnoringOriginalVideoGate() {
        videoAllowPlayEarly = true
        let pending = pendingAfterOriginalVideo
        pendingAfterOriginalVideo = nil
        waitingForOriginalVideo = false
        lapLabel = "已按你的选择先播放声音 · 画面准备好后自动对齐"
        if let pending { pending() } else { resumeDefaultPlaybackForVideoGate() }
    }

    private func resumeDefaultPlaybackForVideoGate() {
        if mode == .ls100 {
            switch ls100Progress.lsStage {
            case .blindPass, .zhSubtitle, .blindHundred: playLS100Range()
            case .segmentDrill: playLS100ListenPass()
            case .enSubtitle: playFreeCurrent()
            }
        } else if mode == .freeListen {
            if sentences.isEmpty { startSegmentLap() } else { playFreeCurrent() }
        } else {
            startStep()
        }
    }

    func cancelZhWait() {
        if waitingForZhSubtitles {
            waitingForZhSubtitles = false
            zhWaitToken += 1
        }
    }

    func beginZhWaitForCurrentSection() {
        guard mode == .ls100, ls100Progress.lsStage == .zhSubtitle else { return }
        player.pause()
        player.stopRepeat()
        P.playing = false; P.paused = false
        lsPhase = .idle
        stopRangeFollow()
        stopAuxiliaryPlayback()
        applyAutomaticSubMode(.chinese)
        zhWaitError = ""
        zhWaitToken += 1
        waitingForZhSubtitles = true
        updateZhWaitingText()
        if zhPollTask == nil {
            startZhTranslationAndPolling()
        }
    }

    /// 字幕全部就绪且当前仍在等待状态 → 自动开始第2遍整节播放（只触发一次）
    @discardableResult
    func tryAutoStartAfterZhMerge() -> Bool {
        guard waitingForZhSubtitles else { return false }
        guard mode == .ls100, ls100Progress.lsStage == .zhSubtitle else {
            waitingForZhSubtitles = false
            return false
        }
        guard isCurrentSectionZhReady else { return false }
        waitingForZhSubtitles = false
        zhWaitError = ""
        zhProgressText = "本节中文字幕已就绪（\(section.sentences.count)/\(section.sentences.count) 句）· 已自动开始播放"
        playLS100Range()
        return true
    }

    /// 用户显式选择「不等字幕直接播放」：立即放行本次阶段播放，后台翻译继续（补齐后只更新文本不打断声音）
    func playZhAnywayIgnoringSubtitles() {
        zhAllowPlayEarly = true
        waitingForZhSubtitles = false
        zhWaitError = ""
        zhProgressText = "已按你的选择先播放本节 · 中文字幕补齐后自动填入"
        if streamReady { playLS100Range() } else { retryStream() }
    }

    func startZhTranslationAndPolling(forceRetry: Bool = false) {
        guard app.engineMode == "local" else {
            zhProgressText = "当前为远程音频服务：中文字幕若未随语料提供，请切回本机独立引擎生成"
            if waitingForZhSubtitles {
                zhWaitError = "远程模式暂不支持本机离线翻译中文字幕"
            }
            return
        }
        zhPollTask?.cancel()
        let vid = course.id
        let priorityTexts = section.sentences.map { $0.text }
                zhPollTask = Task { [weak self] in
            guard let self else { return }
            // 先拉一次服务端内存/缓存里已有的中文（后台预翻可能已备好），命中则零等待直接起播
            await self.mergeFreshZhFromServer()
            if self.tryAutoStartAfterZhMerge() { return }
            if forceRetry { self.zhWaitError = "" }
            _ = try? await APIClient.shared.translateZh(self.app.baseURL, videoId: vid, priorityTexts: priorityTexts)
            var sawError = ""
            for tick in 0..<180 {
                guard !Task.isCancelled else { return }
                let napMs: UInt64 = tick < 30 ? 1_000_000_000 : 2_000_000_000
                try? await Task.sleep(nanoseconds: napMs)
                guard !Task.isCancelled else { return }
                guard let prog = try? await APIClient.shared.fetchZhProgress(self.app.baseURL, videoId: vid) else { continue }
                await self.mergeFreshZhFromServer()
                if self.tryAutoStartAfterZhMerge() { return }
                await MainActor.run {
                    if self.waitingForZhSubtitles {
                        self.updateZhWaitingText()
                    } else {
                        self.zhProgressText = prog.running
                            ? "本机翻译中文字幕：\(prog.done)/\(prog.total) 句…"
                            : (prog.error.isEmpty ? "中文字幕进度：\(prog.done)/\(prog.total) 句" : "中文字幕翻译提示：\(prog.error)")
                    }
                    if !prog.error.isEmpty {
                        sawError = prog.error
                        if self.waitingForZhSubtitles { self.zhWaitError = prog.error }
                    }
                }
                if !prog.running && prog.error.isEmpty { break }
            }
            _ = sawError
        }
    }

    func mergeFreshZhFromServer() async {
        guard let fresh = try? await APIClient.shared.video(app.baseURL, course.id, useDiskCache: false) else { return }
        app.courseCache[fresh.id] = fresh
        if app.detailCourse?.id == fresh.id { app.detailCourse = fresh }
        var byStart: [Int: String] = [:]
        for s in fresh.sections.flatMap(\.sentences) where !s.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            byStart[s.startMs] = s.zh.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let cur = section.sentences
        var updated = cur
        var changed = false
        for i in updated.indices {
            if let z = byStart[updated[i].startMs], updated[i].zh != z {
                updated[i].zh = z; changed = true
            }
        }
        if changed {
            objectWillChange.send()
            section.sentences = updated
        }
    }

    // MARK: 自定义课程字幕手动重校（优先 YouTube 人工 CC + 词级对齐，否则本机 Whisper）

    func startRepairCaptions() {
        guard course.isCustomImport, app.engineMode == "local", !repairingCaptions else { return }
        repairingCaptions = true
        repairStatusText = "正在重新获取字幕并校准句边界…"
        Task { [weak self] in
            guard let self else { return }
            do {
                let jid = try await APIClient.shared.repairCaptions(self.app.baseURL, videoId: self.course.id)
                self.repairJobId = jid
                for _ in 0..<150 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard let job = try? await APIClient.shared.importJobStatus(self.app.baseURL, jobId: jid) else { continue }
                    self.repairStatusText = "\(job.stage)：\(job.message)"
                    if job.status == "done" {
                        self.repairingCaptions = false
                        self.repairStatusText = "字幕重校完成！正在刷新本节字幕…"
                        if let fresh = try? await APIClient.shared.video(self.app.baseURL, self.course.id, useDiskCache: false) {
                            self.app.courseCache[fresh.id] = fresh
                            self.app.detailCourse = fresh
                            if let freshSec = fresh.sections.first(where: { $0.n == self.section.n }) ?? fresh.sections.first {
                                self.objectWillChange.send()
                                self.section = freshSec
                                self.P.s = min(self.P.s, max(0, freshSec.sentences.count - 1))
                            }
                            Task { await self.mergeFreshZhFromServer() }
                        }
                        self.app.showToast("字幕已用最新算法重校并更新")
                        self.stopAll()
                        Task { await self.ensureStreamAndStart() }
                        return
                    } else if job.status == "error" {
                        self.repairingCaptions = false
                        self.repairStatusText = "字幕重校失败：\(job.message)"
                        return
                    }
                }
                self.repairingCaptions = false
            } catch {
                self.repairingCaptions = false
                self.repairStatusText = "重校启动失败：\(error.localizedDescription)"
            }
        }
    }
}

// MARK: - 单句列表按钮原位反馈与明确动作（v1.6.1）

extension PracticeSession {
    /// 在被点击的卡片内部展示一条即时回执（带图标与颜色，自动到期消失），同时同步到主状态文字。
    func flashCardNotice(_ idx: Int, icon: String, text: String, tone: String = "blue", duration: Double = 4.0) {
        guard sentences.indices.contains(idx) else { return }
        noticeSerialCounter += 1
        let serial = noticeSerialCounter
        cardNotices[idx] = CardActionNotice(icon: icon, text: text, tone: tone, serial: serial)
        noticeClearTasks[idx]?.cancel()
        noticeClearTasks[idx] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0.5, duration) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            if self.cardNotices[idx]?.serial == serial {
                self.cardNotices.removeValue(forKey: idx)
            }
        }
    }

    /// 清除某句的提示条（用于用户手动关闭或状态切换）。
    func dismissCardNotice(_ idx: Int) {
        noticeClearTasks[idx]?.cancel()
        noticeClearTasks[idx] = nil
        cardNotices.removeValue(forKey: idx)
    }

    /// 右侧单句卡「播放」按钮：
    /// - 永远播用户点的那一句（而非整节开头）；
    /// - 正在本句播放/准备时再点一次立即暂停/取消；
    /// - 准备切句与音频加载期间立即给出转圈反馈；播放失败显式报错不静默。
    func tapQueuePlay(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        if isSelectingLoopRange {
            tapLoopLineForSelection(idx)
            flashCardNotice(idx, icon: "checkmark.circle.fill", text: selectionBannerForNotice, tone: "blue", duration: 4)
            return
        }
        let s = sentences[idx]
        // 录音中点击播放：若正在录本句，点播放不结束录音（防止误触丢录音），直接提示
        if recorder.isRecording {
            let rIdx = recordingSentenceIdx ?? P.s
            if rIdx == idx {
                flashCardNotice(idx, icon: "mic.fill", text: "正在录这一句：请先点上方红色「结束并评分」", tone: "red", duration: 4)
            } else {
                flashCardNotice(idx, icon: "info.circle", text: "第 \(rIdx + 1) 句正在录音，先结束录音再播放原声", tone: "amber", duration: 4)
            }
            return
        }

        // 点击当前正在发声（含区间跟播中的行）/准备中的按钮 -> 暂停或取消
        let isPreparingRow = preparingSentenceIdx == idx || (displaySentenceIndex == idx && player.isPreparing && P.playing)
        if displaySentenceIndex == idx && lsPhase != .speak && (player.isPlaying || isPreparingRow) {
            let wasRangeFollow = rangeDisplayIdx != nil
            pausePlayback()
            preparingWatchTask?.cancel()
            preparingSentenceIdx = nil
            lsPhase = .idle
            let msg = wasRangeFollow ? "已暂停跟播 · 停在第 \(idx + 1) 句（点本句「重播」可单独精练这句）" : "已暂停第 \(idx + 1) 句 · 点「重播本句」从头再听"
            flashCardNotice(idx, icon: "pause.circle.fill", text: msg, tone: "amber", duration: 4)
            return
        }

        // 开始播放指定单句
        stopRangeFollow()
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        lsPhase = .idle
        shadowPending = false; replayOnce = false
        preview.stop()
        urlPreview.stop()
        previewSentenceStartMs = nil
        player.stopRepeat()
        player.pause()
        if abLoopOn {
            abLoopOn = false; abExplicitFirst = nil; abExplicitLast = nil
        }
        P.s = idx; P.repeatCount = 0; P.elapsedMs = 0; P.recording = false

        guard mode == .ls100 else {
            if shouldHoldOriginalVideo, streamReady {
                _ = holdPlaybackForOriginalVideo({ [weak self] in self?.playFreeCurrent() })
                lapLabel = "原视频画面准备中 · 就绪后自动播放第 \(idx + 1) 句"
                flashCardNotice(idx, icon: "clock.fill", text: "原视频画面准备中 · 画面出来后自动播放第 \(idx + 1) 句", tone: "amber", duration: 6)
                return
            }
            if streamReady {
                playFreeCurrent()
                lapLabel = "正在播放第 \(idx + 1) 句 · 点按钮可暂停"
                flashCardNotice(idx, icon: "speaker.wave.2.fill", text: "正在播放第 \(idx + 1) 句原声", tone: "green", duration: 4)
                watchRowPreparing(idx, expectedEpoch: epoch)
            } else {
                flashCardNotice(idx, icon: "arrow.triangle.2.circlepath", text: "音频流尚未就绪，正在重新拉取…", tone: "amber", duration: 6)
                retryStream()
            }
            return
        }

        ls100Progress.sentenceIndex = idx
        saveProgressSnapshot()
        persistLS100()

        // 未手动修改过字幕时按当前 100LS 阶段应用默认字幕；若用户已打开/切换字幕，点击右侧播放绝不重置
        applyAutomaticSubMode(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: ls100Progress.lsStage, current: subMode))

        guard streamReady, effectiveAudioURL() != nil else {
            flashCardNotice(idx, icon: "arrow.triangle.2.circlepath", text: "音频未就绪，正在重新拉流，请稍候再点播放…", tone: "amber", duration: 6)
            retryStream()
            return
        }

        if holdPlaybackForOriginalVideo({ [weak self] in self?.tapQueuePlay(idx) }) {
            flashCardNotice(idx, icon: "clock.fill", text: "原视频画面准备中 · 画面出来后自动播放第 \(idx + 1) 句", tone: "amber", duration: 6)
            return
        }
        preparingSentenceIdx = idx
        if ls100Progress.lsStage == .segmentDrill {
            playLS100ListenPass()
            lapLabel = "第4步片段循环 · 第 \(idx + 1) 句原声播放中（目标 \(ls100Progress.segmentTarget) 遍，已练 \(ls100Progress.drillPasses(si: idx))）"
            flashCardNotice(idx, icon: "play.circle.fill", text: "正在播放第 \(idx + 1) 句 · 播完进入跟读窗口（也可直接点录音评分）", tone: "green", duration: 5)
            watchRowPreparing(idx, expectedEpoch: epoch)
        } else {
            epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
            sentencePlayToken += 1
            let myEpoch = epoch, myTok = sentencePlayToken
            currentExactClip = nil
            P.playing = true; P.paused = false
            lsPhase = .listen
            let secText = String(format: "%.1f", Double(s.durMs) / 1000.0)
            lapLabel = "正在播放第 \(idx + 1)/\(sentences.count) 句原声（\(secText) 秒）"
            flashCardNotice(idx, icon: "speaker.wave.2.fill", text: "正在播放第 \(idx + 1) 句本句原声（\(secText) 秒）· 再点可暂停", tone: "green", duration: 4.5)
            playExactSentence(s: s, idx: idx, on: player, rate: speed, repeatRange: loopCurrentSentence,
                              isStillCurrent: { [weak self] in
                                  guard let self else { return false }
                                  return self.epoch == myEpoch && self.sentencePlayToken == myTok && self.mode == .ls100 && self.P.s == idx
                              }) { [weak self] in
                guard let self, self.epoch == myEpoch, self.P.s == idx else { return }
                self.preparingSentenceIdx = nil
                if self.loopCurrentSentence { return }
                self.P.playing = false; self.P.paused = true; self.lsPhase = .idle
                self.lapLabel = "第 \(idx + 1) 句播放完成 · 点「重播本句」或点「录音评分」开口"
                self.flashCardNotice(idx, icon: "checkmark.circle", text: "本句播放完成 · 可重播，或点「录音评分」跟读", tone: "blue", duration: 4)
            }
            watchRowPreparing(idx, expectedEpoch: myEpoch)
        }
    }

    private var selectionBannerForNotice: String {
        if loopSelAnchor != nil { return "已记下起点，请再点另一句作为区间终点" }
        if let a = loopSelFirst, let b = loopSelLast { return "已选好循环区间：第 \(min(a, b) + 1)–\(max(a, b) + 1) 句" }
        return "已选择本句作为循环起点"
    }

    private func watchRowPreparing(_ idx: Int, expectedEpoch: Int) {
        preparingWatchTask?.cancel()
        preparingWatchTask = Task { @MainActor [weak self] in
            for _ in 0..<100 { // 最长跟踪 10 秒（首句远端拉流预留）
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self else { return }
                if self.preparingSentenceIdx != idx { return }
                if self.epoch != expectedEpoch { self.preparingSentenceIdx = nil; return }
                if self.player.isPlaying {
                    self.preparingSentenceIdx = nil
                    return
                }
                if !self.player.loadError.isEmpty {
                    self.preparingSentenceIdx = nil
                    self.P.playing = false; self.P.paused = false
                    self.flashCardNotice(idx, icon: "speaker.slash.fill", text: "播放失败：\(self.player.loadError)", tone: "red", duration: 8)
                    return
                }
            }
            if let self, self.preparingSentenceIdx == idx { self.preparingSentenceIdx = nil }
        }
    }

    /// 播放器底层 loadError 上抛到当前卡片与 lapLabel（否则 AVPlayer 失败时完全静默）。
    func notifyPlayerLoadError(_ msg: String) {
        guard !msg.isEmpty else { return }
        let idx = P.s
        P.playing = false; P.paused = false
        preparingWatchTask?.cancel()
        preparingSentenceIdx = nil
        lapLabel = "音频播放失败：\(msg)"
        flashCardNotice(idx, icon: "speaker.slash.fill", text: "播放失败：\(msg)（可点「重试取流」）", tone: "red", duration: 9)
    }

    /// 右侧单句卡「录音 / 结束并评分」按钮。
    func tapQueueRecord(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        if recorder.isRecording {
            let rIdx = recordingSentenceIdx ?? P.s
            if rIdx == idx {
                finishRecordingAndScore()
            } else {
                // 换句录音：先完整结束并保存上一句录音与评分，再干净启动新句
                finishRecordingAndScore()
                micStartingSentenceIdx = idx
                flashCardNotice(idx, icon: "mic.badge.plus", text: "上一句已结束并出分，正在准备录制第 \(idx + 1) 句…", tone: "amber", duration: 3)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 260_000_000)
                    guard let self, self.micStartingSentenceIdx == idx else { return }
                    self.beginQueueRecordingGranted(on: idx)
                }
            }
            return
        }
        if micStartingSentenceIdx != nil { return }

        let perm = MicRecorder.micPermissionStatus
        if perm == .authorized {
            beginQueueRecordingGranted(on: idx)
        } else {
            micStartingSentenceIdx = idx
            flashCardNotice(idx, icon: "mic.badge.plus", text: "正在请求麦克风权限，请在系统弹窗中点击允许…", tone: "amber", duration: 20)
            Task { @MainActor [weak self] in
                let granted = await MicRecorder.requestMicPermission()
                guard let self, self.micStartingSentenceIdx == idx else { return }
                if granted {
                    self.beginQueueRecordingGranted(on: idx)
                } else {
                    self.micStartingSentenceIdx = nil
                    flashCardNotice(idx, icon: "mic.slash.fill", text: "未获得麦克风权限：请前往「系统设置 → 隐私与安全性 → 麦克风」开启后重试", tone: "red", duration: 10)
                    self.app.showToast("请先开启麦克风权限后再录音评分")
                }
            }
        }
    }

    private func beginQueueRecordingGranted(on idx: Int) {
        guard sentences.indices.contains(idx) else { return }
        micStartingSentenceIdx = nil
        // 干净停止播放与计时器（不走 jumpToSentence，避免切句自动播放与录音互相抢）
        lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
        preparingWatchTask?.cancel(); preparingWatchTask = nil
        preparingSentenceIdx = nil
        epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
        player.pause(); player.stopRepeat()
        if abLoopOn { abLoopOn = false; abExplicitFirst = nil; abExplicitLast = nil }
        preview.stop(); urlPreview.stop(); previewSentenceStartMs = nil
        shadowPending = false; lsPhase = .idle; lsSpeakRemaining = 0
        P.playing = false; P.paused = false
        P.s = idx; P.repeatCount = 0; P.elapsedMs = 0
        ls100Progress.sentenceIndex = idx
        beginRecordingNow()
        saveProgressSnapshot()
        if mode == .ls100 { persistLS100() }
        if recorder.isRecording {
            flashCardNotice(idx, icon: "mic.fill", text: "正在录音第 \(idx + 1) 句 · 大声跟读，说完点上方红色「结束并评分」", tone: "red", duration: 40)
        } else {
            flashCardNotice(idx, icon: "mic.slash.fill", text: "录音启动失败：\(lapLabel)", tone: "red", duration: 8)
        }
    }

    /// 点选列表里的非当前行卡片本体：定位并明确告知已选中（播放交给 ▶ 按钮，避免误触）。
    func selectQueueSentence(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        if isSelectingLoopRange {
            tapQueuePlay(idx)
            return
        }
        if recorder.isRecording {
            flashCardNotice(idx, icon: "mic.fill", text: "正在录第 \((recordingSentenceIdx ?? P.s) + 1) 句，先点「结束并评分」再切换", tone: "amber")
            return
        }
        if P.s != idx {
            epoch += 1; scheduleTask?.cancel(); scheduleTask = nil
            lsSpeakTimer?.invalidate(); lsSpeakTimer = nil
            player.pause(); P.playing = false; P.paused = false; lsPhase = .idle
            preparingWatchTask?.cancel(); preparingSentenceIdx = nil
            P.s = idx; P.repeatCount = 0
            if mode == .ls100 {
                ls100Progress.sentenceIndex = idx
                applyAutomaticSubMode(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: ls100Progress.lsStage, current: subMode))
                persistLS100()
            }
            saveProgressSnapshot()
        }
        lapLabel = "已选中第 \(idx + 1) 句 · 点「播放本句」听原声，或点「录音评分」"
        flashCardNotice(idx, icon: "cursorarrow.click.2", text: "已选中第 \(idx + 1) 句 · 点上方「播放本句」或「录音评分」", tone: "blue", duration: 3)
    }

    /// 单独试听某句标准原声（走 urlPreview，不打乱学习进度；再点一次停止）。
    func previewQueueReference(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        let s = sentences[idx]
        if urlPreview.isPlaying && previewSentenceStartMs == s.startMs {
            urlPreview.stop(); previewSentenceStartMs = nil
            flashCardNotice(idx, icon: "stop.circle", text: "已停止原声试听", tone: "blue", duration: 2.5)
            return
        }
        guard streamReady, effectiveAudioURL() != nil else {
            flashCardNotice(idx, icon: "arrow.triangle.2.circlepath", text: "音频未就绪，正在重新拉流…", tone: "amber")
            retryStream()
            return
        }
        player.pause(); P.playing = false; P.paused = true
        preview.stop()
        previewToken += 1
        let myTok = previewToken
        previewSentenceStartMs = s.startMs
        playExactSentence(s: s, idx: idx, on: urlPreview, rate: 1.0, repeatRange: false,
                          isStillCurrent: { [weak self] in
                              guard let self else { return false }
                              return self.previewToken == myTok && self.previewSentenceStartMs == s.startMs
                          }) { [weak self] in
            guard let self, self.previewToken == myTok else { return }
            self.previewSentenceStartMs = nil
        }
        flashCardNotice(idx, icon: "speaker.wave.2.fill", text: "正在播放第 \(idx + 1) 句标准原声（1.0x 语速，再点可停止）", tone: "blue", duration: 4)
    }

    /// 回听某句最近一次录音，按钮状态随 playingPath 同步变化。
    func toggleQueueRecordingPlayback(idx: Int, path: String) {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
            flashCardNotice(idx, icon: "exclamationmark.triangle", text: "录音文件已不在本机，请重新录制", tone: "amber")
            return
        }
        if preview.playingPath == path {
            preview.stop()
            flashCardNotice(idx, icon: "stop.circle", text: "已停止录音回放", tone: "blue", duration: 2.5)
        } else {
            player.pause(); P.playing = false; P.paused = true
            preview.play(path: path)
            flashCardNotice(idx, icon: "ear.fill", text: "正在回听你的录音 · 再点「停止回放」可结束", tone: "green", duration: 4)
        }
    }

    func toggleQueueStar(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        let s = sentences[idx]
        P.s = idx
        let wasSaved = app.isPhraseSaved(english: s.text, vid: course.id, startMs: s.startMs)
        toggleCurrentSentencePhrase()
        flashCardNotice(idx,
                        icon: wasSaved ? "star.slash.fill" : "star.fill",
                        text: wasSaved ? "已取消收藏本句" : "已收藏到短语库（可在「短语」页复习）",
                        tone: wasSaved ? "gray" : "amber", duration: 3.5)
    }

    func toggleQueueAB(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        let s = sentences[idx]
        let singleActive = abLoopOn && abExplicitFirst == idx && abExplicitLast == idx
            || (abLoopOn && abA.map { abs($0 - (s.startMs + subtitleDelayMs)) < 60 } ?? false && abB.map { abs($0 - (s.endMs + subtitleDelayMs)) < 80 } ?? false)
        if singleActive {
            abLoopOn = false; abA = nil; abB = nil; abExplicitFirst = nil; abExplicitLast = nil
            player.stopRepeat()
            pausePlayback()
            flashCardNotice(idx, icon: "repeat", text: "已关闭本句 AB 循环并暂停播放", tone: "gray", duration: 4)
        } else {
            loopSentenceAB(idx)
            flashCardNotice(idx, icon: "repeat.circle.fill", text: "已开启第 \(idx + 1) 句循环播放（AB 循环中，再点可停止）", tone: "green", duration: 6)
        }
    }

    func toggleChineseUnderEnglish() {
        showChineseUnderEnglish.toggle()
        AppSettings.set(showChineseUnderEnglish, forKey: "shadow.showChineseUnderEnglish")
        flashCardNotice(P.s,
                        icon: "character.book.closed.fill",
                        text: showChineseUnderEnglish ? "已开启英文字幕下方中文字幕翻译" : "已关闭英文字幕下方中文字幕翻译",
                        tone: showChineseUnderEnglish ? "green" : "gray", duration: 4)
        if showChineseUnderEnglish {
            ensureChineseUnderEnglishSubtitles()
        }
    }

    /// 开启英文字幕下方中文时：先从服务端合并已有译文；当前小节有缺句则在后台触发本机中文字幕补齐。
    func ensureChineseUnderEnglishSubtitles() {
        guard showChineseUnderEnglish else { return }
        let missing = section.sentences.contains { $0.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard missing else { return }
        Task { [weak self] in
            guard let self else { return }
            await self.mergeFreshZhFromServer()
            await MainActor.run {
                guard self.showChineseUnderEnglish else { return }
                let stillMissing = self.section.sentences.contains { $0.zh.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                guard stillMissing else { return }
                if self.app.engineMode == "local" {
                    if self.zhPollTask == nil {
                        self.startZhTranslationAndPolling()
                    }
                } else {
                    self.zhProgressText = "远程模式暂无中文字幕：切回本机独立引擎可自动生成"
                }
            }
        }
    }

    func toggleQueueGloss() {
        guard subMode == .english || subMode == .gloss else { return }
        let toGloss = subMode != .gloss
        setSubMode(toGloss ? .gloss : .english)
        let targetIdx = P.s
        flashCardNotice(targetIdx, icon: "captions.bubble.fill", text: toGloss ? "已开启词下中文短释义（所有句子同步显示）" : "已切回纯英文字幕（词下释义已关闭）", tone: toGloss ? "green" : "blue", duration: 4)
    }

    func toggleQueueReview(_ idx: Int) {
        guard (0..<sentences.count).contains(idx) else { return }
        let s = sentences[idx]
        let inReview = app.review.contains(s.text)
        app.toggleReview(chunk: s.text, vid: course.id, sec: sessionSectionNumberForReview, si: idx)
        flashCardNotice(idx,
                        icon: inReview ? "calendar.badge.minus" : "calendar.badge.checkmark",
                        text: inReview ? "已移出明日复习清单" : "已加入明日复习清单（明天复习日出现）",
                        tone: inReview ? "gray" : "green", duration: 4)
    }

    private var sessionSectionNumberForReview: Int { section.n }

    // MARK: - 跨模式辅助音频 / 区间字幕跟随 / 单句循环工具收口

    /// 停掉所有辅助试听（标准原声 urlPreview、录音回放 preview）并作废未完成的异步精剪回调。
    func stopAuxiliaryPlayback() {
        previewToken += 1
        previewSentenceStartMs = nil
        urlPreview.stop()
        preview.stop()
    }

    /// 停止区间/连续跟播。commitPosition=true 时（如用户主动暂停、区间自然播完）把跟播句落定为 P.s（仅自由精听），避免右侧跳回旧位置。
    func stopRangeFollow(commitPosition: Bool = false) {
        if commitPosition, let r = rangeDisplayIdx, (0..<sentences.count).contains(r), mode == .freeListen {
            P.s = r
        }
        rangeFollowTimer?.invalidate()
        rangeFollowTimer = nil
        rangeDisplayIdx = nil
    }

    /// 按主播放器绝对时钟匹配当前正在发声的字幕句，同时驱动左侧字幕卡与右侧「逐句精听」当前句高亮/滚动。
    private func startRangeFollow(initialAbsMs: Double? = nil) {
        rangeFollowTimer?.invalidate()
        rangeDisplayIdx = sentenceIndex(atAbsMs: initialAbsMs ?? player.currentAbsMs)
        let t = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.rangeFollowTimer != nil else { return }
                if self.player.isPlaying, let idx = self.sentenceIndex(atAbsMs: self.player.currentAbsMs) {
                    if self.rangeDisplayIdx != idx { self.rangeDisplayIdx = idx }
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        rangeFollowTimer = t
    }

    private func sentenceIndex(atAbsMs ms: Double) -> Int? {
        ModePolicy.sentenceIndex(atAbsMs: ms, delayMs: subtitleDelayMs, sentences: sentences)
    }

    /// 重建会话后只把状态机/字幕/提示就位，不自动播放原声（切全局轨道时静音待命）。
    private func prepareIdleReadyLabel() {
        stopRangeFollow()
        switch mode {
        case .ls100:
            enterLS100Stage(ls100Progress.stage, autoplay: false)
            if !sentences.isEmpty {
                switch ls100Progress.lsStage {
                case .blindPass, .zhSubtitle, .blindHundred:
                    lapLabel = "已切换至 100LS · 按空格或「播放本节」开始整节听读（当前选中第 \(P.s + 1) 句）"
                case .enSubtitle, .segmentDrill:
                    lapLabel = "已切换至 100LS · 第 \(P.s + 1) 句就绪，点「播放本句」或按空格开始"
                }
            }
        case .sevenStep:
            applyAutomaticSubMode(Steps.CC[P.step] ? (subMode == .gloss ? .gloss : .english) : .hidden)
            if P.step == 3 || P.step == 5 { initHardChecked() }
            lapLabel = "\(stepLabel) · 已就绪，按空格或主按钮开始"
        case .freeListen:
            if subMode == .hidden && !sentences.isEmpty {
                applyAutomaticSubMode(app.prefs.defaultSubtitleMode == .hidden ? .english : app.prefs.defaultSubtitleMode)
            }
            lapLabel = sentences.isEmpty ? "区间泛听就绪 · 空格播放整段区间" : "自由精听就绪 · 空格播放本句，←/→ 切句"
        }
    }

    /// 手动设置单句循环（右侧卡片右键菜单与顶部循环菜单共用，标记为用户自定义以保持粘性）。
    func setSingleLoop(_ on: Bool) {
        userCustomizedLoopSingle = true
        loopCurrentSentence = on
        if !on { player.stopRepeat() }
        reconcileShadowPoseAfterManualChange()
    }

    /// 循环菜单「单句循环」统一入口：带 100LS 整节阶段保护与明确开关反馈。
    func toggleSingleLoopTool() {
        guard canUseSentenceLoopTools else {
            app.showToast("当前 100LS 阶段为整节听读，单句循环请在第3步英文字幕或第4步片段循环开启")
            return
        }
        userCustomizedLoopSingle = true
        loopCurrentSentence.toggle()
        player.stopRepeat()
        if loopCurrentSentence {
            stopRangeFollow()
            if abLoopOn { stopABLoop(silent: true); abA = nil; abB = nil; abExplicitFirst = nil; abExplicitLast = nil }
            if lsPhase == .speak { lsSpeakTimer?.invalidate(); lsSpeakTimer = nil; lsPhase = .idle }
            if streamReady { playFreeCurrent() } else { app.showToast("单句循环已开启，音频就绪后生效"); retryStream() }
        } else {
            pausePlayback()
            lapLabel = mode == .ls100 ? "已关闭单句循环并暂停 · 空格重播" : "已关闭单句循环并暂停"
            app.showToast("单句循环已关闭")
        }
        reconcileShadowPoseAfterManualChange()
    }
}
