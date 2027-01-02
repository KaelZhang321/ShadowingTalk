import ActivityKit
import SwiftUI
import WidgetKit

// Parrot Shadowing 2.0 Live Activity Palette
private let laBackground = Color(red: 0.027, green: 0.035, blue: 0.055) // #07090E
private let laCyan = Color(red: 0.333, green: 0.839, blue: 1.000)       // #55D6FF
private let laViolet = Color(red: 0.573, green: 0.471, blue: 1.000)     // #9278FF
private let laRed = Color(red: 1.000, green: 0.400, blue: 0.482)        // #FF667B
private let laText = Color(red: 0.945, green: 0.957, blue: 0.976)       // #F1F4F9
private let laMuted = Color(red: 0.545, green: 0.592, blue: 0.678)      // #8B97AD

private func trackAccent(trackTitle: String) -> Color {
    trackTitle == "100LS" ? laViolet : laCyan
}

private func statusLabel(isPlaying: Bool, isRecording: Bool) -> String {
    if isRecording { return "录音中" }
    if isPlaying { return "播放中" }
    return "已暂停"
}

private func statusTint(isPlaying: Bool, isRecording: Bool, accent: Color) -> Color {
    if isRecording { return laRed }
    if isPlaying { return accent }
    return laMuted
}

struct LockScreenLiveActivityView: View {
    let context: ActivityViewContext<ShadowingActivityAttributes>

    var body: some View {
        let accent = trackAccent(trackTitle: context.attributes.trackTitle)
        let tint = statusTint(isPlaying: context.state.isPlaying, isRecording: context.state.isRecording, accent: accent)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle().fill(tint.opacity(0.18))
                    Image(systemName: context.state.isRecording ? "mic.fill" : (context.state.isPlaying ? "waveform" : "pause.fill"))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(tint)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.courseTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(laText)
                        .lineLimit(1)
                    Text(context.state.stepTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(laMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Text("\(context.state.sentenceIndex) / \(context.state.sentenceTotal)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
            }

            if !context.state.sentenceText.isEmpty {
                Text(context.state.sentenceText)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(laText)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                ProgressView(value: max(0, min(1, context.state.progress)))
                    .tint(tint)
                Text(statusLabel(isPlaying: context.state.isPlaying, isRecording: context.state.isRecording))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(laBackground)
    }
}

struct ShadowingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShadowingActivityAttributes.self) { context in
            let accent = trackAccent(trackTitle: context.attributes.trackTitle)
            LockScreenLiveActivityView(context: context)
                .activityBackgroundTint(laBackground)
                .activitySystemActionForegroundColor(accent)
        } dynamicIsland: { context in
            let accent = trackAccent(trackTitle: context.attributes.trackTitle)
            let tint = statusTint(isPlaying: context.state.isPlaying, isRecording: context.state.isRecording, accent: accent)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: context.state.isRecording ? "mic.fill" : "waveform")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(tint)
                        Text(context.attributes.courseTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(laText)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.sentenceIndex) / \(context.state.sentenceTotal)")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.stepTitle)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(laMuted)
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            ProgressView(value: max(0, min(1, context.state.progress)))
                                .tint(tint)
                            Text(statusLabel(isPlaying: context.state.isPlaying, isRecording: context.state.isRecording))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(tint)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.isRecording ? "mic.fill" : (context.state.isPlaying ? "waveform" : "pause.fill"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint)
            } compactTrailing: {
                Text("\(context.state.sentenceIndex)/\(context.state.sentenceTotal)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
            } minimal: {
                Image(systemName: context.state.isRecording ? "mic.fill" : "waveform")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint)
            }
            .keylineTint(tint)
            .widgetURL(URL(string: "shadowingtalk://practice"))
        }
    }
}

@main
struct ShadowingLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        ShadowingLiveActivityWidget()
    }
}
