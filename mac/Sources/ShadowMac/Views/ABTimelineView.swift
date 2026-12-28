import SwiftUI
import ShadowCore

/// 嵌入舞台毛玻璃控制条的进度轨道（参考 player_video_panel 底部细进度条 + 绿色圆点手柄）
struct StageScrubBar: View {
    @ObservedObject var session: PracticeSession
    @ObservedObject var player: SegmentPlayer
    @State private var localDragMs: Int?

    private var minMs: Int { session.timelineMinMs }
    private var maxMs: Int { max(minMs + 500, session.timelineMaxMs) }

    var body: some View {
        let displayMs = localDragMs ?? Int(player.currentAbsMs)
        let clamped = min(maxMs, max(minMs, displayMs))
        let frac = Double(clamped - minMs) / Double(maxMs - minMs)

        HStack(spacing: 10) {
            Text(timeLabel(max(minMs, min(maxMs, displayMs))))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(hex: 0x475569))
                .frame(width: 42, alignment: .leading)

            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: 0xCBD5E1).opacity(0.8)).frame(height: 5)
                    Capsule().fill(Theme.brandGreen).frame(width: max(5, CGFloat(frac) * w), height: 5)
                    Circle().fill(Theme.brandGreen)
                        .frame(width: 13, height: 13)
                        .shadow(color: Color.black.opacity(0.18), radius: 2, y: 1)
                        .offset(x: min(max(0, CGFloat(frac) * w - 6.5), max(0, w - 13)))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle().inset(by: -10))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            let r = min(1, max(0, Double(v.location.x / max(1, w))))
                            let target = minMs + Int(Double(maxMs - minMs) * r)
                            localDragMs = target
                            session.scrubTimeline(toMs: target)
                        }
                        .onEnded { _ in localDragMs = nil }
                )
            }
            .frame(height: 20)

            Text(Fmt.fmtMs(maxMs))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Color(hex: 0x475569))
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func timeLabel(_ absMs: Int) -> String {
        // 时间轴显示小节内相对位置（对齐参考 00:00 起），若区间从 0 开始即原时间
        if minMs > 0 {
            let rel = max(0, absMs - minMs) / 1000
            return String(format: "%d:%02d", rel / 60, rel % 60)
        }
        return Fmt.fmtMs(absMs)
    }
}

/// 嵌入控制条的 AB 循环状态行（参考 ab-loop.jpg：本轮 m:ss.d 进度条 + 全片 A … — B …）
struct StageABRows: View {
    @ObservedObject var session: PracticeSession
    @ObservedObject var player: SegmentPlayer

    var body: some View {
        if let a = session.abA, let b = session.abB, b > a {
            VStack(spacing: 5) {
                HStack(spacing: 8) {
                    let elapsed = min(Double(b - a), max(0, player.currentAbsMs - Double(a)))
                    Text("本轮 \(Fmt.fmtTenths(Int(elapsed)))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.brandGreenDark)
                    ProgressView(value: elapsed, total: Double(b - a))
                        .tint(Theme.brandGreen)
                        .frame(height: 4)
                    Text(Fmt.fmtTenths(b - a))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(hex: 0x475569))
                    Text("第 \(player.loopIteration + 1) 轮")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
                HStack(spacing: 5) {
                    Text("全片 A \(Fmt.fmtTenths(a)) — B \(Fmt.fmtTenths(b))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                    if session.abLoopOn {
                        Image(systemName: "repeat")
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.brandGreen)
                    }
                    Button {
                        session.clearABRange()
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("清除 AB 区间")
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }
}

/// 兼容独立使用场景的紧凑 AB 控制面板（供需要完整面板时调用）
struct ABTimelineBar: View {
    @ObservedObject var session: PracticeSession
    @ObservedObject var player: SegmentPlayer

    var body: some View {
        VStack(spacing: 8) {
            StageABRows(session: session, player: player)
            StageScrubBar(session: session, player: player)
            HStack(spacing: 8) {
                Button("设 A") { session.markPlayheadAsA() }.toyOutline(fontSize: 12)
                Button("设 B") { session.markPlayheadAsB() }.toyOutline(fontSize: 12)
                Button(session.abLoopOn ? "退出 AB 循环" : "开启 AB 循环") { session.toggleABLoop() }
                    .toyPrimary(fontSize: 12)
                Spacer()
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.borderGray))
    }
}
