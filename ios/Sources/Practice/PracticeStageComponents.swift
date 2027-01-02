import SwiftUI

// MARK: - Interactive Stage Timeline (PRD §7.3)

struct StageTimelineView: View {
    let track: LearningTrack
    let currentStep: Int
    let isPreview: Bool
    let onSelectStep: (Int) -> Void

    @Environment(\.appReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 5) {
                ForEach(track.names.indices, id: \.self) { idx in
                    let reached = idx <= currentStep
                    let isCurrent = idx == currentStep
                    Button {
                        Haptics.selection()
                        onSelectStep(idx)
                    } label: {
                        Capsule()
                            .fill(reached ? track.color : Brand.line)
                            .frame(height: isCurrent ? 5 : 3)
                            .shadow(color: isCurrent ? track.color.opacity(0.4) : .clear, radius: 4, y: 1)
                            .frame(maxWidth: .infinity, minHeight: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("第 \(idx + 1) 步 \(track.names[idx])，点按预览")
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.85), value: currentStep)

            HStack {
                Text(String(format: "STEP %02d / %02d", currentStep + 1, track.names.count))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.4)
                    .monospacedDigit()
                    .foregroundStyle(track.color)
                Spacer()
                if isPreview {
                    Badge("预览模式", color: Brand.amber)
                } else {
                    Text(track.names[currentStep])
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Brand.tertiary)
                }
            }
        }
    }
}

// MARK: - Isolated High-Frequency Seekable Playback Slider (Only this leaf observes PlaybackClock!)

struct PracticeSeekSlider: View {
    @ObservedObject var clock: PlaybackClock
    let rangeStart: Double
    let rangeEnd: Double
    let trackColor: Color
    let disabled: Bool
    let onSeek: (Double) -> Void

    @State private var dragFraction: Double? = nil
    @Environment(\.appReduceMotion) private var reduceMotion

