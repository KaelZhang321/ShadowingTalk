import AVFoundation
import Combine
import Foundation
import SwiftUI

enum PracticeSheet: String, Identifiable {
    case controls, stages, words, glossary, stageComplete, completion, rules, soe, aiLesson
    var id: String { rawValue }
}

struct SubtitleOptions: OptionSet {
    let rawValue: Int
    static let english = SubtitleOptions(rawValue: 1 << 0)
    static let chinese = SubtitleOptions(rawValue: 1 << 1)
    static let both: SubtitleOptions = [.english, .chinese]
}

struct StagePreview {
    var track: LearningTrack
    var step: Int
}

@MainActor
final class WordSpeaker: ObservableObject {
    private let owner = UUID()
    func speak(_ text: String, language: String = "en-US") {
        NaturalSpeechService.shared.speak(text, language: language, owner: owner)
    }
    func stop() {
        NaturalSpeechService.shared.stop(owner: owner)
    }
}

/// Centralized ViewModel for PracticeView (PRD §19.2).
/// High-frequency telemetry stays isolated in `audio.clock` and `recorder.meter` so the main view never redraws at 10-16Hz.
@MainActor
final class PracticeViewModel: ObservableObject {
    let material: Material
    let section: Material.Section?
    let initialTrack: LearningTrack

    let audio = PlayerModel()
    let wordSpeaker = WordSpeaker()
    let recorder = SOERecorder()
    let liveActivity = PracticeLiveActivity()

    weak var store: LibraryStore?
    weak var saved: SavedExpressionStore?
    private var cancellables: Set<AnyCancellable> = []

    @Published var progress = LocalProgress()
    @Published var loaded = false
    @Published var sheet: PracticeSheet?
    @Published var draftTrack: LearningTrack = .seven
    @Published var draftStep = 0
    @Published var preview: StagePreview?
    @Published var reveal = false
    @Published var earlyChinese = false
    @Published var fullPassReady = false
    @Published var sentencePassReady = false
    @Published var playbackArmed = false
    @Published var exit = false
    @Published var confirmResetStage = false
    @Published var message: String?
    @Published var selectedWords: [Int] = []
    @Published var phraseMode = false
    @Published var hardSentences: Set<Int> = []
    @Published var completionTitle = ""
    @Published var collectionFeedback: String?
    @Published var loopSentence = false
    @Published var postureMode = false
    @Published var glossaryWord = ""
    @Published var glossaryHistory: [String] = []
    @Published var glossaryHints: [Material.PronunciationChange] = []
    @Published var youdaoDetail: YoudaoWordDetail?
    @Published var youdaoLoading = false
    @Published var youdaoError: String?
    @Published var showAnnotations = true
    @Published var stageSummaryTitle = ""
    @Published var stageSummaryDetail = ""
    @Published var interruptionNotice: String?
    @Published var manualSentencePlayback = false
    @Published var subtitleOptions: SubtitleOptions = []
    @Published var latestEvaluation: SOEEvaluation?
    @Published var latestRecordingURL: URL?
    @Published var originalWaveform: [CGFloat] = []
    @Published var isABComparing = false
    @Published var followCountdown: Int?
    @Published var selectedBlindSectionId: String? = nil
    @Published var drillNotice: String? = nil
    @Published var drillTargetSetting: Int
    @Published var showVideoStage = false

    var recordingRefText = ""
    var recordPressActive = false
    private var followCountdownTask: Task<Void, Never>?
    var youdaoTask: Task<Void, Never>?
    var abCompareTask: Task<Void, Never>?
    var soeEvalTask: Task<Void, Never>?
    private var persistTask: Task<Void, Never>?
    private var metadataSyncTask: Task<Void, Never>?
    var abAwaitingOriginalEnd = false
    var latestRecordingStart: Double = 0
    var latestRecordingEnd: Double = 0
    private var activeSessionStart: Date?
    private var accumulatedSessionSeconds = 0

    init(material: Material, section: Material.Section?, initialTrack: LearningTrack) {
        self.material = material
        self.section = section
        self.initialTrack = initialTrack
        let savedTarget = UserDefaults.standard.integer(forKey: "settings.drillTarget")
        self.drillTargetSetting = TrainingPolicy.drillTargetOptions.contains(savedTarget) ? savedTarget : TrainingPolicy.drillTarget
        wireSubscriptions()
    }

