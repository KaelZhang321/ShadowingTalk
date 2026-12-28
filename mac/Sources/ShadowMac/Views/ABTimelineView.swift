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
                            let localX = max(0, min(w, v.location.x))
                            let r = min(1, max(0, Double(localX / max(1, w))))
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
        if minMs > 0 {
            let rel = max(0, absMs - minMs) / 1000
            return String(format: "%d:%02d", rel / 60, rel % 60)
        }
        return Fmt.fmtMs(absMs)
    }
}

/// AB 循环控制行（对齐参考 player_ab_timeline.dart）：
/// - 上排：本轮 m:ss.d + 本轮进度条（只在 [A,B) 内 seek，不修改 AB 边界）+ 区间长 + 轮次；
/// - 中排：全片双圆点轨道，A / B 蓝色手柄可独立拖动预览边界（松手按新边界循环）；
/// - 下排：全片 A … — B … + 回到 A 退出循环（exitLoopAtStart）。
struct StageABRows: View {
    @ObservedObject var session: PracticeSession
    @ObservedObject var player: SegmentPlayer
    @State private var roundDragRatio: Double?

    var body: some View {
        if let a = session.abA, let b = session.abB, b > a {
            let length = Double(b - a)
            let rawElapsed = min(length, max(0, player.currentAbsMs - Double(a)))
            let elapsed = roundDragRatio.map { $0 * length } ?? rawElapsed
            let frac = elapsed / length

            VStack(spacing: 4) {
                // 本轮循环进度（可点击/拖动，只在本轮内定位）
                HStack(spacing: 8) {
                    Text("本轮 \(Fmt.fmtTenths(Int(elapsed)))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.brandGreenDark)
                        .frame(width: 88, alignment: .leading)
                    GeometryReader { geo in
                        let w = geo.size.width
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(hex: 0xCBD5E1)).frame(height: 4)
                            Capsule().fill(Theme.brandGreen).frame(width: max(4, CGFloat(frac) * w), height: 4)
                            Circle().fill(Theme.brandGreenDark).frame(width: 9, height: 9)
                                .offset(x: min(max(0, CGFloat(frac) * w - 4.5), max(0, w - 9)))
                        }
                        .contentShape(Rectangle().inset(by: -7))
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { v in
                                    let r = min(1, max(0, Double(v.location.x / max(1, w))))
                                    roundDragRatio = r
                                    session.scrubTimeline(toMs: a + Int(r * length))
                                }
                                .onEnded { _ in roundDragRatio = nil }
                        )
                    }
                    .frame(height: 16)
                    Text(Fmt.fmtTenths(b - a))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(hex: 0x475569))
                    Text("第 \(player.loopIteration + 1) 轮")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 42, alignment: .trailing)
                }

                // 全片双圆点 A/B 手柄轨道
                HStack(spacing: 8) {
                    Text("全片")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                    GeometryReader { geo in
                        let w = geo.size.width
                        let minMs = session.timelineMinMs
                        let maxMs = max(minMs + 1000, session.timelineMaxMs)
                        let span = Double(maxMs - minMs)
                        let af = CGFloat(Double(a - minMs) / span)
                        let bf = CGFloat(Double(b - minMs) / span)
                        let ax = min(max(0, af * w), max(0, w - 40))
                        let bx = min(max(max(0, bf * w - 18), ax + 22), max(0, w - 18))

                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(hex: 0xCBD5E1)).frame(height: 5)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color(hex: 0x7DD3FC))
                                .frame(width: max(4, bx - ax + 18), height: 5)
                                .offset(x: ax)

                            abHandle(letter: "A", isStart: true, startOffset: ax, w: w, minMs: minMs, maxMs: maxMs)
                            abHandle(letter: "B", isStart: false, startOffset: bx, w: w, minMs: minMs, maxMs: maxMs)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 24)
                    Button { session.exitLoopAtStart() } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textSecondary)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help("退出 AB 循环并回到 A 点")
                }

                Text("A: \(Fmt.fmtTenths(a)) — B: \(Fmt.fmtTenths(b)) · 拖蓝点微调边界（B 排他）")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    private func abHandle(letter: String, isStart: Bool, startOffset: CGFloat, w: CGFloat, minMs: Int, maxMs: Int) -> some View {
        ZStack {
            Circle().fill(Color.white).frame(width: 18, height: 18)
            Circle().fill(Theme.primaryBlueDark).frame(width: 15, height: 15)
            Text(letter).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
        }
        .shadow(color: Color.black.opacity(0.16), radius: 2, y: 1)
        .offset(x: startOffset)
        .contentShape(Rectangle().inset(by: -6))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let localX = max(0, min(w, startOffset + v.location.x - 9))
                    let r = min(1, max(0, Double(localX / max(1, w))))
                    let ms = minMs + Int(Double(maxMs - minMs) * r)
                    session.previewABHandle(isStart: isStart, newMs: ms)
                }
                .onEnded { _ in
                    session.commitABHandle()
                }
        )
        .help(isStart ? "拖动 A 起点（预览起点）" : "拖动 B 终点（预览终点前一刻）")
    }
}

/// 兼容独立使用场景的紧凑 AB 控制面板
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