    private var isDragging: Bool { dragFraction != nil }
    private var span: Double { max(0.05, rangeEnd - rangeStart) }
    private var liveFraction: Double {
        if let dragFraction { return dragFraction }
        return min(1, max(0, (clock.position - rangeStart) / span))
    }
    private var displayElapsed: Double {
        if let dragFraction { return dragFraction * span }
        return max(0, clock.position - rangeStart)
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(Self.formatClock(displayElapsed))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(isDragging ? trackColor : Brand.tertiary)
                .frame(minWidth: 38, alignment: .leading)

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let clampedF = max(0, min(1, liveFraction))
                let filled = clampedF * width
                let thumbSize: CGFloat = isDragging ? 20 : 11
                let thumbX = max(0, min(width - thumbSize, filled - thumbSize / 2))
                let bubbleX = max(24, min(width - 24, filled))

                ZStack(alignment: .leading) {
                    // Floating Liquid-Glass time lens bubble while scrubbing
                    if isDragging {
                        Text(Self.formatClock(displayElapsed))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(Brand.ink)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Brand.surface.opacity(0.96), in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.55), trackColor.opacity(0.45)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 0.9
                                )
                            )
                            .shadow(color: Brand.floatShadow, radius: 8, y: 3)
                            .position(x: bubbleX, y: -12)
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }

                    Capsule()
                        .fill(Brand.line)
                        .frame(height: isDragging ? 7 : 4)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [trackColor.opacity(0.85), trackColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: filled, height: isDragging ? 7 : 4)

                    // Liquid-Glass inspired specular thumb lens
                    ZStack {
                        Circle()
                            .fill(isDragging ? Brand.surface.opacity(0.95) : trackColor)
                        if isDragging {
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [Color.white.opacity(0.65), trackColor.opacity(0.22)],
                                        center: .topLeading,
                                        startRadius: 1,
                                        endRadius: 12
                                    )
                                )
                            Circle()
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.9), trackColor],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 2
                                )
                        }
                    }
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: trackColor.opacity(isDragging ? 0.42 : 0.25), radius: isDragging ? 7 : 3, y: 1)
                    .offset(x: thumbX)
                }
                .frame(height: 24)
                .contentShape(Rectangle())
                .allowsHitTesting(!disabled)
                .animation(AppMotion.springSettle(reduceMotion), value: isDragging)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard !disabled else { return }
                            let wasDragging = dragFraction != nil
                            let f = min(1, max(0, value.location.x / width))
                            dragFraction = f
                            if !wasDragging { Haptics.lap() }
                        }
                        .onEnded { value in
                            guard !disabled else { dragFraction = nil; return }
                            let f = min(1, max(0, value.location.x / width))
                            dragFraction = nil
                            onSeek(rangeStart + f * span)
                            Haptics.selection()
                        }
                )
            }
            .frame(height: 24)

            Text(Self.formatClock(max(0, rangeEnd - rangeStart)))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(Brand.tertiary)
                .frame(minWidth: 38, alignment: .trailing)
        }
        .padding(.horizontal, 6)
        .opacity(disabled ? 0.5 : 1)
    }

    static func formatClock(_ value: Double) -> String {
        let seconds = max(0, Int(value.isFinite ? value : 0))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - Isolated High-Frequency Kinetic Centered Subtitle Leaf (Only this leaf observes PlaybackClock!)

struct KineticSentenceView: View {
    private struct WordToken: Identifiable {
        let id: Int
        let text: String
        let hints: [Material.PronunciationChange]
        let underlineColor: Color?
    }

    @ObservedObject var clock: PlaybackClock
    let sentence: Material.Sentence
    let isPlaying: Bool
    let onTapWord: (String, [Material.PronunciationChange]) -> Void

    private let hasTimings: Bool
    private let tokens: [WordToken]

    @Environment(\.appReduceMotion) private var reduceMotion

    init(
        clock: PlaybackClock,
        sentence: Material.Sentence,
        isPlaying: Bool,
        showAnnotations: Bool,
        onTapWord: @escaping (String, [Material.PronunciationChange]) -> Void
    ) {
        self.clock = clock
        self.sentence = sentence
        self.isPlaying = isPlaying
        self.onTapWord = onTapWord
        let timed = sentence.words?.isEmpty == false
        self.hasTimings = timed
        let rawWords = timed ? (sentence.words ?? []).map(\.w) : sentence.text.split(separator: " ").map(String.init)
        self.tokens = rawWords.enumerated().map { idx, word in
            let hints = showAnnotations ? sentence.changes(for: word) : []
            let underline: Color? = {
                guard let primary = hints.first?.type else { return nil }
                if primary.contains("连读") { return Brand.liaison }
                if primary.contains("弱读") { return Brand.amber }
                return Brand.violet
            }()
            return WordToken(id: idx, text: word, hints: hints, underlineColor: underline)
        }
    }

    private var activeWordIndex: Int? {
        guard isPlaying, hasTimings else { return nil }
        let posMs = Int(clock.position * 1000)
        // Guard against stale timestamps during sentence switch so words never flash grey or mis-highlight.
        guard posMs >= sentence.startMs - 40, posMs <= sentence.endMs + 200 else { return nil }
        return sentence.wordIndex(atMilliseconds: max(0, posMs - sentence.startMs))
    }

    var body: some View {
        let activeWord = activeWordIndex

        WordFlowLayout(spacing: 2, lineSpacing: 8, alignment: .center) {
            ForEach(tokens) { token in
                let isActive = activeWord == token.id
                let isPlayed = activeWord.map { token.id < $0 } ?? false
                Button {
                    onTapWord(token.text, token.hints)
                } label: {
                    wordLabel(token, active: isActive, played: isPlayed)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查词 \(token.text)")
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(sentence.text)
    }

    /// Geometry-invariant word pill: constant font weight and padding prevent any line re-wrapping or visual jump.
    private func wordLabel(_ token: WordToken, active: Bool, played: Bool) -> some View {
        let textColor: Color = active ? Brand.cyan : (played ? Brand.ink.opacity(0.54) : Brand.ink)
        return VStack(spacing: 2) {
            Text(token.text)
                .englishSentence(max: 40)
                .foregroundStyle(textColor)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? Brand.selection : Color.clear)
                )
                .scaleEffect(active ? 1.02 : 1.0)
                .animation(AppMotion.word(reduceMotion), value: active)
                .fixedSize(horizontal: true, vertical: false)
            if let underline = token.underlineColor {
                Capsule()
                    .fill(underline)
                    .frame(height: 2.2)
                    .padding(.horizontal, 4)
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Isolated High-Frequency Record Mic Orb Leaf (Only this leaf observes RecorderMeter!)

struct RecordMicButtonLeaf: View {
    @ObservedObject var meter: RecorderMeter
    let isRecording: Bool
    let isEvaluating: Bool
    let disabled: Bool
    let onPressBegan: () -> Void
    let onPressEnded: () -> Void
    let onAccessibilityToggle: () -> Void

    var body: some View {
        ZStack {
            if isRecording {
                Circle()
                    .stroke(Brand.red.opacity(0.32), lineWidth: 4)
                    .frame(width: 64, height: 64)
                    .scaleEffect(1 + meter.meterLevel * 0.24)
            }
            Circle()
                .fill(isRecording ? Brand.red : Brand.surface2)
                .frame(width: 54, height: 54)
                .overlay(Circle().stroke(isRecording ? Color.clear : Brand.line, lineWidth: 0.75))
            if isEvaluating {
                ProgressView().controlSize(.small).tint(Brand.violet)
            } else {
                Image(systemName: "mic.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isRecording ? Color.white : Brand.red)
            }
        }
        .frame(width: 60, height: 60)
        .contentShape(Circle())
        .opacity(isEvaluating ? 0.6 : ((!isRecording && disabled) ? 0.35 : 1))
        .allowsHitTesting(!isEvaluating && (isRecording || !disabled))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in onPressBegan() }
                .onEnded { _ in onPressEnded() }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(isRecording ? "录音中，松开评分" : "按住录音并评分")
        .accessibilityAction(named: "单句录音", onAccessibilityToggle)
    }
}

// MARK: - Open-Canvas Floating Audio Core Centerpiece (Zero 10Hz/16Hz redraws on container!)

struct PracticeOpenStageCenterpiece: View {
    let clock: PlaybackClock
    let meter: RecorderMeter
    let track: LearningTrack
    let step: Int
    let coreState: AudioCoreState
    let rangeStart: Double
    let rangeEnd: Double
    var compact: Bool = false

    let sevenLaps: Int
    let sevenTarget: Int
    let drillDone: Int
    let drillTarget: Int
    let drillCountdown: Int?
    let drillCountdownTotal: Int
    let drillNotice: String?
    let blindRounds: Int
    let sentenceBlindCount: Int
    let blindSections: [Material.Section]
    let selectedBlindSectionId: String?
    let selectedBlindSectionRounds: Int
    let isRecordingBusy: Bool
    let onTapCore: () -> Void
    let onCancelEvaluation: () -> Void
    let onSelectDrillTarget: (Int) -> Void
    let onSelectBlindSection: (String?) -> Void

    @Environment(\.appReduceMotion) private var reduceMotion

    private var isHundredDrill: Bool { track == .hundred && step == 3 }
    private var isHundredBlind97: Bool { track == .hundred && step == 4 }

    var body: some View {
        VStack(spacing: 12) {
            if coreState == .recording || coreState == .analyzing {
                LiveRecordingCoreLeaf(
                    meter: meter,
                    coreState: coreState,
                    diameter: compact ? 138 : 186,
                    onCancelEvaluation: onCancelEvaluation
                )
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            } else if isHundredDrill {
                drillLoopHero
            } else if isHundredBlind97 {
                blind97Hero
            } else {
                standardAudioCoreHero
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: coreState)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: drillCountdown != nil)
    }

    private var standardAudioCoreHero: some View {
        VStack(spacing: 6) {
            if track == .seven && sevenTarget > 0 {
                Button(action: onTapCore) {
                    AudioCoreView(
                        state: coreState,
                        trackColor: track.color,
                        progress: Double(min(sevenLaps, sevenTarget)) / Double(sevenTarget),
                        micLevel: 0,
                        diameter: compact ? 132 : 176,
                        visualStyle: StageVisualStyle.forStage(track: track, step: step),
                        centerValue: "\(min(sevenLaps, sevenTarget))",
                        centerUnit: "/\(sevenTarget)",
                        centerCaption: "LAPS"
                    )
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.96))
                .accessibilityLabel("播放或暂停")
            } else {
                LivePlaybackCoreLeaf(
                    clock: clock,
                    rangeStart: rangeStart,
                    rangeEnd: rangeEnd,
                    coreState: coreState,
                    trackColor: track.color,
                    diameter: compact ? 132 : 176,
                    visualStyle: StageVisualStyle.forStage(track: track, step: step),
                    onTapCore: onTapCore
                )
            }
            Text(statusSubtitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Brand.muted)
        }
    }

    private var drillLoopHero: some View {
        let target = max(drillTarget, 1)
        let fraction = min(max(Double(drillDone) / Double(target), 0), 1)
        let percent = Int((fraction * 100).rounded())
        let isGoalMet = drillDone >= target
        let currentRound = min(drillDone + 1, target)

        return VStack(spacing: 12) {
            if let remaining = drillCountdown {
                let cdFraction = Double(remaining) / Double(max(drillCountdownTotal, 1))
                AudioCoreView(
                    state: .playing,
                    trackColor: Brand.cyan,
                    progress: cdFraction,
                    micLevel: 0,
                    diameter: compact ? 138 : 182,
                    centerValue: String(format: "%02d", remaining),
                    centerValueCountsDown: true,
                    centerCaption: "第 \(currentRound)/\(target) 遍"
                )
                HStack(spacing: 6) {
                    Image(systemName: "waveform.and.mic")
                        .font(.system(size: 12, weight: .bold))
                    Text("跟读第 \(currentRound) / \(target) 遍 · 倒计时结束自动下一遍")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(Brand.cyan)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Brand.selection, in: Capsule())
            } else {
                Button(action: onTapCore) {
                    AudioCoreView(
                        state: isGoalMet && coreState == .idle ? .completed : coreState,
                        trackColor: isGoalMet ? Brand.success : Brand.violet,
                        progress: fraction,
                        micLevel: 0,
                        diameter: compact ? 136 : 180,
                        centerValue: "\(drillDone)",
                        centerUnit: "/\(target)",
                        centerCaption: isGoalMet ? "已完成" : "\(percent)% LOOPS"
                    )
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.96))
                .accessibilityLabel("播放或暂停本句")

                if isGoalMet {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text(drillNotice ?? "本句已完成 \(drillDone) / \(target) 遍 · 再点播放仅单遍重听")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(Brand.success)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Brand.success.opacity(0.12), in: Capsule())
                } else if coreState == .playing {
                    HStack(spacing: 6) {
                        Circle().fill(Brand.violet).frame(width: 6, height: 6)
                        Text("正在播放第 \(currentRound) / \(target) 遍 · 播完后跟读")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Brand.violet)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Brand.violetLight, in: Capsule())
                } else {
                    Text(drillDone == 0 ? "已选 \(target) 遍 · 点播放自动读满 \(target) 遍后停止" : "已完成 \(drillDone) / \(target) 遍 · 还差 \(target - drillDone) 遍")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.muted)
                }
            }

            SlidingPillBar(
                items: TrainingPolicy.drillTargetOptions,
                selection: drillTarget,
                activeFill: Brand.violet,
                inactiveFill: Brand.surface,
                showInactiveBorder: true,
                scrollable: false,
                spacing: 8,
                disabled: isRecordingBusy,
                onSelect: onSelectDrillTarget
            ) { value, active in
                Text("\(value) 遍")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(active ? Color.white : Brand.muted)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 34)
            }
            .frame(maxWidth: 320)
        }
    }

    private var blind97Hero: some View {
        let fraction = min(max(Double(blindRounds) / Double(TrainingPolicy.blindTarget), 0), 1)
        let selectedSectionIndex = selectedBlindSectionId.flatMap { id in blindSections.firstIndex(where: { $0.id == id }) }
        let selectedSection = selectedSectionIndex.map { blindSections[$0] }

        return VStack(spacing: 12) {
            Button(action: onTapCore) {
                AudioCoreView(
                    state: coreState,
                    trackColor: Brand.violet,
                    progress: fraction,
                    micLevel: 0,
                    diameter: compact ? 138 : 184,
                    centerValue: "\(blindRounds)",
                    centerUnit: "/97",
                    centerCaption: "BLIND ROUNDS"
                )
            }
            .buttonStyle(PressScaleButtonStyle(scale: 0.96))
            .accessibilityLabel("播放或暂停 97 遍盲跟")

            if let idx = selectedSectionIndex, let sec = selectedSection {
                Text("第 \(idx + 1) 段「\(sec.title)」· 本段已练 \(selectedBlindSectionRounds) 遍 · 当前句 \(sentenceBlindCount) 遍")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Brand.violet)
                    .lineLimit(1)
                    .multilineTextAlignment(.center)
            } else {
                Text("全文模式 · 当前句已循环 \(sentenceBlindCount) / 97 遍")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Brand.violet)
            }

            if blindSections.count > 1 {
                let options: [String] = ["__all__"] + blindSections.map(\.id)
                let currentChoice = selectedBlindSectionId ?? "__all__"
                SlidingPillBar(
                    items: options,
                    selection: currentChoice,
                    activeFill: Brand.violet,
                    inactiveFill: Brand.surface,
                    showInactiveBorder: true,
                    scrollable: true,
                    spacing: 8,
                    disabled: isRecordingBusy
                ) { chosen in
                    onSelectBlindSection(chosen == "__all__" ? nil : chosen)
                } label: { item, selected in
                    let title: String = {
                        if item == "__all__" { return "全文" }
                        if let idx = blindSections.firstIndex(where: { $0.id == item }) {
                            return "第 \(idx + 1) 段"
                        }
                        return "分段"
                    }()
                    Text(title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(selected ? Color.white : Brand.secondaryInk)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                }
            }
        }
    }

    private var statusSubtitle: String {
        switch coreState {
        case .playing: return "正在播放 · 专注听辨语调"
        case .looping: return "单句循环中"
        case .paused: return "已暂停 · 点播放原地继续"
        case .completed: return "本阶段已达标"
        default:
            if track == .seven && sevenTarget > 0 {
                let rem = max(0, sevenTarget - sevenLaps)
                return rem > 0 ? "还需完整跟读 \(rem) 遍" : "已达标，可进入下一阶段"
            }
            return track.hints[step]
        }
    }
}

