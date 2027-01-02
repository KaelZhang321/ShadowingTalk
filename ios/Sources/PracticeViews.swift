import AVFoundation
import Combine
import SwiftUI

private enum PracticeSheet: String, Identifiable {
    case stages, words, glossary, stageComplete, completion, rules, soe
    var id: String { rawValue }
}

private struct SubtitleOptions: OptionSet {
    let rawValue: Int
    static let english = SubtitleOptions(rawValue: 1 << 0)
    static let chinese = SubtitleOptions(rawValue: 1 << 1)
    static let both: SubtitleOptions = [.english, .chinese]
}
private struct StagePreview {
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

struct PracticeView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var saved: SavedExpressionStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var lapNumberSize: CGFloat = 44
    @AppStorage("settings.drillTarget") private var drillTargetSetting = 10
    let material: Material
    let section: Material.Section?
    let initialTrack: LearningTrack
    @StateObject private var audio = PlayerModel()
    @StateObject private var wordSpeaker = WordSpeaker()
    @StateObject private var recorder = SOERecorder()
    @State private var progress = LocalProgress()
    @State private var loaded = false
    @State private var sheet: PracticeSheet?
    @State private var draftTrack: LearningTrack = .seven
    @State private var draftStep = 0
    @State private var preview: StagePreview?
    @State private var reveal = false
    @State private var earlyChinese = false
    @State private var fullPassReady = false
    @State private var sentencePassReady = false
    @State private var playbackArmed = false
    @State private var exit = false
    @State private var confirmResetStage = false
    @State private var message: String?
    @State private var selectedWords: [Int] = []
    @State private var phraseMode = false
    @State private var hardSentences: Set<Int> = []
    @State private var completionTitle = ""
    @State private var collectionFeedback: String?
    @State private var loopSentence = false
    @State private var postureMode = false
    @State private var glossaryWord = ""
    @State private var glossaryHints: [Material.PronunciationChange] = []
    @State private var youdaoDetail: YoudaoWordDetail?
    @State private var youdaoLoading = false
    @State private var youdaoError: String?
    @State private var youdaoLookupToken = 0
    @State private var showAnnotations = true
    @State private var showAllSenses = false
    @State private var stageSummaryTitle = ""
    @State private var stageSummaryDetail = ""
    @State private var interruptionNotice: String?
    @State private var manualSentencePlayback = false
    @State private var subtitleOptions: SubtitleOptions = []
    @State private var latestEvaluation: SOEEvaluation?
    @State private var latestRecordingURL: URL?
    @State private var recordingRefText = ""
    @State private var recordPressActive = false
    @State private var followCountdown: Int?
    @State private var followCountdownTask: Task<Void, Never>?
    @State private var latestRecordingStart: Double = 0
    @State private var latestRecordingEnd: Double = 0
    @StateObject private var liveActivity = PracticeLiveActivity()

