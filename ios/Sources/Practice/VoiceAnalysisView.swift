import SwiftUI

/// Parrot Shadowing 2.0 — Pronunciation Analysis with Real Waveform Envelope & One-Tap A/B Comparison
struct VoiceAnalysisView: View {
    let evaluation: SOEEvaluation?
    let isPlayingOriginal: Bool
    let originalStart: Double
    let originalEnd: Double
    let originalWaveform: [CGFloat]
    let isPlayingRecording: Bool
    let recordingWaveform: [CGFloat]
    let isABComparing: Bool
    @ObservedObject var playbackClock: PlaybackClock
    @ObservedObject var recorderMeter: RecorderMeter
    let onToggleOriginal: () -> Void
    let onToggleRecording: () -> Void
    let onToggleABCompare: () -> Void
    let onRecordAgain: () -> Void

    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var animatedScore: Double = 0
    @State private var revealedMetrics = false
    @State private var selectedWord: SOEWordResult?

    private var originalProgress: Double {
        guard isPlayingOriginal, originalEnd > originalStart else { return 0 }
        return min(1, max(0, (playbackClock.position - originalStart) / (originalEnd - originalStart)))
    }

    var body: some View {
        if let result = evaluation {
            VStack(alignment: .leading, spacing: 20) {
                scoreHero(result)
                comparisonPanel
                metricsPanel(result)
                if !result.words.isEmpty {
                    wordAnalysisPanel(result)
                }
                let advice = result.practiceAdvice()
                if !advice.isEmpty {
                    advicePanel(advice)
                }
                Button("再录一次", action: onRecordAgain)
                    .buttonStyle(PrimaryButtonStyle())
                Text("评分由腾讯云 SOE-N 实时返回，仅用于练习参考；录音仅发送到你的私人服务，不在本机长期保留。")
                    .font(.system(size: 11))
                    .foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .onAppear {
                if reduceMotion {
                    animatedScore = result.overall
                    revealedMetrics = true
                } else {
                    animatedScore = 0
                    revealedMetrics = false
                    withAnimation(.spring(duration: 0.72, bounce: 0.14)) {
                        animatedScore = result.overall
                    }
                    withAnimation(.spring(duration: 0.62, bounce: 0.12).delay(0.12)) {
                        revealedMetrics = true
                    }
                }
            }
        } else {
            Notice(text: "还没有评分结果，请返回按住麦克风录制本句。")
        }
    }

    // MARK: - Overall Score Ring Hero

    private func scoreHero(_ result: SOEEvaluation) -> some View {
        let tone = scoreColor(result.overall)
        return HStack(spacing: 18) {
            ZStack {
                CircularProgressRing(
                    progress: min(max(animatedScore / 100.0, 0), 1),
                    lineWidth: 10,
                    accent: tone,
                    secondaryAccent: tone.opacity(0.6),
                    showGlow: true
                )
                .frame(width: 104, height: 104)

                VStack(spacing: 1) {
                    RollingNumberText(text: "\(Int(animatedScore.rounded()))")
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(tone)
                    Text(result.grade.isEmpty ? "总分" : result.grade)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Brand.muted)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("综合评分 \(result.overallInt) 分，\(result.grade)")

            VStack(alignment: .leading, spacing: 6) {
                Text("VOICE ANALYSIS")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(Brand.violet)
                Text(result.refText)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                Text("腾讯云 SOE-N · 真实评测")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Brand.muted)
            }
            Spacer(minLength: 0)
        }
        .floatingPanel(padding: 16, radius: 22, accent: tone)
    }

    // MARK: - Real Waveform Comparison + One-Tap A/B Continuous Play

    private var comparisonPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("原声 vs 我的录音")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Brand.ink)
                Spacer()
                Button(action: onToggleABCompare) {
                    HStack(spacing: 5) {
                        Image(systemName: isABComparing ? "stop.fill" : "arrow.left.arrow.right")
                            .font(.system(size: 11, weight: .bold))
                        Text(isABComparing ? "停止连播" : "A/B 连播对比")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(isABComparing ? Color.white : Brand.cyan)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(isABComparing ? Brand.cyan : Brand.selection, in: Capsule())
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.95))
            }

            waveformCompareRow(
                tag: "ORIGINAL",
                title: "课程原声",
                accent: Brand.cyan,
                bars: originalWaveform,
                isPlaying: isPlayingOriginal,
                progress: isPlayingOriginal ? originalProgress : 0,
                action: onToggleOriginal
            )

            waveformCompareRow(
                tag: "YOUR VOICE",
                title: "我的录音",
                accent: Brand.violet,
                bars: recordingWaveform,
                isPlaying: isPlayingRecording,
                progress: isPlayingRecording ? recorderMeter.playbackProgress : 0,
                action: onToggleRecording
            )

            Text("原声试听不计入训练遍数；声波包络来自真实音频采样。")
                .font(.system(size: 11))
                .foregroundStyle(Brand.muted)
        }
        .contentSurface(padding: 14, radius: 18)
    }

    private func waveformCompareRow(
        tag: String,
        title: String,
        accent: Color,
        bars: [CGFloat],
        isPlaying: Bool,
        progress: Double,
        action: @escaping () -> Void
    ) -> some View {
        let displayBars = bars.isEmpty ? Array(repeating: CGFloat(0.28), count: 32) : bars
        return Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(isPlaying ? accent : accent.opacity(0.14))
                    Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(isPlaying ? Color.white : accent)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(tag)
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.2)
                            .foregroundStyle(accent)
                        Text("· \(title)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Brand.ink)
                        Spacer()
                        Text(isPlaying ? "播放中" : "试听")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isPlaying ? accent : Brand.muted)
                    }
                    // Real audio waveform envelope with live playhead sweep!
                    HStack(alignment: .center, spacing: 2.5) {
                        ForEach(displayBars.indices, id: \.self) { idx in
                            let normPos = Double(idx) / Double(max(displayBars.count - 1, 1))
                            let filled = isPlaying && normPos <= progress
                            Capsule()
                                .fill(filled ? accent : accent.opacity(bars.isEmpty ? 0.25 : 0.34))
                                .frame(maxWidth: .infinity)
                                .frame(height: max(4, displayBars[idx] * 26))
                        }
                    }
                    .frame(height: 26)
                }
            }
            .padding(12)
            .background(isPlaying ? accent.opacity(0.10) : Brand.surface2.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isPlaying ? accent.opacity(0.55) : Brand.line, lineWidth: isPlaying ? 1 : 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.98))
        .accessibilityLabel("\(title)，\(isPlaying ? "正在播放，点按停止" : "点按播放")")
    }

    // MARK: - Real Tencent SOE Metrics

    private func metricsPanel(_ result: SOEEvaluation) -> some View {
        HStack(spacing: 10) {
            metricCard("准确度", value: result.accuracy, accent: Brand.cyan)
            metricCard("流利度", value: result.fluency, accent: Brand.violet)
            metricCard("完整度", value: result.completion, accent: Brand.success)
        }
    }

    private func metricCard(_ title: String, value: Double, accent: Color) -> some View {
        let shownValue = revealedMetrics ? value : 0
        let fraction = min(max(shownValue / 100.0, 0), 1)
        return VStack(alignment: .leading, spacing: 8) {
            RollingNumberText(text: "\(Int(shownValue.rounded()))")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(Brand.ink)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Brand.surface2)
                    Capsule().fill(accent).frame(width: max(4, fraction * geo.size.width))
                }
            }
            .frame(height: 4)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Brand.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentSurface(padding: 12, radius: 14)
    }

    // MARK: - Word-Level Analysis

    private func wordAnalysisPanel(_ result: SOEEvaluation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("逐词发音分析")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Brand.ink)
                Spacer()
                Text("点按单词查看详情")
                    .font(.system(size: 11))
                    .foregroundStyle(Brand.muted)
            }

            WordFlowLayout(spacing: 7, lineSpacing: 7) {
                ForEach(result.words) { word in
                    let color = wordColor(word)
                    let shown = word.word.isEmpty ? word.refWord : word.word
                    let isSelected = selectedWord?.id == word.id
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                            selectedWord = isSelected ? nil : word
                        }
                        Haptics.selection()
                    } label: {
                        VStack(spacing: 2) {
                            Text(shown)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(color)
                            Text(word.needsPractice ? "\(Int(word.accuracy.rounded())) · \(word.tagLabel)" : "\(Int(word.accuracy.rounded()))")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(color.opacity(0.9))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(color.opacity(isSelected ? 0.22 : 0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(isSelected ? color : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(shown)，\(Int(word.accuracy.rounded())) 分，\(word.tagLabel)")
                }
            }

            if let selectedWord {
                let color = wordColor(selectedWord)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(selectedWord.word.isEmpty ? selectedWord.refWord : selectedWord.word)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Brand.ink)
                        Badge(selectedWord.tagLabel, color: color)
                        Spacer()
                        Text("准确 \(Int(selectedWord.accuracy.rounded())) · 流利 \(Int(selectedWord.fluency.rounded()))")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Brand.muted)
                    }
                    if !selectedWord.phones.isEmpty {
                        Text("音素：" + selectedWord.phones.map { "\($0.phone)(\(Int($0.accuracy.rounded())))" }.joined(separator: " "))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Brand.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .background(Brand.surface2.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .transition(.opacity)
            }
        }
        .contentSurface(padding: 14, radius: 18)
    }

    // MARK: - Practice Advice

    private func advicePanel(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("改进建议")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Brand.ink)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(Brand.cyan).frame(width: 5, height: 5).padding(.top, 6)
                    Text(line)
                        .font(.system(size: 13))
                        .foregroundStyle(Brand.ink)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .contentSurface(padding: 14, radius: 18)
    }

    private func scoreColor(_ score: Double) -> Color {
        if score >= 85 { return Brand.success }
        if score >= 70 { return Brand.cyan }
        if score >= 55 { return Brand.amber }
        return Brand.red
    }

    private func wordColor(_ word: SOEWordResult) -> Color {
        switch word.colorKey {
        case "green": return Brand.success
        case "red": return Brand.red
        case "gray": return Brand.muted
        default: return Brand.amber
        }
    }
}
