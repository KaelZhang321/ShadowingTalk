import ActivityKit
import SwiftUI
import WidgetKit

private let nexusBackground = Color(red: 0.027, green: 0.047, blue: 0.078)
private let nexusSurface = Color(red: 0.063, green: 0.094, blue: 0.141)
private let nexusCyan = Color(red: 0.333, green: 0.784, blue: 0.961)
private let nexusText = Color(red: 0.949, green: 0.961, blue: 0.980)
private let nexusMuted = Color(red: 0.549, green: 0.608, blue: 0.702)
private let nexusRed = Color(red: 1.000, green: 0.478, blue: 0.478)

private func statusText(isPlaying: Bool, isRecording: Bool) -> String {
    if isRecording { return "录音中" }
    if isPlaying { return "播放中" }
    return "已暂停"
}

private func statusColor(isPlaying: Bool, isRecording: Bool) -> Color {
    if isRecording { return nexusRed }
    if isPlaying { return nexusCyan }
    return nexusMuted
}

struct LockScreenLiveActivityView: View {
    let context: ActivityViewContext<ShadowingActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle().fill(nexusCyan.opacity(0.16))
                    Image(systemName: context.state.isRecording ? "mic.fill" : "waveform")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(context.state.isRecording ? nexusRed : nexusCyan)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.courseTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(nexusText)
                        .lineLimit(1)
                    Text("\(context.attributes.trackTitle) · \(context.state.stepTitle)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(nexusMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Text("\(context.state.sentenceIndex) / \(context.state.sentenceTotal)")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(nexusCyan)
            }
            Text(context.state.sentenceText)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(nexusText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let translation = context.state.translation, !translation.isEmpty {
                Text(translation)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(nexusMuted)
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                ProgressView(value: max(0, min(1, context.state.progress)))
                    .tint(nexusCyan)
                Text(statusText(isPlaying: context.state.isPlaying, isRecording: context.state.isRecording))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(statusColor(isPlaying: context.state.isPlaying, isRecording: context.state.isRecording))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(nexusBackground)
    }
}

struct ShadowingLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShadowingActivityAttributes.self) { context in
            LockScreenLiveActivityView(context: context)
                .activityBackgroundTint(nexusBackground)
                .activitySystemActionForegroundColor(nexusCyan)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: context.state.isRecording ? "mic.fill" : "waveform")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(context.state.isRecording ? nexusRed : nexusCyan)
                        Text(context.attributes.courseTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(nexusText)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.sentenceIndex) / \(context.state.sentenceTotal)")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(nexusCyan)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.sentenceText)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(nexusText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 8) {
                            ProgressView(value: max(0, min(1, context.state.progress)))
                                .tint(nexusCyan)
                            Text(statusText(isPlaying: context.state.isPlaying, isRecording: context.state.isRecording))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(statusColor(isPlaying: context.state.isPlaying, isRecording: context.state.isRecording))
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.isRecording ? "mic.fill" : (context.state.isPlaying ? "waveform" : "pause.fill"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(context.state.isRecording ? nexusRed : nexusCyan)
            } compactTrailing: {
                Text("\(context.state.sentenceIndex)/\(context.state.sentenceTotal)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(nexusCyan)
            } minimal: {
                Image(systemName: context.state.isRecording ? "mic.fill" : "waveform")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(context.state.isRecording ? nexusRed : nexusCyan)
            }
            .keylineTint(nexusCyan)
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