    private func wireSubscriptions() {
        // Forward only low-frequency state transitions from audio & recorder to trigger UI updates.
        audio.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        recorder.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        audio.$playing
            .removeDuplicates()
            .sink { [weak self] playingNow in
                guard let self else { return }
                if playingNow {
                    if self.activeSessionStart == nil { self.activeSessionStart = Date() }
                } else {
                    self.flushSessionTime()
                }
            }
            .store(in: &cancellables)

        // Position listener only mutates state when crossing sentence boundary (no 10Hz ViewModel redraws!).
        audio.clock.$position
            .sink { [weak self] pos in self?.followPosition(pos) }
            .store(in: &cancellables)

        audio.$completed
            .sink { [weak self] done in
                guard let self, done else { return }
                if self.abAwaitingOriginalEnd {
                    self.handleABOriginalFinished()
                } else {
                    self.acceptPlaybackCompletion()
                }
            }
            .store(in: &cancellables)

        audio.$error
            .compactMap { $0 }
            .sink { [weak self] _ in
                guard let self else { return }
                self.playbackArmed = false
                self.fullPassReady = false
                self.sentencePassReady = false
                self.stopABCompare()
                Haptics.warning()
            }
            .store(in: &cancellables)

        audio.$interruptions
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.recordPressActive = false
                self.stopABCompare()
                self.flushSessionTime()
                if self.recorder.isRecording { _ = self.recorder.stop() }
                if self.audio.paused {
                    self.interruptionNotice = "通话或耳机断开，已暂停在当前进度；点播放可继续。"
                } else {
                    self.stopAndClear()
                    self.interruptionNotice = "通话或耳机断开，已停止；本遍不计完成。"
                }
                self.updateLiveActivity()
                self.persist()
                Haptics.warning()
            }
            .store(in: &cancellables)

        audio.$loopCompletions
            .filter { $0 > 0 }
            .sink { [weak self] _ in self?.handleLoopCompletion() }
            .store(in: &cancellables)