/// Only this minimal leaf observes 16Hz `RecorderMeter` during active recording/analyzing.
private struct LiveRecordingCoreLeaf: View {
    @ObservedObject var meter: RecorderMeter
    let coreState: AudioCoreState
    let diameter: CGFloat
    let onCancelEvaluation: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            AudioCoreView(
                state: coreState,
                trackColor: coreState == .analyzing ? Brand.violet : Brand.red,
                progress: coreState == .analyzing ? 0.72 : Double(max(0.15, meter.meterLevel)),
                micLevel: meter.meterLevel,
                diameter: diameter,
                animateProgress: false,
                centerValue: coreState == .recording ? PracticeSeekSlider.formatClock(meter.elapsed) : nil,
                centerCaption: coreState == .recording ? "RECORDING" : nil
            )
            Text(coreState == .analyzing ? "AI 发音分析中…" : "正在录音 · 松开麦克风结束并评分")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(coreState == .analyzing ? Brand.violet : Brand.red)
            if coreState == .analyzing {
                Button("取消评测", action: onCancelEvaluation)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Brand.muted)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Brand.surface2, in: Capsule())
                    .buttonStyle(PressScaleButtonStyle(scale: 0.96))
            }
        }
    }
}

/// Only this minimal leaf observes 10Hz `PlaybackClock` on stages whose ring reflects time progress.
private struct LivePlaybackCoreLeaf: View {
    @ObservedObject var clock: PlaybackClock
    let rangeStart: Double
    let rangeEnd: Double
    let coreState: AudioCoreState
    let trackColor: Color
    let diameter: CGFloat
    let visualStyle: StageVisualStyle
    let onTapCore: () -> Void

