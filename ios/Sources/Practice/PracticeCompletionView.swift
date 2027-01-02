import SwiftUI

/// Parrot Shadowing 2.0 — Animated Training Completion Summary (Real Metrics Only)
struct PracticeCompletionView: View {
    let title: String
    let courseTitle: String
    let track: LearningTrack
    let sessionSeconds: Int
    let sentenceCount: Int
    let roundsCompleted: Int?
    let latestSOEScore: Int?
    let onSaveAndExit: () -> Void
    let onStay: () -> Void

    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var ringProgress: Double = 0
    @State private var showDetails = false

    private var formattedDuration: String {
        let mins = sessionSeconds / 60
        let secs = sessionSeconds % 60
        return mins > 0 ? "\(mins) 分 \(secs) 秒" : "\(secs) 秒"
    }

    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                CircularProgressRing(
                    progress: ringProgress,
                    lineWidth: 10,
                    accent: Brand.success,
                    secondaryAccent: track.color,
                    showGlow: true
                )
                .frame(width: 118, height: 118)

                Image(systemName: "checkmark")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundStyle(Brand.success)
                    .scaleEffect(showDetails ? 1 : 0.6)
                    .opacity(showDetails ? 1 : 0)
            }
            .padding(.top, 12)

            VStack(spacing: 6) {
                Badge(track.title, color: track.color)
                Text(title)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.ink)
                    .multilineTextAlignment(.center)
                Text(courseTitle)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Brand.muted)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                statBox(label: "本次时长", value: showDetails ? formattedDuration : "0 秒")
                statBox(label: "句子数", value: showDetails ? "\(sentenceCount) 句" : "0 句")
                if let rounds = roundsCompleted {
                    statBox(label: "完成遍数", value: showDetails ? "\(rounds) 遍" : "0 遍")
                } else if let score = latestSOEScore {
                    statBox(label: "最近评分", value: showDetails ? "\(score) 分" : "0 分")
                }
            }
            .opacity(showDetails ? 1 : 0)
            .offset(y: showDetails ? 0 : 12)

            VStack(spacing: 10) {
                Button("保存并返回", action: onSaveAndExit)
                    .buttonStyle(PrimaryButtonStyle(accent: track == .hundred ? Brand.violet : nil))
                Button("留在本页继续", action: onStay)
                    .buttonStyle(SecondaryButtonStyle())
            }
            .opacity(showDetails ? 1 : 0)

            Text("本次训练记录保存在本机；跨端同步与 FSRS 排期尚未启用。")
                .font(.system(size: 11))
                .foregroundStyle(Brand.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            if reduceMotion {
                ringProgress = 1
                showDetails = true
            } else {
                withAnimation(.spring(response: 0.75, dampingFraction: 0.82)) {
                    ringProgress = 1
                }
                withAnimation(.easeOut(duration: 0.45).delay(0.25)) {
                    showDetails = true
                }
            }
        }
    }

    private func statBox(label: String, value: String) -> some View {
        VStack(spacing: 4) {
            RollingNumberText(text: value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(Brand.ink)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Brand.muted)
        }
        .frame(maxWidth: .infinity)
        .contentSurface(padding: 12, radius: 14)
    }
}