    private var sentences: [Material.Sentence] { section?.sentences ?? material.sentences }
    private var scope: String { section?.id ?? "__full__" }
    private var textOnly: Bool { material.isDemo || material.media == nil }
    private var hasMedia: Bool { !textOnly && store.localURL(for: material) != nil }
    private var track: LearningTrack { preview?.track ?? progress.track }
    private var step: Int { min(max(0, preview?.step ?? progress.step), track.names.count - 1) }
    private var index: Int { min(max(0, progress.sentence), max(0, sentences.count - 1)) }
    private var current: Material.Sentence? { sentences.isEmpty ? nil : sentences[index] }
    private var hundred: Bool { track == .hundred }
    private var fullUnit: Bool { track == .seven ? TrainingPolicy.sevenAutomatic(track: track, step: step) : TrainingPolicy.hundredRequiresFullPass(step: step) }
    private var subtitleVisible: Bool { TrainingPolicy.subtitleVisible(track: track, step: step, reveal: reveal) }
    private var effectiveSubtitleVisible: Bool { subtitleVisible && !postureMode }
    private var englishAllowed: Bool { TrainingPolicy.englishAllowed(track: track, step: step, reveal: reveal) }
    private var missingChinese: Bool { sentences.contains { ($0.translation ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    private var holdChinese: Bool { hundred && step == 1 && missingChinese && !earlyChinese }
    private var target: Int { TrainingPolicy.sevenTarget(step: step) }
    private var totalStart: Double {
        (sentences.first ?? section?.sentences.first).map { Double($0.startMs) / 1000 } ?? 0
    }
    private var totalEnd: Double? {
        (sentences.last ?? section?.sentences.last).map { Double($0.endMs) / 1000 }
    }
    private var canTrain: Bool { hasMedia && !sentences.isEmpty && preview == nil && !textOnly }
    private var allowedSentenceIndices: [Int] { !hundred && step == 5 ? hardSentences.sorted() : Array(sentences.indices) }
    private var isPlaying: Bool { audio.playing || (playbackArmed && !audio.paused) }
    private var isPaused: Bool { audio.paused && playbackArmed }
    private var canStopPlayback: Bool { audio.playing || audio.paused || playbackArmed || followCountdown != nil }
    private var isFullUnitActive: Bool { !manualSentencePlayback && (audio.playing || audio.paused || playbackArmed) }
    private var playDisabled: Bool { !hasMedia || (holdChinese && !audio.playing && !playbackArmed) || preview != nil }
    private var playControlLabel: String {
        if isPlaying { return "暂停播放" }
        if isPaused { return "继续播放" }
        return fullUnit || current == nil ? "播放完整学习单元" : "播放本句"
    }
    private var loopActive: Bool { loopSentence || (postureMode && !fullUnit) }
    private var showEnglishSubtitle: Bool { !postureMode && subtitleOptions.contains(.english) }
    private var showChineseSubtitle: Bool { !postureMode && subtitleOptions.contains(.chinese) }
    private var isRecordingBusy: Bool { recorder.isRecording || recorder.isEvaluating }
    private var canRecord: Bool { canTrain && current != nil && ((hundred && [2, 3, 4].contains(step)) || (!hundred && step == 6)) }
    private var sentenceBlindCount: Int {
        guard let current else { return 0 }
        return progress.drillLaps["blind:\(current.id)"] ?? 0
    }
    private func defaultSubtitles(for track: LearningTrack, step: Int) -> SubtitleOptions {
        if track == .seven {
            return (step == 2 || step == 3 || step == 5 || step == 6) ? .both : []
        }
        switch step {
        case 1: return [.chinese]
        case 2: return [.english]
        case 3: return .both
        default: return []
        }
    }
    private var effectiveDrillTarget: Int {
        TrainingPolicy.drillTargetOptions.contains(drillTargetSetting) ? drillTargetSetting : TrainingPolicy.drillTarget
    }
    private var speedLabel: String {
        if audio.speed == 1.0 { return "1.0×" }
        if audio.speed == 0.75 { return "0.75×" }
        return "1.25×"
    }
    private var stageMetricValue: Int {
        if hundred {
            if step == 3 { return progress.drillLaps[current?.id ?? ""] ?? 0 }
            if step == 4 { return loopSentence ? sentenceBlindCount : progress.blindRounds }
            return step + 1
        }
        if target > 0 { return min(progress.sevenLaps, target) }
        return step + 1
    }
    private var stageMetricUnit: String {
        if hundred {
            if step == 3 { return "/ \(effectiveDrillTarget) 遍" }
            if step == 4 { return "/ \(TrainingPolicy.blindTarget) 遍" }
            return "/ \(track.names.count) 步"
        }
        if target > 0 { return "/ \(target) 遍" }
        return "/ \(track.names.count) 步"
    }
    private var dockHint: String {
        if recorder.isRecording { return "录音中 \(clock(recorder.elapsed)) · 松开结束并评分" }
        if recorder.isEvaluating { return "正在请求腾讯云 SOE 评分…" }
        if let remaining = followCountdown { return "跟读倒计时 \(remaining) 秒 · 完成后自动确认并重播" }
        if preview != nil { return "阶段预览 · 不计完成" }
        if textOnly { return "文本与阶段预览" }
        if isPaused { return "已暂停 · 点播放继续，或点停止结束" }
        if holdChinese && !isPlaying { return "请等待中文字幕，或明确选择提前听声音。" }
        if !hasMedia { return "本机媒体不可用，请返回课程详情完成下载。" }
        if audio.playing && manualSentencePlayback { return "当前句试听中 · 点「完整单元」可恢复整段播放" }
        if audio.playing && loopActive {
            if hundred && step == 4 { return "单句循环中 · 每完成一遍自动计入 97 遍" }
            return "单句循环中 · 点暂停或停止（不计入完成遍数）"
        }
        if isPlaying { return "正在播放本遍 · 暂停或停止不计遍数" }
        if fullUnit && manualSentencePlayback { return "当前句试听 · 点「完整单元」恢复整段播放" }
        if !hundred && target > 0 && progress.sevenLaps < target { return "本阶段还差 \(target - progress.sevenLaps) 遍。" }
        if !hundred && step == 6 { return "按住麦克风说话，松开自动评分。" }
        if hundred && step == 3 {
            return sentencePassReady ? "准备跟读…" : "本句听说 \(progress.drillLaps[current?.id ?? ""] ?? 0) / \(effectiveDrillTarget) 遍"
        }
        if hundred && step == 4 {
            if progress.blindRounds >= TrainingPolicy.blindTarget { return "97 遍已完成。" }
            return "完整盲跟 \(progress.blindRounds) / \(TrainingPolicy.blindTarget) 遍 · 当前句 \(sentenceBlindCount) / 97"
        }
        if current == nil { return "无逐句字幕" }
        return fullUnit ? "完整学习单元 · 第 \(index + 1) / \(sentences.count) 句" : "当前句 · 第 \(index + 1) / \(sentences.count) 句"
    }

    var body: some View {
        PageScroll(spacing: 18) {
            topBlock
            focusStage
            chipsRow
            sentenceArea
            if let interruptionNotice {
                Notice(text: interruptionNotice)
            }
            contextControls
            footerGroup
        }
        .background(Brand.paper).foregroundStyle(Brand.ink)
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom) { controlDock }
        .sheet(item: $sheet) { item in sheetContent(item) }
        .confirmationDialog("先在这里停一下？", isPresented: $exit) {
            Button("保存本机位置并退出") { stopAndClear(); persist(); dismiss() }
            Button("继续练习", role: .cancel) {}
        } message: { Text("保存本机阶段与句子位置，不恢复秒级断点；未完成的整遍不会计数。") }
        .confirmationDialog("重置当前学习阶段？", isPresented: $confirmResetStage) {
            Button("重置当前阶段", role: .destructive) { resetCurrentStageProgress() }
            Button("取消", role: .cancel) {}
        } message: { Text("清除本阶段的本机进度与计数，不影响其他阶段与已下载课程。") }
        .alert("学习提示", isPresented: Binding(get: { message != nil || audio.error != nil }, set: { if !$0 { message = nil; audio.error = nil } })) {
            Button("好", role: .cancel) { message = nil; audio.error = nil }
        } message: { Text(message ?? audio.error ?? "") }
        .onAppear {
            OrientationLock.apply(.allButUpsideDown)
            loadSession()
            updateNowPlaying()
        }
        .onDisappear {
            OrientationLock.apply(.portrait)
            recorder.stop()
            recorder.stopPlayback()
            stopAndClear()
            persist()
            liveActivity.end()
            audio.clearNowPlaying()
        }
        .onChange(of: scenePhase) { _, value in
            if value != .active {
                if recorder.isRecording { _ = recorder.stop() }
                recorder.stopPlayback()
                if audio.playing {
                    audio.pause()
                    updateLiveActivity()
                    persist()
                } else if !audio.paused {
                    stopAndClear(); persist()
                } else {
                    persist()
                }
            }
        }
        .onChange(of: audio.position) { _, value in followPosition(value) }
        .onChange(of: audio.completed) { _, completed in if completed { acceptPlaybackCompletion() } }
        .onChange(of: audio.error) { _, value in
            if value != nil {
                playbackArmed = false; fullPassReady = false; sentencePassReady = false
                Haptics.warning()
            }
        }
        .onChange(of: audio.interruptions) { _, _ in
            if audio.paused {
                interruptionNotice = "通话或耳机断开，已暂停在当前进度；点播放可继续。"
            } else {
                stopAndClear()
                interruptionNotice = "通话或耳机断开，已停止；本遍不计完成。"
            }
            updateLiveActivity()
            persist()
            Haptics.warning()
        }
        .onChange(of: step) { _, _ in updateNowPlaying() }
        .onChange(of: audio.loopCompletions) { _, value in if value > 0 { handleLoopCompletion() } }
        .onChange(of: recorder.didAutoStop) { _, value in if value { finishRecordingAndEvaluate() } }
        .onChange(of: track) { _, _ in updateNowPlaying() }
        .onChange(of: progress.sentence) { _, _ in updateNowPlaying() }
        .onReceive(NotificationCenter.default.publisher(for: .playerRemotePlay)) { _ in
            if isPaused {
                audio.resume()
                updateLiveActivity()
            } else if !isPlaying {
                play()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .playerRemotePause)) { _ in
            if audio.playing {
                audio.pause()
                updateLiveActivity()
                persist()
            } else if isPlaying {
                stopAndClear(); persist()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .playerRemoteNext)) { _ in changeSentence(1) }
        .onReceive(NotificationCenter.default.publisher(for: .playerRemotePrevious)) { _ in changeSentence(-1) }
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: step)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: index)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: subtitleOptions)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: showEnglishSubtitle)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: showChineseSubtitle)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: loopSentence)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: recorder.isRecording)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: audio.playing)
        .task(id: youdaoLookupToken) { if sheet == .glossary { await loadYoudao() } }
        .transaction { if reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
    }

    private var hideStageHeader: Bool { hundred && step == 2 && preview == nil }
    private var topBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            topBar
            progressDots
            if preview != nil { previewBanner }
            if !hideStageHeader { stageHeader }
        }
    }
    private var topBar: some View {
        HStack(spacing: 10) {
            Button { stopAndClear(); persist(); dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Brand.surface))
                    .overlay(Circle().stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(PressScaleButtonStyle())
            .accessibilityLabel("退出")
            Spacer(minLength: 6)
            VStack(spacing: 2) {
                Text(track.title).font(.caption2.weight(.bold)).tracking(1.2).foregroundStyle(track.color)
                Text("第 \(step + 1) 步 · \(track.names[step])").font(.footnote.weight(.semibold)).foregroundStyle(Brand.ink)
            }
            Spacer(minLength: 6)
            Menu {
                Button { sheet = .rules } label: { Label("训练规则", systemImage: "doc.text") }
                Button { openStages() } label: { Label("切换阶段", systemImage: "list.bullet") }
                Divider()
                Button(role: .destructive) { confirmResetStage = true } label: {
                    Label("重置当前阶段", systemImage: "arrow.counterclockwise")
                }
                .disabled(preview != nil || textOnly)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Brand.surface))
                    .overlay(Circle().stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("更多：训练规则与阶段")
        }
    }
    private var progressDots: some View {
        HStack(spacing: 4) {
            ForEach(track.names.indices, id: \.self) { value in
                Capsule().fill(value <= step ? track.color : Brand.line.opacity(0.65)).frame(height: 4)
                    .shadow(color: value == step ? track.color.opacity(0.35) : .clear, radius: 4, y: 1)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(step + 1) 步，共 \(track.names.count) 步")
    }
    private var stageHeader: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(textOnly ? "文本与阶段预览" : preview != nil ? "阶段预览 · 不计完成" : "FOCUS ON THIS MOMENT")
                .font(.caption2.weight(.bold)).tracking(2).foregroundStyle(track.color)
            Text(track.names[step]).courseTitle()
            Text(track.hints[step]).listSub().foregroundStyle(Brand.muted).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var previewBanner: some View {
        PaperCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("预览：\(track.title) · \(track.names[step])").listTitle()
                Text("尚未修改本机阶段，不允许播放、推进或计数。").listSub().foregroundStyle(Brand.muted)
                if !textOnly {
                    Button("从此阶段开始") { activatePreview() }.buttonStyle(PrimaryButtonStyle())
                }
                Button("取消预览") { preview = nil; reveal = false; earlyChinese = false; subtitleOptions = defaultSubtitles(for: progress.track, step: progress.step) }
                    .buttonStyle(SecondaryButtonStyle())
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var playbackFraction: Double {
        let start = totalStart
        guard let end = totalEnd, end > start else { return 0 }
        return min(1, max(0, (audio.position - start) / (end - start)))
    }
    private var focusStage: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: AppMetrics.radiusStage).fill(Brand.stage)
            RadialGradient(colors: [track.color.opacity(0.32), .clear], center: .topTrailing, startRadius: 0, endRadius: 240)
                .clipShape(RoundedRectangle(cornerRadius: AppMetrics.radiusStage))
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text((fullUnit && !loopSentence) || sentences.isEmpty ? "完整学习单元" : "当前句")
                        .font(.caption2.weight(.bold)).tracking(0.8).foregroundStyle(Brand.stageText)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.white.opacity(0.09), in: Capsule())
                    Spacer(minLength: 8)
                    Text(sentences.isEmpty ? "无字幕媒体" : "第 \(index + 1) / \(sentences.count) 句")
                        .font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(Brand.stageSecondary)
                        .contentTransition(.numericText())
                }
                HStack(alignment: .center, spacing: 16) {
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text("\(stageMetricValue)")
                            .font(.system(size: min(lapNumberSize, 48), weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Brand.stageText)
                            .contentTransition(.numericText())
                        Text(stageMetricUnit).font(.subheadline.weight(.medium)).foregroundStyle(Brand.stageSecondary)
                    }
                    Spacer(minLength: 8)
                    WaveformBars(active: audio.playing)
                }
                if let remaining = followCountdown {
                    FollowCountdownBadge(remaining: remaining)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Circle().fill(audio.playing ? track.color : Brand.stageSecondary.opacity(0.7))
                            .frame(width: 6, height: 6)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: audio.playing)
                        Text(hasMedia ? (audio.playing ? (loopActive ? "单句循环播放中" : "正在播放本机媒体") : "已下载 · 离线可播") : "无可用音频")
                            .font(.caption).foregroundStyle(Brand.stageSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(clock(audio.position)).font(.caption.monospacedDigit()).foregroundStyle(Brand.stageSecondary)
                    }
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.12))
                            Capsule()
                                .fill(LinearGradient(colors: [track.color, track.color.opacity(0.72)], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(0, min(1, playbackFraction)) * proxy.size.width)
                        }
                    }
                    .frame(height: 4)
                    .animation(reduceMotion ? nil : .linear(duration: 0.14), value: playbackFraction)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipShape(RoundedRectangle(cornerRadius: AppMetrics.radiusStage))
        .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusStage).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .shadow(color: track.color.opacity(0.22), radius: 18, x: 0, y: 8)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: stageMetricValue)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: audio.playing)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\((fullUnit && !loopSentence) || sentences.isEmpty ? "完整学习单元" : "当前句")，\(stageMetricValue) \(stageMetricUnit)，\(clock(audio.position))")
    }
    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if fullUnit && canTrain && preview == nil {
                    Button {
                        if isFullUnitActive {
                            stopAndClear()
                            persist()
                        } else {
                            manualSentencePlayback = false
                            stopAndClear()
                            play()
                        }
                        Haptics.selection()
                    } label: {
                        chipText("完整单元", active: !manualSentencePlayback)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("完整单元播放，\(manualSentencePlayback ? "当前为当前句试听" : isFullUnitActive ? "正在播放，点按取消" : "当前为完整单元")")
                    .accessibilityHint(isFullUnitActive ? "点按取消完整单元播放" : "点按开始或切回完整学习单元播放")
                }
                Button { toggleSubtitle(.english) } label: {
                    chipText("英", active: showEnglishSubtitle)
                }.buttonStyle(.plain)
                    .accessibilityLabel("英文字幕：\(showEnglishSubtitle ? "显示" : "隐藏")")
                Button { toggleSubtitle(.chinese) } label: {
                    chipText("中", active: showChineseSubtitle)
                }.buttonStyle(.plain)
                    .accessibilityLabel("中文字幕：\(showChineseSubtitle ? "显示" : "隐藏")")
                Button {
                    if material.hasStudyAnnotations {
                        showAnnotations.toggle()
                        Haptics.selection()
                    } else {
                        message = "当前课程没有连读标注数据；在 Mac 上生成后重新上传，即可随课显示。"
                    }
                } label: {
                    chipText("连读", active: material.hasStudyAnnotations && showAnnotations)
                }.buttonStyle(.plain)
                    .accessibilityLabel("连读标注，\(material.hasStudyAnnotations ? (showAnnotations ? "已显示" : "已隐藏") : "当前课程未提供")")
                if current != nil && canTrain && preview == nil {
                    Button { toggleSentenceLoop() } label: {
                        chipText(loopSentence ? "循环中" : "单句循环", active: loopSentence)
                    }
                    .buttonStyle(.plain)
                    .disabled(isRecordingBusy)
                    .accessibilityLabel("单句循环\(loopSentence ? "，进行中" : "，未开启")")
                }
                Button { cycleSpeed() } label: {
                    chipText(speedLabel, active: audio.speed != 1.0)
                }
                .buttonStyle(.plain)
                .disabled(!hasMedia || preview != nil)
                .accessibilityLabel("播放速度，当前 \(speedLabel)，点按切换")
                Button { togglePosture() } label: {
                    chipText("跟读姿势", active: postureMode)
                }
                .buttonStyle(.plain)
                .disabled(!hasMedia || preview != nil)
                .accessibilityLabel("跟读姿势\(postureMode ? "，已开启" : "，未开启")")
                .accessibilityHint("遮挡字幕、单句循环并使用 0.75 倍速")
            }
        }
    }
    private func chipText(_ title: String, active: Bool) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(active ? Color.white : Brand.ink)
            .padding(.vertical, 7).padding(.horizontal, 12)
            .background(
                Capsule().fill(active
                    ? AnyShapeStyle(LinearGradient(colors: [track.color, track.color.opacity(0.82)], startPoint: .top, endPoint: .bottom))
                    : AnyShapeStyle(Brand.surface))
            )
            .overlay(Capsule().stroke(active ? Color.white.opacity(0.18) : Brand.line, lineWidth: AppMetrics.hairline))
            .shadow(color: active ? track.color.opacity(0.25) : Color.black.opacity(0.03), radius: 6, x: 0, y: 2)
            .frame(minHeight: 44)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: active)
    }
    private var sentenceArea: AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 12) {
                if holdChinese {
                    Notice(text: "中文字幕未全部就绪，默认等待；不会用英文代替中文。")
                    Button("明确选择：提前听声音") { earlyChinese = true }
                        .buttonStyle(GhostButtonStyle()).disabled(preview != nil)
                }
                sentenceContent
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(sentenceSwipeGesture)
        )
    }
    private var sentenceSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24).onEnded { value in
            let horizontal = value.translation.width
            let vertical = value.translation.height
            guard abs(horizontal) > 60, abs(horizontal) > abs(vertical) * 1.4 else { return }
            guard preview == nil, !isRecordingBusy, allowedSentenceIndices.count > 1 else { return }
            changeSentence(horizontal < 0 ? 1 : -1)
        }
    }
    private var sentenceContent: AnyView {
        guard let current else {
            return AnyView(Notice(text: "没有逐句字幕。可以完整播放已下载媒体，但不记录逐句完成、不伪造译文。"))
        }
        if showEnglishSubtitle || showChineseSubtitle {
            return subtitleCard(current)
        }
        return hiddenSubtitleCard
    }

    private var sentenceActions: AnyView {
        AnyView(
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { wordsButton; Spacer(minLength: 8); sentenceSaveButton }
                VStack(alignment: .leading, spacing: 4) { wordsButton; sentenceSaveButton }
            }
        )
    }

    private func englishSection(_ current: Material.Sentence) -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 8) {
                tappableSentence(current.text, current)
                sentenceActions
            }
        )
    }

    private func chineseSection(_ current: Material.Sentence) -> AnyView {
        AnyView(
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(track.color.opacity(0.55)).frame(width: 3)
                Text(current.translation?.isEmpty == false ? current.translation! : "本句中文尚未提供")
                    .chineseTranslation().foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        )
    }

    private func subtitleCard(_ current: Material.Sentence) -> AnyView {
        var sections: [AnyView] = []
        if showEnglishSubtitle { sections.append(englishSection(current)) }
        if showEnglishSubtitle && showChineseSubtitle {
            sections.append(AnyView(Rectangle().fill(Brand.line.opacity(0.65)).frame(height: AppMetrics.hairline)))
        }
        if showChineseSubtitle { sections.append(chineseSection(current)) }
        let bodyStack = VStack(alignment: .leading, spacing: 14) {
            ForEach(sections.indices, id: \.self) { idx in sections[idx] }
        }
        .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 14)
        let footer = AnyView(
            sentenceStepper
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Brand.paper.opacity(0.55))
                .overlay(alignment: .top) {
                    Rectangle().fill(Brand.line.opacity(0.55)).frame(height: AppMetrics.hairline)
                }
        )
        return AnyView(
            VStack(alignment: .leading, spacing: 0) {
                bodyStack
                footer
            }
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .fill(LinearGradient(colors: [Brand.surface, Brand.surface.opacity(0.94)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
            .shadow(color: Color.black.opacity(0.05), radius: 16, x: 0, y: 6)
        )
    }

    private var hiddenSubtitleCard: AnyView {
        AnyView(
            VStack(spacing: 10) {
                Image(systemName: "ear").font(.title3).foregroundStyle(track.color)
                Text("把注意力，留给声音。").font(.headline)
                Text(postureMode ? "跟读姿势：字幕已遮挡" : "字幕已隐藏 · 点上方「英」「中」可随时开启")
                    .font(.footnote).foregroundStyle(Brand.muted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 28)
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .fill(LinearGradient(colors: [Brand.surface, Brand.paper], startPoint: .top, endPoint: .bottom))
            )
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
            .shadow(color: Color.black.opacity(0.04), radius: 14, x: 0, y: 5)
        )
    }

    private var sentenceStepper: some View {
        let values = allowedSentenceIndices
        let position = (values.firstIndex(of: index) ?? 0) + 1
        let total = max(values.count, 1)
        let disabled = preview != nil || values.count < 2 || isRecordingBusy
        return HStack(spacing: 8) {
            Button { changeSentence(-1) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.caption2.weight(.bold))
                    Text("上一句").font(.caption.weight(.semibold))
                }
                .foregroundStyle(Brand.ink)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Brand.surface, in: Capsule())
                .overlay(Capsule().stroke(Brand.line, lineWidth: AppMetrics.hairline))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
            .accessibilityLabel("上一句")
            Spacer(minLength: 4)
            Text("\(position) / \(total)")
                .font(.caption.weight(.semibold)).monospacedDigit()
                .foregroundStyle(Brand.muted)
                .frame(minWidth: 44)
                .accessibilityLabel("第 \(position) 句，共 \(total) 句")
            Spacer(minLength: 4)
            Button { changeSentence(1) } label: {
                HStack(spacing: 4) {
                    Text("下一句").font(.caption.weight(.semibold))
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                }
                .foregroundStyle(Brand.ink)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Brand.surface, in: Capsule())
                .overlay(Capsule().stroke(Brand.line, lineWidth: AppMetrics.hairline))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
            .accessibilityLabel("下一句")
        }
        .opacity(disabled ? 0.35 : 1)
        .disabled(disabled)
    }
    private func tappableSentence(_ text: String, _ sentence: Material.Sentence) -> some View {
        let words = (sentence.words?.isEmpty == false)
            ? (sentence.words ?? []).map(\.w)
            : text.split(separator: " ").map(String.init)
        let elapsed = Int(audio.position * 1000) - sentence.startMs
        let activeWord = audio.playing ? sentence.wordIndex(atMilliseconds: max(0, elapsed)) : nil
        return WordFlowLayout(spacing: 7, lineSpacing: 8) {
            ForEach(words.indices, id: \.self) { value in
                let word = words[value]
                let hints = showAnnotations ? sentence.changes(for: word) : []
                Button {
                    openGlossary(word, hints: hints)
                } label: {
                    wordLabel(word, hints: hints, active: activeWord == value)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.accessibilityLabel(for: word, hints: hints))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text)
    }
    private func wordLabel(_ word: String, hints: [Material.PronunciationChange], active: Bool) -> some View {
        let primary = hints.first?.type ?? ""
        let underline: Color? = {
            guard !hints.isEmpty else { return nil }
            if primary.contains("连读") { return Brand.liaison }
            if primary.contains("弱读") { return Brand.amber }
            return Brand.violet
        }()
        let emphasized = primary.contains("连读") || (hints.contains { $0.type.contains("连读") })
        return VStack(spacing: 1) {
            Text(word)
                .englishSentence(max: 40)
                .fontWeight(emphasized ? .semibold : .regular)
                .foregroundStyle(active ? Brand.green : Brand.ink)
                .fixedSize(horizontal: true, vertical: false)
            if let underline {
                Capsule().fill(underline)
                    .frame(height: primary.contains("失去爆破") || primary.contains("h脱落") ? 5 : 2)
                    .frame(maxWidth: primary.contains("失去爆破") || primary.contains("h脱落") ? 6 : .infinity)
                    .accessibilityHidden(true)
            }
        }
    }
    private static func accessibilityLabel(for word: String, hints: [Material.PronunciationChange]) -> String {
        guard !hints.isEmpty else { return "查词 \(word)" }
        let desc = hints.map { "\($0.type)\($0.hint.map { "，\($0)" } ?? "")" }.joined(separator: "；")
        return "查词 \(word)，\(desc)"
    }
    private var wordsButton: some View {
        Button("点词 / 选短语") {
            guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
            stopAndClear(); phraseMode = false; selectedWords = []; collectionFeedback = nil; sheet = .words
        }.font(.footnote.weight(.medium)).foregroundStyle(Brand.green).frame(minHeight: 44)
    }
    private var sentenceSaveButton: some View {
        Button("收藏整句") {
            save(text: current?.text ?? "", kind: .sentence, translation: current?.translation)
        }.font(.footnote.weight(.medium)).foregroundStyle(Brand.green).frame(minHeight: 44)
    }
    @ViewBuilder private var contextControls: some View {
        if preview == nil && !hundred && target > 0 {
            infoCard {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(progress.sevenLaps < target ? "本阶段还差 \(target - progress.sevenLaps) 遍。" : "本阶段 \(target) 遍已完成，可以进入下一步。")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(progress.sevenLaps < target ? Brand.ink : Brand.green)
                        Spacer(minLength: 8)
                        Text("\(min(progress.sevenLaps, target)) / \(target)")
                            .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Brand.muted)
                    }
                    progressBar(value: Double(min(progress.sevenLaps, target)) / Double(max(target, 1)))
                }
            }
        }
        if preview == nil && hundred && step == 3 {
            let done = currentDrillCount
            let target = max(effectiveDrillTarget, 1)
            let fraction = min(max(Double(done) / Double(target), 0), 1)
            let percent = Int((fraction * 100).rounded())
            infoCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Brand.violet.opacity(0.14))
                            Image(systemName: "waveform.and.person.filled")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Brand.violet)
                        }
                        .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("本句听说")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Brand.muted)
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("\(done)")
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(Brand.violet)
                                    .contentTransition(.numericText())
                                Text("/ \(target) 遍")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Brand.muted)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(sentencePassReady ? "准备跟读" : "\(percent)%")
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(sentencePassReady ? Brand.onPrimary : Brand.violet)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(
                                sentencePassReady ? AnyShapeStyle(Brand.buttonFill) : AnyShapeStyle(Brand.violet.opacity(0.12)),
                                in: Capsule()
                            )
                            .overlay(Capsule().stroke(sentencePassReady ? Color.clear : Brand.violet.opacity(0.25), lineWidth: AppMetrics.hairline))
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("本句听说 \(done) / \(target) 遍")
                    .accessibilityValue(sentencePassReady ? "准备跟读" : "已完成 \(percent)%")

                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Brand.line.opacity(0.55))
                            Capsule()
                                .fill(LinearGradient(colors: [Brand.violet, Brand.violet.opacity(0.72)], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(0, fraction) * proxy.size.width)
                                .shadow(color: Brand.violet.opacity(fraction > 0 ? 0.35 : 0), radius: 4, x: 0, y: 2)
                        }
                    }
                    .frame(height: 8)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: fraction)

                    HStack(spacing: 8) {
                        Text("每句遍数").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
                        Spacer(minLength: 4)
                        ForEach(TrainingPolicy.drillTargetOptions, id: \.self) { value in
                            let active = effectiveDrillTarget == value
                            Button { updateDrillTarget(value) } label: {
                                Text("\(value)").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                                    .foregroundStyle(active ? Brand.onPrimary : Brand.ink)
                                    .frame(minWidth: 44, minHeight: 38)
                                    .background(active ? Brand.buttonFill : Brand.surface2, in: Capsule())
                                    .overlay(Capsule().stroke(active ? Color.clear : Brand.line.opacity(0.8), lineWidth: AppMetrics.hairline))
                            }
                            .buttonStyle(PressScaleButtonStyle(scale: 0.96))
                            .disabled(isRecordingBusy)
                            .accessibilityLabel("每句 \(value) 遍\(active ? "，已选择" : "")")
                        }
                    }
                    Text("播放结束后自动进入跟读倒计时，完成自动确认并重播。").footnoteText().foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: done)
            }
        }
        if preview == nil && hundred && step == 4 {
            infoCard {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("完整盲跟 \(progress.blindRounds) / \(TrainingPolicy.blindTarget) 遍").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("当前句 \(sentenceBlindCount) / \(TrainingPolicy.blindTarget)")
                            .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Brand.violet)
                    }
                    progressBar(value: Double(progress.blindRounds) / Double(TrainingPolicy.blindTarget))
                    Text("完整播放或单句循环都会自动计数。").footnoteText().foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if !hundred && step == 5 {
            Text("本次标记 \(hardSentences.count) 句难点").font(.subheadline)
            if hardSentences.isEmpty {
                Notice(text: "还没有标记难句，可标记当前句。标记后，上下句只在本次标记间切换。")
            }
        }
        if current != nil {
            if !hundred && step == 5 {
                Button(hardSentences.contains(index) ? "取消本句难点" : "标记本句难点") {
                    if hardSentences.contains(index) { hardSentences.remove(index) } else { hardSentences.insert(index) }
                }
                .font(.footnote.weight(.medium)).foregroundStyle(Brand.green)
                .frame(minHeight: 44).disabled(preview != nil)
            }
            Text("左右滑动切句 · 点词查义").font(.footnote).foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
            if preview == nil && canTrain {
                Button { confirmResetStage = true } label: {
                    Label("重置本阶段", systemImage: "arrow.counterclockwise")
                        .font(.footnote.weight(.medium)).foregroundStyle(Brand.muted)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .disabled(isRecordingBusy)
                .accessibilityHint("清除当前阶段的本机计数与句子位置")
            }
        }
        if !hundred && step == 6 {
            Notice(text: "按住麦克风录制本句，松开即可获取发音评分。")
        }
    }
    private func infoCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Brand.surface.opacity(0.92), in: RoundedRectangle(cornerRadius: AppMetrics.radiusCard))
            .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusCard).stroke(Brand.line.opacity(0.8), lineWidth: AppMetrics.hairline))
            .shadow(color: Color.black.opacity(0.035), radius: 10, y: 4)
    }
    private func progressBar(value: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Brand.line.opacity(0.6))
                Capsule().fill(LinearGradient(colors: [track.color, track.color.opacity(0.72)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, min(1, value)) * proxy.size.width)
            }
        }
        .frame(height: 5)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: value)
    }
    private var stageCompletionLabel: String {
        if !hundred && step == 6 { return "完成本轮" }
        if hundred && step == 3 { return "确认复诵" }
        return "完成本阶段"
    }
    private var stageCompletionAction: () -> Void {
        {
            if hundred && step == 3 {
                if sentencePassReady { confirmDrill() } else { advance() }
            } else {
                advance()
            }
        }
    }
    private var footerGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            if preview == nil && canTrain && !textOnly && !(hundred && step == 4) {
                Button(stageCompletionLabel, action: stageCompletionAction)
                    .buttonStyle(SecondaryButtonStyle())
            }
            if textOnly { Notice(text: "没有媒体，只能阅读与轮看阶段；不保存训练进度、不累计听说完成。") }
            else if !hasMedia { Notice(text: "本机媒体不可用，请返回课程详情完成下载。") }
            if material.media?.contentType == "video/mp4" { Notice(text: "视频文件首批仅播放音轨，暂不显示画面。") }
            Text("本机保存 · 尚未跨端同步").font(.caption2).foregroundStyle(Brand.muted)
        }
    }

    private var controlDock: some View {
        VStack(spacing: 8) {
            if let remaining = followCountdown {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(Brand.onPrimary.opacity(0.16))
                        Image(systemName: "timer")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(Brand.onPrimary)
                    }.frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("跟读倒计时").font(.system(size: 13, weight: .bold))
                            Text("\(remaining)")
                                .font(.system(size: 28, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                            Text("秒").font(.system(size: 13, weight: .bold))
                        }.foregroundStyle(Brand.onPrimary)
                        Text("完成后自动确认复诵并重播")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Brand.onPrimary.opacity(0.78))
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("本句 \(min(currentDrillCount + 1, effectiveDrillTarget)) / \(effectiveDrillTarget) 遍")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Brand.onPrimary)
                        ProgressView(value: Double(currentDrillCount), total: Double(max(effectiveDrillTarget, 1)))
                                .progressViewStyle(.linear)
                                .tint(Brand.onPrimary)
                                .frame(width: 70)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(
                    LinearGradient(colors: [Brand.buttonFill, Brand.hex(0x2AA9E0)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.35), lineWidth: 1))
                .shadow(color: Brand.buttonFill.opacity(0.40), radius: 16, x: 0, y: 6)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("跟读倒计时 \(remaining) 秒，本句第 \(min(currentDrillCount + 1, effectiveDrillTarget)) / \(effectiveDrillTarget) 遍，完成后自动确认复诵并重播")
                .transition(.scale.combined(with: .opacity))
            } else {
                Text(dockHint)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(recorder.isRecording ? Brand.red : Brand.muted)
                    .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Brand.surface.opacity(0.92), in: Capsule())
                    .overlay(Capsule().stroke(Brand.line.opacity(0.7), lineWidth: AppMetrics.hairline))
            }
            HStack(alignment: .center, spacing: 4) {
                dockAction("上一步", icon: "backward.end.fill", disabled: previousStepDisabled || isRecordingBusy) {
                    navigateStep(-1)
                }
                replayControl
                playControl
                stopControl
                if canRecord { recordControl }
                dockAction("下一步", icon: "forward.end.fill", disabled: nextStepDisabled || isRecordingBusy) {
                    navigateStep(1)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 8)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
            .shadow(color: Color.black.opacity(0.12), radius: 20, x: 0, y: 10)
        }
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)
        .background(.ultraThinMaterial, ignoresSafeAreaEdges: .bottom)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: followCountdown)
    }
    private var currentNavigationStep: Int { preview?.step ?? step }
    private var previousStepDisabled: Bool { currentNavigationStep <= 0 }
    private var nextStepDisabled: Bool {
        currentNavigationStep >= track.names.count - 1
    }
    private func dockAction(_ title: String, icon: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundStyle(Brand.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(title)
    }
    private var replayControl: some View {
        Button { replay() } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Brand.ink)
                .frame(width: 42, height: 42)
                .background(Brand.paper.opacity(0.85), in: Circle())
                .overlay(Circle().stroke(Brand.line, lineWidth: AppMetrics.hairline))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(playDisabled || isRecordingBusy)
        .opacity((playDisabled || isRecordingBusy) ? 0.35 : 1)
        .accessibilityLabel("重听")
    }
    private var playControl: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: isPlaying
                            ? [loopActive ? track.color : Brand.buttonFillPressed, (loopActive ? track.color : Brand.buttonFillPressed).opacity(0.86)]
                            : isPaused
                                ? [track.color.opacity(0.9), track.color.opacity(0.72)]
                                : [Brand.buttonFill, Brand.buttonFillPressed],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 24, weight: .semibold)).foregroundStyle(Color.white)
        }
        .frame(width: 60, height: 60)
        .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
        .shadow(color: (isPlaying || isPaused ? track.color : Brand.buttonFill).opacity(0.38), radius: 14, x: 0, y: 6)
        .contentShape(Circle())
        .opacity((playDisabled || isRecordingBusy) ? 0.35 : 1)
        .scaleEffect(isPlaying ? 1.04 : 1)
        .gesture(
            LongPressGesture(minimumDuration: 0.45).onEnded { _ in startLoop() }
                .exclusively(before: TapGesture().onEnded { togglePlay() })
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(playControlLabel)
        .accessibilityHint("长按可单句循环")
        .accessibilityAction(named: "单句循环") { startLoop() }
        .accessibilityAction { togglePlay() }
    }
    private var stopControl: some View {
        Button {
            stopAndClear()
            persist()
            Haptics.selection()
        } label: {
            Image(systemName: "stop.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.ink)
                .frame(width: 40, height: 40)
                .background(Brand.paper.opacity(0.85), in: Circle())
                .overlay(Circle().stroke(Brand.line, lineWidth: AppMetrics.hairline))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(!canStopPlayback || isRecordingBusy)
        .opacity((!canStopPlayback || isRecordingBusy) ? 0.35 : 1)
        .accessibilityLabel("停止播放")
    }

    private var recordControl: some View {
        ZStack {
            if recorder.isRecording {
                Circle()
                    .stroke(Brand.red.opacity(0.22), lineWidth: 5)
                    .frame(width: 72, height: 72)
            }
            Circle()
                .fill(
                    recorder.isRecording
                        ? AnyShapeStyle(LinearGradient(colors: [Brand.red, Brand.red.opacity(0.80)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(Brand.surface)
                )
                .frame(width: 58, height: 58)
                .overlay(Circle().stroke(recorder.isRecording ? Color.clear : Brand.line, lineWidth: AppMetrics.hairline))
                .shadow(color: recorder.isRecording ? Brand.red.opacity(0.38) : Color.black.opacity(0.08), radius: recorder.isRecording ? 14 : 8, x: 0, y: 4)
            if recorder.isEvaluating {
                ProgressView().controlSize(.small).tint(Brand.ink)
            } else {
                Image(systemName: "mic.fill")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(recorder.isRecording ? Color.white : Brand.ink)
                    .scaleEffect(recorder.isRecording ? 1.08 : 1)
            }
        }
        .frame(width: 68, height: 68)
        .contentShape(Circle())
        .opacity(recorder.isEvaluating ? 0.55 : ((!recorder.isRecording && playDisabled) ? 0.35 : 1))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in recordPressBegan() }
                .onEnded { _ in recordPressEnded() }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(recorder.isRecording ? "录音中，松开结束并评分" : (recorder.isEvaluating ? "正在评分" : "按住录音并评分"))
        .accessibilityHint("按住时开始说当前句英文，松开后自动发送到你的服务进行腾讯云 SOE 发音评分")
        .accessibilityAction(named: "单句录音") {
            if recorder.isRecording { finishRecordingAndEvaluate() } else { recordPressActive = true; startRecordingFlow(pressRequired: false) }
        }
    }
    private func recordPressBegan() {
        guard !recordPressActive else { return }
        guard !recorder.isEvaluating else { return }
        guard recorder.isRecording || !playDisabled else { return }
        recordPressActive = true
        if !recorder.isRecording {
            startRecordingFlow()
            Haptics.selection()
        }
    }
    private func recordPressEnded() {
        guard recordPressActive else { return }
        recordPressActive = false
        guard recorder.isRecording else { return }
        if recorder.elapsed < 0.35 {
            _ = recorder.stop()
            recorder.discardRecording()
            message = "按住麦克风说话，松开结束录音并评分。"
            Haptics.warning()
        } else {
            finishRecordingAndEvaluate()
        }
    }

    @ViewBuilder private func sheetContent(_ item: PracticeSheet) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch item {
                    case .stages: stagePicker
                    case .words: wordPicker
                    case .glossary: glossary
                    case .stageComplete: stageCompleteSummary
                    case .completion: completion
                    case .rules: rulesSummary
                    case .soe: soeScoreView.onDisappear { stopAndClear(); recorder.stopPlayback() }
                    }
                }.padding(AppMetrics.margin).frame(maxWidth: AppMetrics.maxReadingWidth, alignment: .leading)
            }
            .background(PageBackdrop()).foregroundStyle(Brand.ink)
            .navigationTitle(sheetTitle(item)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { sheet = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Brand.ink)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Brand.surface))
                            .overlay(Circle().stroke(Brand.line, lineWidth: AppMetrics.hairline))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭")
                }
            }
        }
        .presentationDetents(sheetDetents(item))
        .presentationDragIndicator(.visible)
    }
    private func sheetDetents(_ item: PracticeSheet) -> Set<PresentationDetent> {
        switch item {
        case .stageComplete: return [.medium]
        case .completion: return [.medium, .large]
        default: return [.medium, .large]
        }
    }
    private var stagePicker: some View {
        VStack(alignment: .leading, spacing: 16) {
            Notice(text: "选择只改变预览，不写入学习阶段。关闭面板可保留当前训练；选择后需明确从该阶段开始。")
            Picker("轨道", selection: $draftTrack) {
                ForEach(LearningTrack.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).frame(minHeight: 44)
            .onChange(of: draftTrack) { _, _ in draftStep = 0 }
            ForEach(draftTrack.names.indices, id: \.self) { value in
                Button {
                    draftStep = value
                    preview = StagePreview(track: draftTrack, step: value)
                    reveal = false; earlyChinese = false; sheet = nil
                } label: {
                    HStack(spacing: 12) {
                        Text(String(format: "%02d", value + 1))
                            .font(.system(.title3, design: .serif)).foregroundStyle(draftTrack.color)
                        Text(draftTrack.names[value]).listTitle()
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(Brand.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().overlay(Brand.line)
            }
        }
    }
    private var wordPicker: some View {
        let words = (current?.text ?? "").split(separator: " ").map(String.init)
        return VStack(alignment: .leading, spacing: 18) {
            Toggle("连续选择多词短语", isOn: $phraseMode)
                .tint(Brand.green).frame(minHeight: 44)
                .onChange(of: phraseMode) { _, _ in selectedWords = [] }
            Notice(text: "点一个词，或依次点首尾词选择连续短语。只保存原文；未核实的词义不伪造。")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))], spacing: 10) {
                ForEach(words.indices, id: \.self) { value in
                    Button(words[value]) {
                        if phraseMode, let first = selectedWords.first {
                            selectedWords = Array(min(first, value)...max(first, value))
                        } else {
                            selectedWords = [value]
                        }
                    }
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(selectedWords.contains(value) ? Color.white : Brand.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(selectedWords.contains(value) ? Brand.green : Brand.surface,
                                in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.line, lineWidth: AppMetrics.hairline))
                }
            }
            Button(selectedWords.count > 1 ? "收藏短语到本机" : "收藏单词到本机") {
                let text = selectedWords.filter { words.indices.contains($0) }.map { words[$0] }.joined(separator: " ")
                save(text: text, kind: selectedWords.count > 1 ? .phrase : .word, translation: nil)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(selectedWords.isEmpty)
            Text("仅本机收藏，不生成 FSRS 排期。").footnoteText().foregroundStyle(Brand.muted)
            if let collectionFeedback {
                Text(collectionFeedback).footnoteText().foregroundStyle(Brand.green)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
    }
    private var glossaryEntry: Lexicon.Word? { LexiconStore.lookup(glossaryWord) }
    private var glossaryDisplayWord: String {
        if !glossaryWord.isEmpty { return glossaryWord }
        if let raw = glossaryEntry?.raw, !raw.isEmpty { return raw }
        return glossaryWord
    }
    private var glossaryIpa: String? {
        guard let ipa = glossaryEntry?.ipa, !ipa.isEmpty else { return nil }
        return ipa.contains("BrE") ? ipa : "/\(ipa)/"
    }
    private var glossary: some View {
        let entry = glossaryEntry
        let detail = youdaoDetail
        let youdaoHasMeaning = detail.map { d in
            !(d.primaryTranslationZH ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !d.definitions.isEmpty
        } ?? false
        let pos = detail?.definitions.first(where: { !$0.pos.isEmpty })?.pos ?? entry?.partOfSpeech ?? ""
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(glossaryDisplayWord)
                        .scaledFont(size: 32, weight: .heavy, relativeTo: .largeTitle)
                        .foregroundStyle(Brand.ink)
                    if !pos.isEmpty {
                        Text(pos)
                            .font(.caption2.weight(.bold)).foregroundStyle(Brand.muted)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Brand.line.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
                    }
                    Spacer(minLength: 0)
                }
                phoneticRow(detail: detail)
                if let note = entry?.note, !note.isEmpty {
                    Text(note).font(.caption.weight(.semibold)).foregroundStyle(Brand.green)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if youdaoLoading {
                            sourcePill("有道查询中…", color: Brand.info)
                        } else if let detail, !detail.isEmpty {
                            sourcePill("有道词典", color: Brand.info)
                        } else if youdaoError != nil {
                            sourcePill("有道暂不可用", color: Brand.muted)
                        }
                        if let entry {
                            sourcePill(entry.meaningSource, color: Brand.green)
                            if entry.formatted != nil { sourcePill("系统词典详解", color: Brand.info) }
                        }
                    }
                }
            }

            if youdaoLoading {
                glossaryCard {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在从有道词典获取释义、例句、搭配与近反义词…")
                            .font(.footnote).foregroundStyle(Brand.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            } else if let detail, !detail.isEmpty {
                youdaoDetailCards(detail)
            } else if let youdaoError {
                glossaryCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(youdaoError).font(.footnote).foregroundStyle(Brand.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("重试查询有道") { Task { await loadYoudao(force: true) } }
                            .buttonStyle(GhostButtonStyle())
                    }
                }
            }

            if let entry {
                if !youdaoHasMeaning {
                    chineseMeaningCard(entry)
                }
                morphologyCard(entry)
                systemDictionaryCard(entry)
            } else if detail == nil && !youdaoLoading && youdaoError == nil {
                Notice(text: "本机词库暂未收录该词释义。")
            }

            if !glossaryHints.isEmpty { pronunciationHintsCard }
            sentenceContextCard

            Button("收藏单词到本机") {
                save(text: glossaryWord, kind: .word, translation: nil)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(glossaryWord.isEmpty)

            Button {
                wordSpeaker.speak(glossaryDisplayWord)
                Haptics.selection()
            } label: {
                Label("播放发音", systemImage: "speaker.wave.2.fill")
            }
            .buttonStyle(SecondaryButtonStyle())

            Text("释义、例句、搭配与近义词来自有道公开词典；词根词缀与系统词典来自 Mac 本机词库。AI 深度解析请在 Mac 使用。")
                .font(.caption2).foregroundStyle(Brand.muted).lineSpacing(3)

            if let collectionFeedback {
                Text(collectionFeedback).font(.footnote.weight(.medium)).foregroundStyle(Brand.green)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear { wordSpeaker.stop() }
    }

    @ViewBuilder private func phoneticRow(detail: YoudaoWordDetail?) -> some View {
        let us = detail?.phoneticUS?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let uk = detail?.phoneticUK?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !us.isEmpty || !uk.isEmpty {
            HStack(spacing: 8) {
                if !us.isEmpty {
                    Button {
                        wordSpeaker.speak(glossaryDisplayWord, language: "en-US"); Haptics.selection()
                    } label: {
                        phoneticPill("美", us)
                    }.buttonStyle(PressScaleButtonStyle())
                        .accessibilityLabel("播放美式发音 \(us)")
                }
                if !uk.isEmpty {
                    Button {
                        wordSpeaker.speak(glossaryDisplayWord, language: "en-GB"); Haptics.selection()
                    } label: {
                        phoneticPill("英", uk)
                    }.buttonStyle(PressScaleButtonStyle())
                        .accessibilityLabel("播放英式发音 \(uk)")
                }
            }
        } else if let ipa = glossaryIpa {
            HStack(spacing: 6) {
                Text(ipa).font(.footnote).foregroundStyle(Brand.muted)
                Button {
                    wordSpeaker.speak(glossaryDisplayWord); Haptics.selection()
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.info)
                        .frame(width: 36, height: 36)
                        .background(Brand.surface, in: Circle())
                        .overlay(Circle().stroke(Brand.line, lineWidth: AppMetrics.hairline))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityLabel("播放发音 \(glossaryDisplayWord)")
            }
        }
    }

    private func phoneticPill(_ label: String, _ ipa: String) -> some View {
        HStack(spacing: 5) {
            Text(label).font(.caption2.weight(.bold)).foregroundStyle(Brand.info)
            Text("/\(ipa)/").font(.footnote.weight(.medium)).foregroundStyle(Brand.ink)
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Brand.info)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Brand.surface, in: Capsule())
        .overlay(Capsule().stroke(Brand.line, lineWidth: AppMetrics.hairline))
        .frame(minHeight: 44)
        .contentShape(Capsule())
    }

    private func glossarySectionHeader(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption.weight(.bold))
            Text(title).font(.caption.weight(.bold)).tracking(1.2)
        }.foregroundStyle(color)
    }

    @ViewBuilder private func youdaoDetailCards(_ detail: YoudaoWordDetail) -> some View {
        let primary = (detail.primaryTranslationZH ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty || !detail.definitions.isEmpty {
            glossaryCard {
                VStack(alignment: .leading, spacing: 10) {
                    glossarySectionHeader("释义 · 有道词典", icon: "book.closed.fill", color: Brand.info)
                    if !primary.isEmpty {
                        Text(primary)
                            .scaledFont(size: 20, weight: .semibold, relativeTo: .title3)
                            .foregroundStyle(Brand.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(detail.definitions.indices, id: \.self) { i in
                        let item = detail.definitions[i]
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if !item.pos.isEmpty {
                                Text(item.pos).font(.caption2.weight(.bold)).foregroundStyle(Brand.info)
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(Brand.info.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
                            }
                            Text(item.text).font(.subheadline).foregroundStyle(Brand.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !detail.englishDefinitions.isEmpty {
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(detail.englishDefinitions.indices, id: \.self) { i in
                                    let item = detail.englishDefinitions[i]
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        if !item.pos.isEmpty {
                                            Text(item.pos).font(.caption2.weight(.bold)).foregroundStyle(Brand.muted)
                                        }
                                        Text(item.text).font(.footnote).foregroundStyle(Brand.muted)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }.padding(.top, 6)
                        } label: {
                            Text("英文释义 \(detail.englishDefinitions.count) 条")
                                .font(.caption.weight(.semibold)).foregroundStyle(Brand.info)
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
        if !detail.examples.isEmpty {
            glossaryCard {
                let examples = Array(detail.examples.prefix(10))
                VStack(alignment: .leading, spacing: 12) {
                    glossarySectionHeader("双语例句", icon: "text.quote", color: Brand.info)
                    ForEach(examples.indices, id: \.self) { i in
                        let item = examples[i]
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.en)
                                    .scaledFont(size: 16, weight: .medium, design: .serif, relativeTo: .body)
                                    .foregroundStyle(Brand.ink).fixedSize(horizontal: false, vertical: true)
                                if !item.zh.isEmpty {
                                    Text(item.zh).font(.subheadline).foregroundStyle(Brand.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                if !item.source.isEmpty {
                                    Text(item.source).font(.caption2).foregroundStyle(Brand.muted.opacity(0.8))
                                }
                            }
                            Spacer(minLength: 4)
                            Button {
                                wordSpeaker.speak(item.en, language: "en-US")
                                Haptics.selection()
                            } label: {
                                Image(systemName: "speaker.wave.2.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Brand.info)
                                    .frame(width: 40, height: 40)
                                    .background(Brand.surface, in: Circle())
                                    .overlay(Circle().stroke(Brand.line, lineWidth: AppMetrics.hairline))
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressScaleButtonStyle())
                            .accessibilityLabel("播放例句：\(item.en)")
                        }
                        if i < examples.count - 1 { Divider().overlay(Brand.line.opacity(0.6)) }
                    }
                }
            }
        }
        if !detail.collocations.isEmpty {
            glossaryCard {
                let items = Array(detail.collocations.prefix(10))
                VStack(alignment: .leading, spacing: 9) {
                    glossarySectionHeader("短语搭配", icon: "link", color: Brand.info)
                    ForEach(items.indices, id: \.self) { i in
                        let item = items[i]
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(item.phrase).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                            Spacer(minLength: 8)
                            Text(item.translation).font(.footnote).foregroundStyle(Brand.muted)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
        }
        if !detail.synonyms.isEmpty || !detail.cognates.isEmpty {
            glossaryCard {
                VStack(alignment: .leading, spacing: 10) {
                    glossarySectionHeader("近义词 · 同根词", icon: "arrow.triangle.branch", color: Brand.info)
                    ForEach(detail.synonyms.indices, id: \.self) { i in
                        let group = detail.synonyms[i]
                        VStack(alignment: .leading, spacing: 4) {
                            if !group.pos.isEmpty {
                                Text(group.pos).font(.caption2.weight(.bold)).foregroundStyle(Brand.info)
                            }
                            Text(group.words.joined(separator: " · "))
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            if !group.translation.isEmpty {
                                Text(group.translation).font(.footnote).foregroundStyle(Brand.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if i < detail.synonyms.count - 1 { Divider().overlay(Brand.line.opacity(0.6)) }
                    }
                    if !detail.cognates.isEmpty {
                        if !detail.synonyms.isEmpty { Divider().overlay(Brand.line.opacity(0.8)) }
                        Text("同根词").font(.caption2.weight(.bold)).foregroundStyle(Brand.muted)
                        ForEach(detail.cognates.indices, id: \.self) { i in
                            let item = detail.cognates[i]
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.word).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                                if !item.pos.isEmpty {
                                    Text(item.pos).font(.caption2).foregroundStyle(Brand.muted)
                                }
                                Spacer(minLength: 8)
                                Text(item.translation).font(.footnote).foregroundStyle(Brand.muted)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    }
                }
            }
        }
        if !detail.wordForms.isEmpty {
            glossaryCard {
                VStack(alignment: .leading, spacing: 8) {
                    glossarySectionHeader("词形变化", icon: "character.book.closed", color: Brand.info)
                    ForEach(detail.wordForms.indices, id: \.self) { i in
                        let item = detail.wordForms[i]
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(item.name).font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
                                .frame(minWidth: 72, alignment: .leading)
                            Text(item.value).font(.subheadline).foregroundStyle(Brand.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        if !detail.etymologies.isEmpty {
            glossaryCard {
                VStack(alignment: .leading, spacing: 8) {
                    glossarySectionHeader("词源", icon: "clock.arrow.circlepath", color: Brand.info)
                    ForEach(detail.etymologies.indices, id: \.self) { i in
                        let item = detail.etymologies[i]
                        VStack(alignment: .leading, spacing: 3) {
                            if !item.source.isEmpty {
                                Text(item.source).font(.caption2.weight(.semibold)).foregroundStyle(Brand.muted)
                            }
                            Text(item.text).font(.footnote).foregroundStyle(Brand.ink).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    @MainActor private func loadYoudao(force: Bool = false) async {
        let word = glossaryDisplayWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else {
            youdaoDetail = nil; youdaoLoading = false; youdaoError = nil
            return
        }
        if !force, let detail = youdaoDetail,
           detail.word.caseInsensitiveCompare(word) == .orderedSame, !detail.isEmpty {
            return
        }
        if youdaoDetail?.word.caseInsensitiveCompare(word) != .orderedSame {
            youdaoDetail = nil
        }
        youdaoLoading = true
        youdaoError = nil
        let detail = await YoudaoDictionaryClient.shared.lookupEnglish(word: word)
        guard !Task.isCancelled else { return }
        guard glossaryDisplayWord.caseInsensitiveCompare(word) == .orderedSame else { return }
        youdaoLoading = false
        if let detail, !detail.isEmpty {
            youdaoDetail = detail
        } else {
            youdaoError = "有道词典暂时无法查询，请检查网络后重试；也可以参考本机词库。"
        }
    }

    private func sourcePill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
    }
    private func glossaryCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Brand.line, lineWidth: AppMetrics.hairline))
    }
    private func chineseMeaningCard(_ entry: Lexicon.Word) -> some View {
        let displayGloss = entry.primaryMeaning.isEmpty
            ? "本机词库暂未收录该词释义，请在 Mac 查看。"
            : entry.primaryMeaning
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("中文义项").font(.caption.weight(.bold)).foregroundStyle(Brand.green)
                Spacer()
                Button {
                    wordSpeaker.speak(glossaryDisplayWord)
                    Haptics.selection()
                } label: {
                    Image(systemName: "speaker.wave.2.circle.fill")
                        .font(.title2).foregroundStyle(Brand.info)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("播放 \(glossaryDisplayWord) 发音")
            }
            Text(displayGloss)
                .scaledFont(size: 21, weight: .heavy, relativeTo: .title3, max: 30)
                .foregroundStyle(Brand.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let full = entry.fullZh, !full.isEmpty, full != entry.primaryMeaning, full != displayGloss {
                Text(full).footnoteText().foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }
    private func morphologyCard(_ entry: Lexicon.Word) -> some View {
        let hasContent = !entry.morphemes.isEmpty || !(entry.rootLabel ?? "").isEmpty || !entry.relatedWords.isEmpty
        return Group {
            if hasContent {
                glossaryCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("词根词缀 · 关联单词").font(.caption.weight(.bold)).foregroundStyle(Brand.muted)
                        if !entry.morphemes.isEmpty {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))], spacing: 8) {
                                ForEach(Array(entry.morphemes.enumerated()), id: \.offset) { _, part in
                                    let color = morphemeColor(part.kind)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(part.kindName).font(.caption2.weight(.bold)).foregroundStyle(color)
                                        Text(part.text).font(.subheadline.weight(.heavy)).foregroundStyle(Brand.ink)
                                        Text(part.meaning).font(.caption2).foregroundStyle(Brand.muted)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                        if let root = entry.rootLabel, !root.isEmpty {
                            Text("词根家族：\(root)")
                                .font(.caption.weight(.semibold)).foregroundStyle(Brand.green)
                        }
                        if !entry.relatedWords.isEmpty {
                            WordFlowLayout(spacing: 6, lineSpacing: 6) {
                                ForEach(entry.relatedWords, id: \.self) { item in
                                    if LexiconStore.lookup(item.word) != nil {
                                        Button { openGlossary(item.word) } label: {
                                            relatedWordChip(item)
                                        }.buttonStyle(.plain)
                                    } else {
                                        relatedWordChip(item)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    private func morphemeColor(_ kind: String) -> Color {
        if kind == "prefix" { return Brand.info }
        if kind == "suffix" { return Brand.amber }
        return Brand.green
    }
    private func relatedWordChip(_ item: Lexicon.RelatedWord) -> some View {
        HStack(spacing: 4) {
            Text(item.word).font(.caption.weight(.semibold)).foregroundStyle(Brand.ink)
            if !item.meaning.isEmpty {
                Text(item.meaning).font(.caption2).foregroundStyle(Brand.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(Brand.paper, in: Capsule())
        .overlay(Capsule().stroke(Brand.line, lineWidth: AppMetrics.hairline))
    }
    private func systemDictionaryCard(_ entry: Lexicon.Word) -> some View {
        Group {
            if let formatted = entry.formatted, !formatted.senses.isEmpty {
                glossaryCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("macOS 系统词典 · 义项与例句")
                            .font(.caption.weight(.bold)).foregroundStyle(Brand.info)
                        if let note = formatted.grammarNote, !note.isEmpty {
                            Text(note).font(.caption.weight(.medium)).foregroundStyle(Brand.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(Array((showAllSenses ? formatted.senses : Array(formatted.senses.prefix(3))).enumerated()), id: \.offset) { index, sense in
                            dictionarySenseView(sense)
                            if index < (showAllSenses ? formatted.senses.count : min(3, formatted.senses.count)) - 1 {
                                Divider().overlay(Brand.line)
                            }
                        }
                        if formatted.senses.count > 3 {
                            Button(showAllSenses ? "收起义项" : "展开全部 \(formatted.senses.count) 个义项") {
                                showAllSenses.toggle()
                            }
                            .font(.footnote.weight(.semibold)).foregroundStyle(Brand.info)
                            .frame(minHeight: 44)
                        }
                    }
                }
            }
        }
    }
    private func dictionarySenseView(_ sense: Lexicon.DictionarySense) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(sense.badge).font(.footnote.weight(.heavy)).foregroundStyle(Brand.info)
                if let pos = sense.posSection, !pos.isEmpty {
                    Text(pos).font(.caption2.weight(.bold)).foregroundStyle(Brand.muted)
                }
                if sense.subMeanings.count <= 1 {
                    Text(sense.coreMeaning).font(.subheadline.weight(.bold)).foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if sense.subMeanings.count > 1 {
                ForEach(Array(sense.subMeanings.enumerated()), id: \.offset) { _, sub in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if let cue = sub.cue, !cue.isEmpty {
                            Text(cue).font(.caption2.weight(.semibold)).foregroundStyle(Brand.amber)
                        }
                        Text(sub.meaning).font(.footnote).foregroundStyle(Brand.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else if let cue = sense.subMeanings.first?.cue, !cue.isEmpty {
                Text(cue).font(.caption2.weight(.semibold)).foregroundStyle(Brand.amber)
            }
            ForEach(Array(sense.examples.prefix(2).enumerated()), id: \.offset) { _, example in
                VStack(alignment: .leading, spacing: 1) {
                    Text("▸ \(example.english)").font(.footnote).foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let zh = example.chinese, !zh.isEmpty {
                        Text("  \(zh)").font(.caption).foregroundStyle(Brand.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
    private var pronunciationHintsCard: some View {
        glossaryCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("连读与发音提示").font(.caption.weight(.bold)).foregroundStyle(Brand.muted)
                ForEach(glossaryHints.indices, id: \.self) { i in
                    let hint = glossaryHints[i]
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(hint.type)  \(hint.from)\(hint.to?.isEmpty == false ? " → \(hint.to!)" : "")")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                        if let detail = hint.hint, !detail.isEmpty {
                            Text(detail).footnoteText().foregroundStyle(Brand.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
    @ViewBuilder private var sentenceContextCard: some View {
        if let current {
            glossaryCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("原句上下文").font(.caption.weight(.bold)).foregroundStyle(Brand.muted)
                        Spacer()
                        Button {
                            wordSpeaker.speak(current.text)
                            Haptics.selection()
                        } label: {
                            Label("朗读原句", systemImage: "speaker.wave.2.fill")
                                .font(.caption.weight(.semibold)).foregroundStyle(Brand.info)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                    Text(current.text)
                        .scaledFont(size: 15, weight: .medium, design: .serif, relativeTo: .subheadline)
                        .foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
    private var stageCompleteSummary: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checkmark.seal").font(.system(size: 44, weight: .light)).foregroundStyle(Brand.green)
            Text(stageSummaryTitle).courseTitle()
            Text(stageSummaryDetail).listSub().foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("本机记录 · 尚未跨端同步 · 发音评分由腾讯云 SOE-N 按需单独返回。")
                .footnoteText().foregroundStyle(Brand.muted)
            Button("进入下一阶段") { sheet = nil }.buttonStyle(PrimaryButtonStyle())
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var rulesSummary: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(track.names[step]).courseTitle()
            Text(track.hints[step]).listSub().foregroundStyle(Brand.muted).lineSpacing(4)
            Divider().overlay(Brand.line)
            Notice(text: "七步自动步骤完整单元 1/2/1/3 遍；理解与难点手动推进。100LS 保留完整单元计数；片段听说每句可选择 10/20/30/40 遍（默认 10），与最后 97 遍独立。")
            Notice(text: "长按播放按钮或点「单句循环」可循环当前句；97 遍阶段单句循环每完成一遍自动计入 97 遍，并按句累计。100LS 第 4 步（片段听说循环）播放结束后自动进入跟读倒计时，倒计时完成自动确认并重播，本句 当前所选遍数完成后停止。英语/中文字幕可独立开关；片段循环默认显示中英字幕。跟读姿势遮挡字幕、开启单句循环并使用 0.75×，手动修改后退出该模式并保留修改。")
            Notice(text: "100LS 第 3/4/5 步与七步第 7 步可按住播放旁的麦克风说话，松开自动结束并录制本句，由腾讯云 SOE-N 给出评分；未配置密钥时不会伪造分数。")
        }
    }
    private var completion: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "leaf.circle").font(.system(size: 52, weight: .ultraLight)).foregroundStyle(Brand.green)
            Text(completionTitle).pageTitle()
            Text(material.title).listTitle()
            Text("本机记录 · 尚未跨端同步\n发音评分来自腾讯云 SOE-N；不伪造时长、复习排期或跨端同步。")
                .listSub().foregroundStyle(Brand.muted).lineSpacing(6)
            Button("保存位置并返回") { sheet = nil; stopAndClear(); persist(); dismiss() }
                .buttonStyle(PrimaryButtonStyle())
            Button("留在本页") { sheet = nil }.buttonStyle(SecondaryButtonStyle())
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func startRecordingFlow(pressRequired: Bool = true) {
        guard canTrain, let current else {
            recordPressActive = false
            message = "当前阶段不能录音：请确认媒体已下载并处于可训练阶段。"; return
        }
        guard !recorder.isEvaluating else { recordPressActive = false; return }
        stopAndClear()
        recordingRefText = current.text
        latestRecordingStart = Double(current.startMs) / 1000
        latestRecordingEnd = Double(current.endMs) / 1000
        Task { @MainActor in
            let granted = await SOERecorder.requestPermission()
            guard granted else {
                recordPressActive = false
                message = "麦克风权限未开启。请到 iPhone「设置」→「隐私与安全性」→「麦克风」中允许「鹦鹉跟读」。"
                return
            }
            if pressRequired && !recordPressActive { return }
            if !pressRequired && recorder.isRecording { return }
            do {
                try recorder.start(maxDuration: 20)
                interruptionNotice = nil
                updateLiveActivity()
                Haptics.selection()
            } catch {
                recordPressActive = false
                message = "无法开始录音：\(error.localizedDescription)"
            }
        }
    }
    private func finishRecordingAndEvaluate() {
        guard !recorder.isEvaluating else { return }
        recordPressActive = false
        guard let url = recorder.stop() else {
            message = "没有生成录音文件，请重试。"; return
        }
        updateLiveActivity()
        let refText = recordingRefText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !refText.isEmpty else { message = "本句没有英文台词，无法评分。"; return }
        recorder.isEvaluating = true
        Task { @MainActor in
            do {
                let config = try store.configuration()
                let wav = try Data(contentsOf: url)
                let result = try await CloudAPI.evaluateSOE(
                    configuration: config,
                    refText: refText,
                    audioBase64: wav.base64EncodedString()
                )
                latestEvaluation = result
                latestRecordingURL = url
                recorder.isEvaluating = false
                Haptics.success()
                sheet = .soe
            } catch {
                recorder.isEvaluating = false
                Haptics.warning()
                message = "评分失败：\(error.localizedDescription)"
            }
        }
    }
    private func recordAgainFromSheet() {
        sheet = nil
        recorder.stopPlayback()
        stopAndClear()
        updateLiveActivity()
        message = "回到练习页后，按住播放旁的麦克风开始说话，松开自动结束并评分。"
    }
    private func soeColor(_ score: Double) -> Color {
        if score >= 90 { return Brand.brandDeep }
        if score >= 80 { return Brand.info }
        if score >= 65 { return Brand.orange }
        return Brand.red
    }
    private func soeWordColor(_ word: SOEWordResult) -> Color {
        switch word.colorKey {
        case "green": return Brand.green
        case "red": return Brand.red
        case "gray": return Brand.muted
        default: return Brand.orange
        }
    }
    private func soeDimensionCard(_ title: String, _ score: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(Int(score.rounded()))").font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Brand.ink)
            Text(title).font(.caption).foregroundStyle(Brand.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.line, lineWidth: AppMetrics.hairline))
    }
    private var soeCompareCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("原声 vs 我的录音").font(.caption.weight(.bold)).foregroundStyle(Brand.muted)
                Spacer(minLength: 8)
                Text("对比试听").font(.caption2).foregroundStyle(Brand.muted)
            }
            HStack(spacing: 10) {
                compareButton(
                    title: "原声",
                    subtitle: audio.playing ? "播放中" : "课程原声",
                    icon: "waveform",
                    active: audio.playing
                ) {
                    if audio.playing {
                        stopAndClear()
                        Haptics.selection()
                        return
                    }
                    recorder.stopPlayback()
                    stopAndClear()
                    guard latestRecordingEnd > latestRecordingStart else {
                        message = "本句没有可播放的原声片段。"
                        return
                    }
                    Haptics.selection()
                    audio.play(from: latestRecordingStart, to: latestRecordingEnd, full: false, loop: false)
                }
                compareButton(
                    title: "我的录音",
                    subtitle: recorder.isPlayingRecording ? "播放中" : "本次录音",
                    icon: "mic.fill",
                    active: recorder.isPlayingRecording
                ) {
                    if recorder.isPlayingRecording {
                        recorder.stopPlayback()
                        Haptics.selection()
                        return
                    }
                    stopAndClear()
                    recorder.stopPlayback()
                    Haptics.selection()
                    recorder.playRecording()
                }
            }
            Text("原声播放不会计入训练遍数；你的录音不会混入原声。")
                .font(.caption2).foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(Brand.surface2.opacity(0.75), in: RoundedRectangle(cornerRadius: AppMetrics.radiusCard))
        .overlay(RoundedRectangle(cornerRadius: AppMetrics.radiusCard).stroke(Brand.line, lineWidth: AppMetrics.hairline))
    }
    private func compareButton(title: String, subtitle: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    Circle().fill(active ? Brand.green.opacity(0.20) : Brand.surface)
                    Image(systemName: active ? "stop.fill" : icon)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Brand.green)
                }.frame(width: 32, height: 32)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.ink)
                Text(subtitle).font(.caption2).foregroundStyle(Brand.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(active ? Brand.green.opacity(0.16) : Brand.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(active ? Brand.green : Brand.line, lineWidth: active ? 1 : AppMetrics.hairline))
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.97))
        .accessibilityLabel("\(title)，\(subtitle)")
    }

    @ViewBuilder private var soeScoreView: some View {
        if let result = latestEvaluation {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("腾讯云 SOE-N · 句子评测").font(.caption.weight(.bold)).foregroundStyle(Brand.muted)
                        Text(result.refText)
                            .scaledFont(size: 17, weight: .semibold, design: .serif, relativeTo: .headline)
                            .foregroundStyle(Brand.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    VStack(spacing: 0) {
                        Text("\(result.overallInt)")
                            .font(.system(size: 48, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(soeColor(result.overall))
                        Text(result.grade.isEmpty ? "总分" : result.grade)
                            .font(.caption.weight(.semibold)).foregroundStyle(soeColor(result.overall))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("总分 \(result.overallInt)，\(result.grade)")
                }
                HStack(spacing: 10) {
                    soeDimensionCard("准确度", result.accuracy)
                    soeDimensionCard("流利度", result.fluency)
                    soeDimensionCard("完整度", result.completion)
                }
                if !result.words.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("逐词评分").font(.caption.weight(.bold)).foregroundStyle(Brand.muted)
                        WordFlowLayout(spacing: 7, lineSpacing: 7) {
                            ForEach(result.words) { word in
                                let color = soeWordColor(word)
                                let shown = word.word.isEmpty ? word.refWord : word.word
                                VStack(spacing: 1) {
                                    Text(shown).font(.subheadline.weight(.semibold))
                                        .foregroundStyle(color)
                                    Text(word.needsPractice ? "\(Int(word.accuracy.rounded())) · \(word.tagLabel)" : "\(Int(word.accuracy.rounded()))")
                                        .font(.caption2.weight(.medium)).monospacedDigit()
                                        .foregroundStyle(color)
                                }
                                .padding(.horizontal, 9).padding(.vertical, 6)
                                .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                                .accessibilityElement(children: .combine)
                                .accessibilityLabel("\(shown)，\(Int(word.accuracy.rounded())) 分，\(word.tagLabel)")
                            }
                        }
                    }
                }
                let advice = result.practiceAdvice()
                if !advice.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("练习建议").font(.caption.weight(.bold)).foregroundStyle(Brand.muted)
                        ForEach(advice, id: \.self) { line in
                            Text("· \(line)").font(.footnote).foregroundStyle(Brand.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                soeCompareCard
                Button("再录一次") { recordAgainFromSheet() }
                    .buttonStyle(PrimaryButtonStyle())
                Text("评分由腾讯云 SOE-N 返回，仅用于练习参考；录音只发送到你的私人服务，不在本机长期保存。")
                    .font(.caption2).foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Notice(text: "还没有评分结果，请先录音。")
        }
    }

    private func loadSession() {
        guard !loaded else { return }
        loaded = true
        progress = textOnly ? LocalProgress(track: initialTrack) : store.progress[store.progressKey(material, scope: scope)] ?? LocalProgress(track: initialTrack)
        progress.step = min(max(0, progress.step), progress.track.names.count - 1)
        progress.sentence = min(max(0, progress.sentence), max(0, sentences.count - 1))
        if progress.track == .seven {
            progress.sevenLaps = min(max(0, progress.sevenLaps), TrainingPolicy.sevenTarget(step: progress.step))
        }
        subtitleOptions = defaultSubtitles(for: progress.track, step: progress.step)
        audio.load(store.localURL(for: material))
    }
    private func updateNowPlaying() {
        guard loaded else { return }
        let duration = max(0, (totalEnd ?? 0) - totalStart)
        let line = current?.text ?? "无逐句字幕"
        audio.configureNowPlaying(title: material.title, subtitle: "\(track.title) · \(track.names[step]) · \(line)", duration: duration)
        updateLiveActivity()
    }
    private func updateLiveActivity() {
        guard loaded, canTrain else {
            liveActivity.end()
            return
        }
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
    private func persist() {
        guard loaded, !textOnly else { return }
        progress.lastPosition = audio.position; progress.updatedAt = Date()
        store.saveProgress(progress, material: material, scope: scope)
    }
    private func stopAndClear() {
        cancelFollowCountdown()
        playbackArmed = false; loopSentence = false
        audio.stop(); audio.completed = false
        fullPassReady = false; sentencePassReady = false
        updateLiveActivity()
    }
    private func updateDrillTarget(_ value: Int) {
        guard TrainingPolicy.drillTargetOptions.contains(value), value != effectiveDrillTarget else { return }
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        stopAndClear()
        if value < effectiveDrillTarget {
            let keys = progress.drillLaps.keys.filter { !$0.hasPrefix("blind:") }
            for key in keys { progress.drillLaps[key] = min(progress.drillLaps[key] ?? 0, value) }
        }
        drillTargetSetting = value
        sentencePassReady = false
        persist()
        updateLiveActivity()
        Haptics.selection()
    }
    private func resetCurrentStageProgress() {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        stopAndClear()
        reveal = false; earlyChinese = false; selectedWords = []; interruptionNotice = nil; hardSentences = []
        progress.sentence = 0
        if hundred {
            if step == 3 {
                progress.drillLaps = progress.drillLaps.filter { $0.key.hasPrefix("blind:") }
            } else if step == 4 {
                progress.blindRounds = 0
                progress.drillLaps = progress.drillLaps.filter { !$0.key.hasPrefix("blind:") }
            }
        } else {
            progress.sevenLaps = 0
        }
        fullPassReady = false; sentencePassReady = false; completionTitle = ""
        persist()
        Haptics.selection()
        message = "已重置当前学习阶段。"
    }
    private func resetStage() {
        stopAndClear(); reveal = false; earlyChinese = false; progress.sevenLaps = 0
        selectedWords = []; manualSentencePlayback = false
        subtitleOptions = defaultSubtitles(for: track, step: step)
    }
    private func openStages() {
        stopAndClear(); draftTrack = track; draftStep = step; sheet = .stages
    }
    private func activatePreview() {
        guard let preview, !textOnly else { return }
        progress.track = preview.track; progress.step = preview.step
        self.preview = nil; resetStage()
        if progress.track == .hundred && progress.step == 3 { progress.drillLaps = [:] }
        if progress.track == .hundred && progress.step == 4 { progress.blindRounds = 0 }
        if progress.track == .seven && progress.step == 5, let first = hardSentences.sorted().first { progress.sentence = first }
        persist()
    }
    private func navigateStep(_ delta: Int) {
        guard !isRecordingBusy else { message = "请先结束录音与评分，再切换阶段。"; return }
        if preview != nil || textOnly {
            let base = preview?.step ?? step
            let target = min(max(base + delta, 0), track.names.count - 1)
            guard target != base else { return }
            stopAndClear()
            preview = StagePreview(track: track, step: target)
            reveal = false; earlyChinese = false; manualSentencePlayback = false
            subtitleOptions = defaultSubtitles(for: preview?.track ?? progress.track, step: target)
            Haptics.selection()
            return
        }
        let target = min(max(progress.step + delta, 0), track.names.count - 1)
        guard target != progress.step else { return }
        stopAndClear()
        progress.step = target
        resetStage()
        manualSentencePlayback = false
        persist()
        Haptics.selection()
    }
    private func replay() {
        guard !playDisabled else { return }
        play()
    }
    private func togglePlay() {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        if audio.playing {
            audio.pause()
            Haptics.selection()
            updateLiveActivity()
        } else if isPaused {
            audio.resume()
            Haptics.selection()
            updateLiveActivity()
        } else if isPlaying {
            stopAndClear()
        } else {
            play()
        }
    }
    private func play() {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        guard hasMedia, preview == nil, !holdChinese else {
            message = !hasMedia
                ? "本机媒体不可用，请返回课程详情完成下载。"
                : "当前只能阅读、预览，或等待中文字幕，不能开始训练播放。"
            return
        }
        if !hundred && step == 5 && hardSentences.isEmpty {
            message = "请先标记一个难句，或在阶段预览选择其他阶段。"; return
        }
        if !hundred && step == 5 && !hardSentences.contains(index), let first = hardSentences.sorted().first {
            progress.sentence = first; reveal = false; earlyChinese = false
        }
        stopAndClear()
        interruptionNotice = nil
        playbackArmed = true
        if (fullUnit && !manualSentencePlayback) || current == nil {
            loopSentence = false
            audio.play(from: totalStart, to: totalEnd, full: true, loop: false)
        } else if let current {
            let shouldLoop = postureMode && !fullUnit
            loopSentence = shouldLoop
            audio.play(from: Double(current.startMs) / 1000, to: Double(current.endMs) / 1000, full: false, loop: shouldLoop)
        }
        updateLiveActivity()
    }
    private func startLoop() {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        guard hasMedia, preview == nil, !holdChinese, canTrain, current != nil else {
            if !hasMedia { message = "本机媒体不可用，请返回课程详情完成下载。" }
            return
        }
        stopAndClear()
        interruptionNotice = nil
        if !postureMode { subtitleOptions = .both }
        playbackArmed = true
        loopSentence = true
        if let current {
            audio.play(from: Double(current.startMs) / 1000, to: Double(current.endMs) / 1000, full: false, loop: true)
        }
        updateLiveActivity()
        Haptics.selection()
    }
    private func toggleSentenceLoop() {
        if loopSentence { stopAndClear(); persist() } else { startLoop() }
    }
    private func toggleSubtitle(_ option: SubtitleOptions) {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        if postureMode {
            postureMode = false
            if audio.playing && !audio.completedFullPass && audio.isLooping { audio.setLoop(false) }
            loopSentence = false
        }
        if subtitleOptions.contains(option) {
            subtitleOptions.remove(option)
        } else {
            subtitleOptions.insert(option)
        }
        Haptics.selection()
    }
    private func cycleSpeed() {
        guard hasMedia, preview == nil, !isRecordingBusy else { return }
        let speeds = PlayerModel.speeds
        let currentIndex = speeds.firstIndex(where: { abs($0 - audio.speed) < 0.001 }) ?? 1
        let next = speeds[(currentIndex + 1) % speeds.count]
        audio.setSpeed(next)
        if postureMode {
            postureMode = false
            loopSentence = false
            if audio.playing && !audio.completedFullPass { audio.setLoop(false) }
        }
        Haptics.selection()
    }
    private func togglePosture() {
        guard hasMedia, preview == nil, !isRecordingBusy else { return }
        postureMode.toggle()
        if postureMode {
            reveal = false
            audio.setSpeed(0.75)
            if fullUnit {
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
    private func toggleReveal() {
        if postureMode {
            postureMode = false
            loopSentence = false
            if audio.playing && !audio.completedFullPass { audio.setLoop(false) }
        }
        reveal.toggle()
        Haptics.selection()
    }
    private func openGlossary(_ word: String, hints: [Material.PronunciationChange] = []) {
        guard !isRecordingBusy else { message = "请先结束录音与评分，再点词查询。"; return }
        let cleaned = word.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        guard !cleaned.isEmpty else { return }
        wordSpeaker.stop()
        youdaoDetail = nil
        youdaoError = nil
        youdaoLoading = false
        glossaryWord = cleaned
        glossaryHints = hints
        showAllSenses = false
        collectionFeedback = nil
        youdaoLookupToken += 1
        sheet = .glossary
        wordSpeaker.speak(cleaned)
    }
    private var currentDrillCount: Int {
        guard let current else { return 0 }
        return progress.drillLaps[current.id] ?? 0
    }

    private var followCountdownTotal: Int {
        guard let current else { return 5 }
        let seconds = Int(ceil(Double(max(0, current.endMs - current.startMs)) / 1000.0))
        return max(3, min(10, seconds))
    }

    private func cancelFollowCountdown() {
        followCountdownTask?.cancel()
        followCountdownTask = nil
        followCountdown = nil
    }

    private func startFollowCountdown() {
        guard hundred, step == 3, canTrain, current != nil, currentDrillCount < effectiveDrillTarget else { return }
        cancelFollowCountdown()
        let total = followCountdownTotal
        followCountdown = total
        followCountdownTask = Task { @MainActor in
            for remaining in stride(from: total - 1, through: 0, by: -1) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled {
                    followCountdown = nil
                    return
                }
                followCountdown = remaining > 0 ? remaining : nil
            }
            guard !Task.isCancelled else { return }
            followCountdownTask = nil
            followCountdown = nil
            if canTrain, hundred, step == 3, sentencePassReady {
                confirmDrill()
            }
        }
    }

    private func acceptPlaybackCompletion() {
        guard playbackArmed else { return }
        playbackArmed = false
        loopSentence = false
        guard canTrain else { fullPassReady = false; sentencePassReady = false; return }
        fullPassReady = audio.completedFullPass
        sentencePassReady = !audio.completedFullPass
        if TrainingPolicy.creditSevenLap(track: progress.track, step: progress.step, completedFullPass: audio.completedFullPass) {
            progress.sevenLaps = min(TrainingPolicy.sevenTarget(step: progress.step), progress.sevenLaps + 1)
            persist()
            if progress.sevenLaps >= target { Haptics.success() } else { Haptics.lap() }
        }
        if hundred && step == 4 && audio.completedFullPass {
            let before = progress.blindRounds
            progress.blindRounds = min(TrainingPolicy.blindTarget, before + 1)
            persist()
            if progress.blindRounds >= TrainingPolicy.blindTarget && before < TrainingPolicy.blindTarget {
                completionTitle = "100LS · 97 遍盲跟完成"
                Haptics.success()
                sheet = .completion
            } else { Haptics.lap() }
        }
        if hundred && step == 3 && canTrain && sentencePassReady && currentDrillCount < effectiveDrillTarget {
            startFollowCountdown()
        }
    }
    private func followPosition(_ value: Double) {
        guard preview == nil, playbackArmed, audio.playing, !audio.paused, !loopSentence, fullUnit,
              !(hundred && step == 3),
              let found = sentences.lastIndex(where: { Double($0.startMs) / 1000 <= value }), found != progress.sentence else { return }
        progress.sentence = found; reveal = false; earlyChinese = false
    }
    private func changeSentence(_ delta: Int) {
        guard !isRecordingBusy else { message = "请先结束录音与评分，再切换句子。"; return }
        guard preview == nil, !allowedSentenceIndices.isEmpty else { return }
        let values = allowedSentenceIndices
        let position = values.firstIndex(of: index) ?? (delta > 0 ? -1 : 0)
        let next = values[(position + delta + values.count) % values.count]
        guard next != progress.sentence || values.count == 1 else { return }
        progress.sentence = next
        stopAndClear(); reveal = false; earlyChinese = false; selectedWords = []; interruptionNotice = nil
        manualSentencePlayback = fullUnit
        Haptics.selection()
        persist()
        if canTrain && hasMedia && !holdChinese { play() }
    }
    private func handleLoopCompletion() {
        guard canTrain, hundred, step == 4, loopSentence, let current else { return }
        let key = "blind:\(current.id)"
        progress.drillLaps[key] = min(TrainingPolicy.blindTarget, (progress.drillLaps[key] ?? 0) + 1)
        let before = progress.blindRounds
        progress.blindRounds = min(TrainingPolicy.blindTarget, before + 1)
        persist()
        if progress.blindRounds >= TrainingPolicy.blindTarget && before < TrainingPolicy.blindTarget {
            completionTitle = "100LS · 97 遍盲跟完成"
            Haptics.success()
            sheet = .completion
        } else {
            Haptics.lap()
        }
    }
    private func confirmDrill() {
        guard canTrain, hundred, step == 3, sentencePassReady, let current else { return }
        let before = progress.drillLaps[current.id] ?? 0
        let after = min(effectiveDrillTarget, before + 1)
        progress.drillLaps[current.id] = after
        sentencePassReady = false
        persist()
        updateLiveActivity()
        if after >= effectiveDrillTarget {
            cancelFollowCountdown()
            Haptics.success()
        } else {
            Haptics.lap()
            play()
        }
    }
    private func advance() {
        guard !isRecordingBusy else { message = "请先结束录音与评分。"; return }
        guard canTrain else { message = "预览、无媒体或无字幕不记录训练完成，也不会推进学习阶段。"; return }
        guard !audio.playing, !playbackArmed else { message = "请先完整播放本遍；停止播放不会记完成。"; return }
        if !hundred && target > 0 && progress.sevenLaps < target {
            message = "本阶段还差 \(target - progress.sevenLaps) 遍。请完成完整单元后再进入下一步。"; return
        }
        if hundred {
            if TrainingPolicy.hundredRequiresFullPass(step: step) && !fullPassReady {
                message = "需要完整学习单元实际播放结束，不能用单句替代。"; return
            }
            if step == 3 && sentences.contains(where: { (progress.drillLaps[$0.id] ?? 0) < effectiveDrillTarget }) {
                message = "每句需完成 10 次听说，与最后 97 遍独立计数。"; return
            }
        }
        if !hundred && step == 6 {
            completionTitle = "七步跟读 · 本轮完成"
            persist(); Haptics.success(); sheet = .completion; return
        }
        let finishedName = track.names[progress.step]
        progress.step += 1
        resetStage()
        if !hundred && progress.step == 5, let first = hardSentences.sorted().first { progress.sentence = first }
        persist()
        stageSummaryTitle = "\(finishedName) · 完成"
        stageSummaryDetail = "下一步：第 \(progress.step + 1) 步 · \(track.names[progress.step])"
        Haptics.success()
        sheet = .stageComplete
    }
    private func save(text: String, kind: SavedExpression.Kind, translation: String?) {
        let added = saved.add(kind: kind, text: text, translation: translation, sourceTitle: material.title)
        let feedback = added ? "已加入本机\(kind.title)收藏，不生成 FSRS 排期。" : "空白或重复表达未加入收藏。"
        if sheet == .words || sheet == .glossary { collectionFeedback = feedback } else { message = feedback }
    }
    private func clock(_ value: Double) -> String {
        let seconds = max(0, Int(value.isFinite ? value : 0))
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
    private func sheetTitle(_ value: PracticeSheet) -> String {
        switch value {
        case .stages: return "学习阶段"
        case .words: return "单词与短语"
        case .glossary: return "点词"
        case .stageComplete: return "阶段完成"
        case .completion: return "本轮完成"
        case .rules: return "训练规则"
        case .soe: return "发音评分"
        }
    }
}

private struct FollowCountdownBadge: View {
    let remaining: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(Brand.onPrimary.opacity(0.16))
                    Image(systemName: "timer")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Brand.onPrimary)
                }.frame(width: 30, height: 30)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("跟读倒计时").font(.system(size: 13, weight: .bold))
                    Text("\(remaining)")
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                    Text("秒").font(.system(size: 13, weight: .bold))
                }.foregroundStyle(Brand.onPrimary)
                Spacer(minLength: 8)
                Text("自动确认并重播")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.onPrimary.opacity(0.78))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(
            LinearGradient(colors: [Brand.buttonFill, Brand.hex(0x2AA9E0)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("跟读倒计时 \(remaining) 秒，完成后自动确认并重播")
    }
}

private struct WaveformBars: View {
    @Environment(\.appReduceMotion) private var reduceMotion
    let active: Bool
    private let heights: [CGFloat] = [10, 22, 30, 18, 36, 26, 14, 32, 20, 28, 12, 18]
    var body: some View {
        Group {
            if active && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { timeline in
                    bars(phase: timeline.date.timeIntervalSinceReferenceDate, animated: true)
                }
            } else {
                bars(phase: 0, animated: false)
            }
        }
        .accessibilityHidden(true)
    }
    private func bars(phase: TimeInterval, animated: Bool) -> some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(heights.indices, id: \.self) { index in
                let wave = animated ? (sin(phase * 6.0 + Double(index) * 0.82) + 1) / 2 : 0
                Capsule()
                    .fill(active ? Brand.stageText.opacity(animated ? 0.72 + 0.28 * wave : 1) : Brand.stageSecondary.opacity(0.55))
                    .frame(width: 3, height: heights[index] * (active ? (animated ? 0.55 + 0.6 * wave : 1) : 0.72))
            }
        }
        .frame(height: 36, alignment: .center)
    }
}

/// Inline word wrapping so each word remains a tappable dictionary target.
private struct WordFlowLayout: Layout {
    var spacing: CGFloat = 7
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0; y += rowHeight + lineSpacing; rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        let width = maxWidth.isFinite ? min(widest, maxWidth) : widest
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + lineSpacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