    private var playbackFraction: Double {
        let span = rangeEnd - rangeStart
        guard span > 0.05 else { return 0 }
        return min(1, max(0, (clock.position - rangeStart) / span))
    }

    var body: some View {
        Button(action: onTapCore) {
            AudioCoreView(
                state: coreState,
                trackColor: trackColor,
                progress: playbackFraction,
                micLevel: 0,
                diameter: diameter,
                visualStyle: visualStyle,
                animateProgress: false
            )
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.96))
        .accessibilityLabel("播放或暂停")
    }
}

// MARK: - Practice Controls Bottom Sheet (PRD §7.8, §16.2, §16.3)

struct PracticeControlsSheet: View {
    let track: LearningTrack
    let speed: Double
    let canFullUnit: Bool
    let fullUnitLabel: String
    let isFullUnitActive: Bool
    let showEnglish: Bool
    let showChinese: Bool
    let hasAnnotations: Bool
    let showAnnotations: Bool
    let allowInfiniteLoop: Bool
    let loopSentence: Bool
    let postureMode: Bool
    let canReset: Bool
    let onSelectSpeed: (Double) -> Void
    let onToggleFullUnit: () -> Void
    let onToggleEnglish: () -> Void
    let onToggleChinese: () -> Void
    let onToggleAnnotations: () -> Void
    let onToggleLoop: () -> Void
    let onTogglePosture: () -> Void
    let onOpenStages: () -> Void
    let onOpenRules: () -> Void
    let onResetStage: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("PLAYBACK SPEED · 播放倍速")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(Brand.tertiary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 8)], spacing: 8) {
                    ForEach(PlayerModel.speeds, id: \.self) { value in
                        let selected = abs(speed - value) < 0.01
                        Button {
                            onSelectSpeed(value)
                            Haptics.selection()
                        } label: {
                            Text(speedText(value))
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(selected ? Brand.onPrimary : Brand.ink)
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(selected ? Brand.buttonFill : Brand.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(PressScaleButtonStyle(scale: 0.96))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("CONTROLS · 训练开关")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(Brand.tertiary)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    if allowInfiniteLoop {
                        controlTile(icon: "repeat", title: "单句循环", active: loopSentence, accent: track.color, action: onToggleLoop)
                    }
                    if canFullUnit {
                        controlTile(icon: "play.rectangle.on.rectangle", title: isFullUnitActive ? "取消\(fullUnitLabel)" : fullUnitLabel, active: isFullUnitActive, accent: track.color, action: onToggleFullUnit)
                    }
                    controlTile(icon: "captions.bubble", title: "英文字幕", active: showEnglish, accent: Brand.cyan, action: onToggleEnglish)
                    controlTile(icon: "character.book.closed", title: "中文字幕", active: showChinese, accent: Brand.cyan, action: onToggleChinese)
                    controlTile(icon: "link", title: "连读标注", active: hasAnnotations && showAnnotations, accent: Brand.liaison, action: onToggleAnnotations)
                    controlTile(icon: "ear", title: "跟读姿势", active: postureMode, accent: Brand.violet, action: onTogglePosture)
                }
            }

            VStack(spacing: 8) {
                Button(action: onOpenStages) {
                    Label("切换阶段 / 轨道", systemImage: "list.bullet")
                }
                .buttonStyle(SecondaryButtonStyle())

                Button(action: onOpenRules) {
                    Label("查看训练规则", systemImage: "doc.text")
                }
                .buttonStyle(SecondaryButtonStyle())

                if canReset {
                    Button(role: .destructive, action: onResetStage) {
                        Label("重置当前阶段", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Brand.red)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Brand.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.98))
                }
            }
        }
    }

    private func controlTile(icon: String, title: String, active: Bool, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(active ? Color.white : accent)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? Color.white : Brand.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(active ? accent : Brand.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(active ? Color.clear : Brand.line, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.97))
    }

    private func speedText(_ v: Double) -> String {
        if v == 1.0 { return "1.0×" }
        if v == 0.5 { return "0.5×" }
        if v == 1.1 { return "1.1×" }
        return String(format: "%.2g×", v)
    }
}