        recorder.$didAutoStop
            .filter { $0 }
            .sink { [weak self] _ in self?.finishRecordingAndEvaluate() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .playerRemotePlay)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.isPaused { self.audio.resume(); self.updateLiveActivity() }
                else if !self.isPlaying { self.play() }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .playerRemotePause)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.audio.playing { self.audio.pause(); self.updateLiveActivity(); self.persist() }
                else if self.isPlaying { self.stopAndClear(); self.persist() }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .playerRemoteNext)
            .sink { [weak self] _ in self?.changeSentence(1) }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .playerRemotePrevious)
            .sink { [weak self] _ in self?.changeSentence(-1) }
            .store(in: &cancellables)
    }

    // MARK: - Computed State

    var sentences: [Material.Sentence] { section?.sentences ?? material.sentences }
    var scope: String { section?.id ?? "__full__" }
    var textOnly: Bool { material.isDemo || material.media == nil }
    var hasMedia: Bool { !textOnly && store?.localURL(for: material) != nil }
    var hasVideoMedia: Bool {
        guard hasMedia, let media = material.media else { return false }
        let ct = media.contentType.lowercased()
        let fn = media.filename.lowercased()
        return ct.hasPrefix("video/") || fn.hasSuffix(".mp4") || fn.hasSuffix(".mov") || fn.hasSuffix(".m4v")
    }
    var track: LearningTrack { preview?.track ?? progress.track }
    var step: Int { min(max(0, preview?.step ?? progress.step), track.names.count - 1) }
    var index: Int { min(max(0, progress.sentence), max(0, sentences.count - 1)) }
    var current: Material.Sentence? { sentences.isEmpty ? nil : sentences[index] }
    var hundred: Bool { track == .hundred }
    var fullUnit: Bool { track == .seven ? TrainingPolicy.sevenAutomatic(track: track, step: step) : TrainingPolicy.hundredRequiresFullPass(step: step) }
    var missingChinese: Bool { sentences.contains { ($0.translation ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    var holdChinese: Bool { hundred && step == 1 && missingChinese && !earlyChinese }
    var target: Int { TrainingPolicy.sevenTarget(step: step) }
    var totalStart: Double { (sentences.first ?? section?.sentences.first).map { Double($0.startMs) / 1000 } ?? 0 }
    var totalEnd: Double? { (sentences.last ?? section?.sentences.last).map { Double($0.endMs) / 1000 } }

    var blindSections: [Material.Section] { section == nil ? material.sections : [] }
    var activeBlindSection: Material.Section? {
        guard hundred && step == 4, let id = selectedBlindSectionId else { return nil }
        return blindSections.first { $0.id == id }
    }
    var activeBlindSectionIndex: Int? {
        guard let id = activeBlindSection?.id else { return nil }
        return blindSections.firstIndex { $0.id == id }
    }
    var activeBlindSectionRounds: Int {
        guard let sec = activeBlindSection else { return 0 }
        return progress.drillLaps["blind_sec:\(sec.id)"] ?? 0
    }
    var fullUnitDisplayLabel: String {
        if let idx = activeBlindSectionIndex { return "第 \(idx + 1) 段" }
        return "全课"
    }
    var unitStart: Double {
        if let sec = activeBlindSection {
            if let first = sec.sentences.first { return Double(first.startMs) / 1000 }
            if let ms = sec.startMs { return Double(ms) / 1000 }
        }
        return totalStart
    }
    var unitEnd: Double? {
        if let sec = activeBlindSection {
            if let last = sec.sentences.last { return Double(last.endMs) / 1000 }
            if let ms = sec.endMs { return Double(ms) / 1000 }
        }
        return totalEnd
    }
    var canTrain: Bool { hasMedia && !sentences.isEmpty && preview == nil && !textOnly }
    var allowedSentenceIndices: [Int] {
        if !hundred && step == 5 { return hardSentences.sorted() }
        if let sec = activeBlindSection {
            let ids = Set(sec.sentences.map(\.id))
            let matched = sentences.indices.filter { ids.contains(sentences[$0].id) }
            if !matched.isEmpty { return matched }
        }
        return Array(sentences.indices)
    }
    var isPlaying: Bool { audio.playing || (playbackArmed && !audio.paused) }
    var isPaused: Bool { audio.paused && playbackArmed }
    var canStopPlayback: Bool { audio.playing || audio.paused || playbackArmed || followCountdown != nil }
    var isFullUnitActive: Bool { !manualSentencePlayback && (audio.playing || audio.paused || playbackArmed) }
    var playDisabled: Bool { !hasMedia || (holdChinese && !audio.playing && !playbackArmed) || preview != nil }
    var loopActive: Bool { loopSentence || (postureMode && !fullUnit) }
    var showEnglishSubtitle: Bool { !postureMode && subtitleOptions.contains(.english) }
    var showChineseSubtitle: Bool { !postureMode && subtitleOptions.contains(.chinese) }
    var isRecordingBusy: Bool { recorder.isRecording || recorder.isEvaluating }
    var canRecord: Bool { canTrain && current != nil && ((hundred && [2, 3, 4].contains(step)) || (!hundred && step == 6)) }

    var sentenceBlindCount: Int {
        guard let current else { return 0 }
        return progress.drillLaps["blind:\(current.id)"] ?? 0
    }
    var currentDrillCount: Int {
        guard let current else { return 0 }
        return progress.drillLaps[current.id] ?? 0
    }
    var effectiveDrillTarget: Int {
        TrainingPolicy.drillTargetOptions.contains(drillTargetSetting) ? drillTargetSetting : TrainingPolicy.drillTarget
    }
    var followCountdownTotal: Int {
        guard let current else { return 5 }
        let seconds = Int(ceil(Double(max(0, current.endMs - current.startMs)) / 1000.0))
        return max(3, min(10, seconds))
    }
    var speedLabel: String {
        if audio.speed == 1.0 { return "1.0×" }
        if audio.speed == 0.5 { return "0.5×" }
        if audio.speed == 1.1 { return "1.1×" }
        return String(format: "%.2g×", audio.speed)
    }
    var isFullUnitTimeline: Bool { (fullUnit && !loopSentence && !manualSentencePlayback) || current == nil }
    var activeRangeStart: Double {
        if isFullUnitTimeline { return unitStart }
        return current.map { Double($0.startMs) / 1000 } ?? unitStart
    }
    var activeRangeEnd: Double {
        if isFullUnitTimeline { return unitEnd ?? unitStart }
        return current.map { Double($0.endMs) / 1000 } ?? (unitEnd ?? unitStart)
    }
    var audioCoreState: AudioCoreState {
        if recorder.isEvaluating { return .analyzing }
        if recorder.isRecording { return .recording }
        if audio.playing && loopActive { return .looping }
        if isPlaying { return .playing }
        if isPaused { return .paused }
        if !hundred && target > 0 && progress.sevenLaps >= target { return .completed }
        if hundred && step == 4 && progress.blindRounds >= TrainingPolicy.blindTarget { return .completed }
        return .idle
    }
    var playControlLabel: String {
        if isPlaying { return "暂停播放" }
        if isPaused { return "继续播放" }
        return fullUnit || current == nil ? "播放完整学习单元" : "播放本句"
    }
    var stageCompletionLabel: String {
        if !hundred && step == 6 { return "完成本轮七步跟读" }
        if hundred && step == 3 { return sentencePassReady ? "手动确认本次复诵" : "完成本阶段，进入 97 遍" }
        return "完成本阶段，进入下一步"
    }
    var totalSessionSeconds: Int {
        let running = activeSessionStart.map { Int(Date().timeIntervalSince($0)) } ?? 0
        return accumulatedSessionSeconds + max(0, running)
    }

    func defaultSubtitles(for track: LearningTrack, step: Int) -> SubtitleOptions {
        if track == .seven { return (step == 2 || step == 3 || step == 5 || step == 6) ? .both : [] }
        switch step {
        case 1: return [.chinese]
        case 2: return [.english]
        case 3: return .both
        default: return []
        }
    }

    // MARK: - Lifecycle

    func attach(store: LibraryStore, saved: SavedExpressionStore) {
        self.store = store
        self.saved = saved
        if loaded {
            if audio.player.currentItem == nil, let url = store.localURL(for: material) {
                audio.load(url)
            }
            return
        }
        loaded = true
        progress = textOnly ? LocalProgress(track: initialTrack) : store.progress[store.progressKey(material, scope: scope)] ?? LocalProgress(track: initialTrack)
        progress.step = min(max(0, progress.step), progress.track.names.count - 1)
        progress.sentence = min(max(0, progress.sentence), max(0, sentences.count - 1))
        if progress.track == .seven {
            progress.sevenLaps = min(max(0, progress.sevenLaps), TrainingPolicy.sevenTarget(step: progress.step))
        }
        subtitleOptions = defaultSubtitles(for: progress.track, step: progress.step)
        let savedSpeed = UserDefaults.standard.double(forKey: "settings.defaultSpeed")
        if PlayerModel.speeds.contains(savedSpeed) {
            audio.setSpeed(savedSpeed)
        }
        audio.load(store.localURL(for: material))
        updateNowPlaying()
    }

    func handleDisappear() {
        recordPressActive = false
        stopABCompare()
        cancelSOEEvaluation(silent: true)
        youdaoTask?.cancel()
        persistTask?.cancel(); persistTask = nil
        metadataSyncTask?.cancel(); metadataSyncTask = nil
        flushSessionTime()
        recorder.stop()
        recorder.stopPlayback()
        stopAndClear()
        persist()
        liveActivity.end()
        audio.clearNowPlaying()
    }

    func handleScenePhase(_ phase: ScenePhase) {
        if phase != .active {
            recordPressActive = false
            stopABCompare()
            flushSessionTime()
            if recorder.isRecording { _ = recorder.stop() }
            recorder.stopPlayback()
            if audio.playing {
                audio.pause(); updateLiveActivity(); persist()
            } else if !audio.paused {
                stopAndClear(); persist()
            } else {
                persist()
            }
        }
    }

    func flushSessionTime() {
        guard let start = activeSessionStart else { return }
        activeSessionStart = nil
        let delta = Int(Date().timeIntervalSince(start))
        if delta > 0 {
            accumulatedSessionSeconds += delta
            if !textOnly { store?.recordPractice(seconds: delta) }
        }
    }

    func updateNowPlaying() {
        guard loaded else { return }
        let duration = max(0, (unitEnd ?? 0) - unitStart)
        let line = current?.text ?? "无逐句字幕"
        audio.configureNowPlaying(title: material.title, subtitle: "\(track.title) · \(track.names[step]) · \(line)", duration: duration)
        updateLiveActivity()
    }

    func updateLiveActivity() {
        guard loaded, canTrain else { liveActivity.end(); return }
        let state = ShadowingActivityAttributes.ContentState(
            stepTitle: "\(track.title) · 第 \(step + 1) 步 · \(track.names[step])",
            sentenceText: current?.text ?? "",
            translation: current?.translation,
            sentenceIndex: min(max(index + 1, 1), max(sentences.count, 1)),
            sentenceTotal: max(sentences.count, 1),
            isPlaying: audio.playing,
            isRecording: recorder.isRecording,
            progress: Double(index + 1) / Double(max(sentences.count, 1)),
            updatedAt: Date()
        )
        liveActivity.update(courseTitle: material.title, trackTitle: track.title, state: state)
    }

    func scheduleMetadataSync() {
        metadataSyncTask?.cancel()
        metadataSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, !Task.isCancelled else { return }
            self.metadataSyncTask = nil
            self.updateNowPlaying()
        }
    }

    func schedulePersist() {
        guard loaded, !textOnly else { return }
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            self.persistTask = nil
            self.persist()
        }
    }

    func persist() {
        persistTask?.cancel()
        persistTask = nil
        guard loaded, !textOnly else { return }
        progress.lastPosition = audio.clock.position
        progress.updatedAt = Date()
        store?.saveProgress(progress, material: material, scope: scope)
    }

    // MARK: - Playback & Interactive Seek

    func stopAndClear() {
        recordPressActive = false
        stopABCompare()
        cancelFollowCountdown()
        playbackArmed = false; loopSentence = false
        audio.stop(); audio.completed = false
        fullPassReady = false; sentencePassReady = false
        updateLiveActivity()
    }

    func seekInteractive(to seconds: Double) {
        guard hasMedia, preview == nil, !isRecordingBusy else { return }
        if audio.player.currentItem == nil, let url = store?.localURL(for: material) {
            audio.load(url)
        }
        if !audio.playing && !audio.paused {
            // Start playing from the scrubbed point inside active range
            playbackArmed = true
            let end = isFullUnitTimeline ? unitEnd : current.map { Double($0.endMs) / 1000 }
            audio.play(from: seconds, to: end, full: isFullUnitTimeline, loop: loopSentence)
        } else {
            audio.seek(to: seconds)
        }
        updateLiveActivity()
    }

    func replay() { guard !playDisabled else { return }; play() }

    func togglePlay() {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        if audio.playing { audio.pause(); Haptics.selection(); updateLiveActivity() }
        else if isPaused { audio.resume(); Haptics.selection(); updateLiveActivity() }
        else if isPlaying { stopAndClear() }
        else { play() }
    }

    func play(seamless: Bool = false) {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        guard hasMedia, preview == nil, !holdChinese else {
            message = !hasMedia ? "本机媒体不可用，请返回课程详情完成下载。" : "当前处于预览或等待字幕状态，不能播放。"
            return
        }
        if audio.player.currentItem == nil, let url = store?.localURL(for: material) {
            audio.load(url)
        }
        if !hundred && step == 5 && hardSentences.isEmpty { message = "请先标记一个难句。"; return }
        if !hundred && step == 5 && !hardSentences.contains(index), let first = hardSentences.sorted().first {
            progress.sentence = first; reveal = false; earlyChinese = false
        }
        if seamless {
            recordPressActive = false
            stopABCompare()
            cancelFollowCountdown()
            fullPassReady = false; sentencePassReady = false
        } else {
            stopAndClear()
        }
        interruptionNotice = nil; playbackArmed = true
        if hundred && step == 3 && currentDrillCount < effectiveDrillTarget { drillNotice = nil }
        if (fullUnit && !manualSentencePlayback) || current == nil {
            loopSentence = false
            audio.play(from: unitStart, to: unitEnd, full: true, loop: false)
        } else if let current {
            let shouldLoop = postureMode && !fullUnit && !(hundred && step == 3)
            loopSentence = shouldLoop
            audio.play(from: Double(current.startMs) / 1000, to: Double(current.endMs) / 1000, full: false, loop: shouldLoop)
        }
        if seamless {
            scheduleMetadataSync()
        } else {
            updateLiveActivity()
        }
    }

    func startLoop() {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        guard hasMedia, preview == nil, !holdChinese, canTrain, current != nil else { return }
        if hundred && step == 3 { play(); return }
        stopAndClear(); interruptionNotice = nil
        if !postureMode { subtitleOptions = .both }
        playbackArmed = true; loopSentence = true
        if let current {
            audio.play(from: Double(current.startMs) / 1000, to: Double(current.endMs) / 1000, full: false, loop: true)
        }
        updateLiveActivity(); Haptics.selection()
    }

    func toggleSentenceLoop() {
        if loopSentence { stopAndClear(); persist() } else { startLoop() }
    }

    func toggleFullUnit() {
        if isFullUnitActive { stopAndClear(); persist() }
        else { manualSentencePlayback = false; stopAndClear(); play() }
        Haptics.selection()
    }

    func toggleSubtitle(_ option: SubtitleOptions) {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        if postureMode {
            postureMode = false
            if audio.playing && !audio.completedFullPass && audio.isLooping { audio.setLoop(false) }
            loopSentence = false
        }
        if subtitleOptions.contains(option) { subtitleOptions.remove(option) }
        else { subtitleOptions.insert(option) }
        Haptics.selection()
    }

    func togglePosture() {
        guard hasMedia, preview == nil, !isRecordingBusy else { return }
        postureMode.toggle()
        if postureMode {
            reveal = false; audio.setSpeed(0.75)
            if fullUnit || (hundred && step == 3) {
                loopSentence = false
                if audio.playing && !audio.completedFullPass { audio.setLoop(false) }
            } else {
                loopSentence = true
                if audio.playing && !audio.completedFullPass { audio.setLoop(true) }
            }
        } else {
            loopSentence = false
            if audio.playing && !audio.completedFullPass { audio.setLoop(false) }
        }
        Haptics.selection()
    }

    func selectSpeed(_ value: Double) {
        audio.setSpeed(value)
        if postureMode { postureMode = false }
        Haptics.selection()
    }

    // MARK: - Stage, Section, Drill Target & Sentences

    func updateDrillTarget(_ value: Int) {
        guard TrainingPolicy.drillTargetOptions.contains(value), value != effectiveDrillTarget else { return }
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        stopAndClear()
        drillNotice = nil
        if value < effectiveDrillTarget {
            let keys = progress.drillLaps.keys.filter { !$0.hasPrefix("blind") }
            for key in keys { progress.drillLaps[key] = min(progress.drillLaps[key] ?? 0, value) }
        }
        drillTargetSetting = value
        UserDefaults.standard.set(value, forKey: "settings.drillTarget")
        sentencePassReady = false
        persist(); updateLiveActivity(); Haptics.selection()
    }

    func selectBlindSection(_ sectionId: String?) {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        guard selectedBlindSectionId != sectionId else { return }
        stopAndClear()
        selectedBlindSectionId = sectionId
        manualSentencePlayback = false
        if let sectionId, let sec = blindSections.first(where: { $0.id == sectionId }),
           let firstSentence = sec.sentences.first,
           let idx = sentences.firstIndex(where: { $0.id == firstSentence.id }) {
            progress.sentence = idx
        } else if sectionId == nil {
            progress.sentence = 0
        }
        persist(); updateNowPlaying(); Haptics.selection()
    }

    func resetCurrentStageProgress() {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        stopAndClear()
        reveal = false; earlyChinese = false; selectedWords = []; interruptionNotice = nil; hardSentences = []
        drillNotice = nil; selectedBlindSectionId = nil; progress.sentence = 0
        if hundred {
            if step == 3 { progress.drillLaps = progress.drillLaps.filter { $0.key.hasPrefix("blind") } }
            else if step == 4 { progress.blindRounds = 0; progress.drillLaps = progress.drillLaps.filter { !$0.key.hasPrefix("blind") } }
        } else {
            progress.sevenLaps = 0
        }
        fullPassReady = false; sentencePassReady = false; completionTitle = ""
        persist(); Haptics.selection(); message = "已重置当前学习阶段。"
    }

    func resetStage() {
        stopAndClear(); reveal = false; earlyChinese = false; progress.sevenLaps = 0
        selectedWords = []; manualSentencePlayback = false
        selectedBlindSectionId = nil; drillNotice = nil
        subtitleOptions = defaultSubtitles(for: track, step: step)
    }

    func openStages() {
        stopAndClear(); draftTrack = track; draftStep = step; sheet = .stages
    }

    func previewStep(_ tappedStep: Int) {
        guard tappedStep != step else { return }
        stopAndClear()
        draftTrack = track; draftStep = tappedStep
        preview = StagePreview(track: track, step: tappedStep)
        reveal = false; earlyChinese = false
        subtitleOptions = defaultSubtitles(for: track, step: tappedStep)
    }

    func cancelPreview() {
        preview = nil; reveal = false; earlyChinese = false
        subtitleOptions = defaultSubtitles(for: progress.track, step: progress.step)
    }

    func activatePreview() {
        guard let preview, !textOnly else { return }
        progress.track = preview.track; progress.step = preview.step
        self.preview = nil; resetStage()
        if progress.track == .hundred && progress.step == 3 { progress.drillLaps = [:] }
        if progress.track == .hundred && progress.step == 4 { progress.blindRounds = 0 }
        if progress.track == .seven && progress.step == 5, let first = hardSentences.sorted().first { progress.sentence = first }
        persist(); updateNowPlaying()
    }

    func navigateStep(_ delta: Int) {
        guard !isRecordingBusy else { message = "请先结束录音与评分，再切换阶段。"; return }
        if preview != nil || textOnly {
            let base = preview?.step ?? step
            let targetStep = min(max(base + delta, 0), track.names.count - 1)
            guard targetStep != base else { return }
            stopAndClear()
            preview = StagePreview(track: track, step: targetStep)
            reveal = false; earlyChinese = false; manualSentencePlayback = false
            subtitleOptions = defaultSubtitles(for: preview?.track ?? progress.track, step: targetStep)
            Haptics.selection(); return
        }
        let targetStep = min(max(progress.step + delta, 0), track.names.count - 1)
        guard targetStep != progress.step else { return }
        stopAndClear(); progress.step = targetStep; resetStage(); manualSentencePlayback = false
        persist(); updateNowPlaying(); Haptics.selection()
    }

    func changeSentence(_ delta: Int) {
        guard !isRecordingBusy else { message = "请先结束录音与评分，再切换句子。"; return }
        guard preview == nil, !allowedSentenceIndices.isEmpty else { return }
        let values = allowedSentenceIndices
        let position = values.firstIndex(of: index) ?? (delta > 0 ? -1 : 0)
        let next = values[(position + delta + values.count) % values.count]
        guard next != progress.sentence || values.count == 1 else { return }
        progress.sentence = next
        drillNotice = nil
        reveal = false; earlyChinese = false
        if !selectedWords.isEmpty { selectedWords = [] }
        interruptionNotice = nil
        manualSentencePlayback = fullUnit
        Haptics.selection()
        if canTrain && hasMedia && !holdChinese {
            play(seamless: true)
        } else {
            stopAndClear()
            if let current { audio.clock.position = Double(current.startMs) / 1000 }
            scheduleMetadataSync()
        }
        schedulePersist()
    }

    func triggerStageCompletion() {
        if hundred && step == 3 && sentencePassReady { confirmDrill() } else { advance() }
    }

    private func followPosition(_ value: Double) {
        guard preview == nil, playbackArmed, audio.playing, !audio.paused, !loopSentence, fullUnit,
              !(hundred && step == 3),
              let found = allowedSentenceIndices.last(where: { Double(sentences[$0].startMs) / 1000 <= value }), found != progress.sentence else { return }
        progress.sentence = found; reveal = false; earlyChinese = false
        scheduleMetadataSync()
    }

    private func cancelFollowCountdown() {
        followCountdownTask?.cancel(); followCountdownTask = nil; followCountdown = nil
    }

    private func startFollowCountdown() {
        guard hundred, step == 3, canTrain, current != nil, currentDrillCount < effectiveDrillTarget else { return }
        cancelFollowCountdown()
        let total = followCountdownTotal
        followCountdown = total
        followCountdownTask = Task { @MainActor in
            for remaining in stride(from: total - 1, through: 0, by: -1) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { followCountdown = nil; return }
                followCountdown = remaining > 0 ? remaining : nil
            }
            guard !Task.isCancelled else { return }
            followCountdownTask = nil; followCountdown = nil
            if canTrain, hundred, step == 3, sentencePassReady { confirmDrill() }
        }
    }

    private func acceptPlaybackCompletion() {
        guard playbackArmed else { return }
        playbackArmed = false; loopSentence = false
        guard canTrain else { fullPassReady = false; sentencePassReady = false; return }
        fullPassReady = audio.completedFullPass
        sentencePassReady = !audio.completedFullPass
        store?.recordPractice(sentences: audio.completedFullPass ? max(1, sentences.count) : 1)
        if TrainingPolicy.creditSevenLap(track: progress.track, step: progress.step, completedFullPass: audio.completedFullPass) {
            progress.sevenLaps = min(TrainingPolicy.sevenTarget(step: progress.step), progress.sevenLaps + 1)
            persist()
            if progress.sevenLaps >= target { Haptics.success() } else { Haptics.lap() }
        }
        if hundred && step == 4 && audio.completedFullPass {
            let before = progress.blindRounds
            progress.blindRounds = min(TrainingPolicy.blindTarget, before + 1)
            if let sec = activeBlindSection {
                let secKey = "blind_sec:\(sec.id)"
                progress.drillLaps[secKey] = min(TrainingPolicy.blindTarget, (progress.drillLaps[secKey] ?? 0) + 1)
            }
            persist()
            if progress.blindRounds >= TrainingPolicy.blindTarget && before < TrainingPolicy.blindTarget {
                completionTitle = "100LS · 97 遍盲跟完成"
                store?.recordPractice(completedMaterialId: material.id)
                Haptics.success(); sheet = .completion
            } else { Haptics.lap() }
        }
        if hundred && step == 3 && canTrain && sentencePassReady {
            if currentDrillCount < effectiveDrillTarget {
                startFollowCountdown()
            } else {
                sentencePassReady = false
                drillNotice = "单遍重听完成（本句已满 \(currentDrillCount) / \(effectiveDrillTarget) 遍）"
                Haptics.lap()
            }
        }
    }

    private func handleLoopCompletion() {
        guard canTrain, hundred, step == 4, loopSentence, let current else { return }
        let key = "blind:\(current.id)"
        progress.drillLaps[key] = min(TrainingPolicy.blindTarget, (progress.drillLaps[key] ?? 0) + 1)
        let before = progress.blindRounds
        progress.blindRounds = min(TrainingPolicy.blindTarget, before + 1)
        store?.recordPractice(sentences: 1); persist()
        if progress.blindRounds >= TrainingPolicy.blindTarget && before < TrainingPolicy.blindTarget {
            completionTitle = "100LS · 97 遍盲跟完成"
            store?.recordPractice(completedMaterialId: material.id)
            Haptics.success(); sheet = .completion
        } else { Haptics.lap() }
    }

    private func confirmDrill() {
        guard canTrain, hundred, step == 3, sentencePassReady, let current else { return }
        let before = progress.drillLaps[current.id] ?? 0
        let after = min(effectiveDrillTarget, before + 1)
        progress.drillLaps[current.id] = after
        sentencePassReady = false
        store?.recordPractice(sentences: 1); persist(); updateLiveActivity()
        if after >= effectiveDrillTarget {
            cancelFollowCountdown()
            drillNotice = "本句已完成 \(after) / \(effectiveDrillTarget) 遍 · 再点播放仅单遍重听"
            Haptics.success()
        } else {
            Haptics.lap(); play()
        }
    }

    private func advance() {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        guard canTrain else { message = "预览、无媒体或无字幕不会推进训练阶段。"; return }
        guard !audio.playing, !playbackArmed else { message = "请先完整播放本遍；停止不会计入完成。"; return }
        if !hundred && target > 0 && progress.sevenLaps < target { message = "本阶段还差 \(target - progress.sevenLaps) 遍。"; return }
        if hundred {
            if TrainingPolicy.hundredRequiresFullPass(step: step) && !fullPassReady { message = "需要完整学习单元实际播放结束。"; return }
            if step == 3 && sentences.contains(where: { (progress.drillLaps[$0.id] ?? 0) < effectiveDrillTarget }) {
                message = "每句需完成 \(effectiveDrillTarget) 次听说。"; return
            }
        }
        if !hundred && step == 6 {
            completionTitle = "七步跟读 · 本轮完成"
            store?.recordPractice(completedMaterialId: material.id)
            persist(); Haptics.success(); sheet = .completion; return
        }
        let finishedName = track.names[progress.step]
        progress.step += 1; resetStage()
        if !hundred && progress.step == 5, let first = hardSentences.sorted().first { progress.sentence = first }
        persist(); updateNowPlaying()
        stageSummaryTitle = "\(finishedName) · 完成"
        stageSummaryDetail = "下一阶段：第 \(progress.step + 1) 步 · \(track.names[progress.step])"
        Haptics.success(); sheet = .stageComplete
    }
}
