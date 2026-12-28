import SwiftUI
import ShadowCore

/// 参考 PlayerAbTimeline：上排「本轮循环进度」，下排 A–B 双圆点区间滑块 + 操作按钮。
struct ABTimelineBar: View {
    @ObservedObject var session: PracticeSession
    @ObservedObject var player: SegmentPlayer

    @State private var draggingA: Int?
    @State private var draggingB: Int?

    private var minMs: Int { session.timelineMinMs }
    private var maxMs: Int { max(minMs + 500, session.timelineMaxMs) }
    private var spanMs: Double { Double(maxMs - minMs) }

    private var effectiveA: Int { draggingA ?? session.abA ?? session.curSentence?.startMs ?? minMs }
    private var effectiveB: Int { draggingB ?? session.abB ?? session.curSentence?.endMs ?? maxMs }

    private func xPos(_ ms: Int, width: CGFloat) -> CGFloat {
        let r = min(1, max(0, Double(ms - minMs) / spanMs))
        return CGFloat(r) * width
    }
    private func msAtX(_ x: CGFloat, width: CGFloat) -> Int {
        let r = Double(min(1, max(0, x / max(1, width))))
        return minMs + Int((r * spanMs).rounded())
    }

    var body: some View {
        VStack(spacing: 8) {
            // 本轮循环进度（AB 开启）或当前小节位置
            HStack(spacing: 10) {
                if session.abLoopOn, let a = session.abA, let b = session.abB, b > a {
                    let elapsed = Int(min(Double(b - a), max(0.0, player.currentAbsMs - Double(a))))
                    Text("本轮 \(Fmt.fmtTenths(elapsed))")
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.orangeDeep)
                    ProgressView(value: Double(elapsed), total: Double(b - a)).tint(Theme.orange)
                    Text("\(Fmt.fmtTenths(b - a)) · 第 \(player.loopIteration + 1) 轮")
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.orangeDeep)
                } else {
                    let pos = Int(player.currentAbsMs)
                    Text("小节进度 \(Fmt.fmtTenths(max(0, pos - minMs))) / \(Fmt.fmtTenths(maxMs - minMs))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text("点击下方时间轴可拖动定位 · 靠近 A/B 圆点拖动可微调区间")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer()
            }

            // 主可点击/可拖动时间轴（无 AB 或位置定位共用）
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10)).frame(height: 8)
                    // 当前句高亮底色
                    if let s = session.curSentence {
                        let cx0 = xPos(s.startMs, width: w)
                        let cx1 = max(cx0 + 3, xPos(s.endMs, width: w))
                        Capsule().fill(Theme.teal.opacity(0.24))
                            .frame(width: cx1 - cx0, height: 10)
                            .offset(x: cx0)
                    }
                    // AB 激活区间
                    if session.abA != nil || draggingA != nil {
                        let ax0 = xPos(effectiveA, width: w)
                        let ax1 = max(ax0 + 4, xPos(effectiveB, width: w))
                        Capsule().fill(Theme.orange.opacity(session.abLoopOn ? 0.85 : 0.45))
                            .frame(width: ax1 - ax0, height: 10)
                            .offset(x: ax0)
                    }
                    // 播放头游标
                    let px = xPos(Int(player.currentAbsMs), width: w)
                    RoundedRectangle(cornerRadius: 2).fill(Theme.orangeDeep)
                        .frame(width: 3, height: 22)
                        .offset(x: min(max(0, px - 1.5), w - 3))

                    if session.abA != nil || draggingA != nil {
                        rangeHandle(label: "A", color: Theme.orangeDeep, x: xPos(effectiveA, width: w))
                    }
                    if session.abB != nil || draggingB != nil {
                        rangeHandle(label: "B", color: Theme.orangeDeep, x: xPos(effectiveB, width: w))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let hitMs = msAtX(value.location.x, width: w)
                            // 接近已有 A/B 手柄时优先拖手柄，否则拖动播放位置
                            let hasRange = session.abA != nil || draggingA != nil
                            if hasRange {
                                let dA = abs(hitMs - effectiveA)
                                let dB = abs(hitMs - effectiveB)
                                let tol = max(120, Int(spanMs * 0.05))
                                if dA <= tol && dA <= dB {
                                    draggingA = max(minMs, min(hitMs, effectiveB - 200))
                                    return
                                } else if dB <= tol && dB < dA {
                                    draggingB = min(maxMs, max(hitMs, effectiveA + 200))
                                    return
                                }
                            }
                            session.scrubTimeline(toMs: hitMs)
                        }
                        .onEnded { value in
                            let endA = draggingA ?? session.abA
                            let endB = draggingB ?? session.abB
                            if draggingA != nil || draggingB != nil, let a = endA, let b = endB {
                                session.updateABRange(a: a, b: b)
                            }
                            draggingA = nil; draggingB = nil
                            _ = value
                        }
                )
            }
            .frame(height: 28)

            HStack(spacing: 10) {
                Text("全片 A \(Fmt.fmtTenths(effectiveA)) — B \(Fmt.fmtTenths(effectiveB))")
                    .font(.caption.monospacedDigit()).foregroundStyle(session.abLoopOn ? Theme.orangeDeep : .secondary)
                Button("设 A") { session.markPlayheadAsA() }.buttonStyle(.bordered).controlSize(.small).help("快捷键 [")
                Button("设 B") { session.markPlayheadAsB() }.buttonStyle(.bordered).controlSize(.small).help("快捷键 ]")
                Button(session.abLoopOn ? "退出 AB 循环 (A)" : "开启 AB 循环 (A)") {
                    session.toggleABLoop()
                }.buttonStyle(.borderedProminent).tint(session.abLoopOn ? Theme.teal : Theme.orange).controlSize(.small)

                Toggle("单句循环", isOn: Binding(get: { session.loopCurrentSentence }, set: { v in
                    session.loopCurrentSentence = v
                    session.player.stopRepeat()
                    if session.abLoopOn { session.stopABLoop() }
                    if v { session.playFreeCurrent() }
                })).toggleStyle(.checkbox).font(.caption)
                Spacer()
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 11).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.stroke))
    }

    private func rangeHandle(label: String, color: Color, x: CGFloat) -> some View {
        ZStack {
            Circle().fill(color).frame(width: 18, height: 18)
            Text(label).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
        }
        .offset(x: x - 9, y: 5)
        .allowsHitTesting(false)
    }
}
