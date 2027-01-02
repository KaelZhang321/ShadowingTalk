import SwiftUI

/// Parrot Shadowing 2.2 — FSRS-6 Scientific Spaced Review & Free Review
struct ReviewView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case fsrs = "今日到期 (FSRS)"
        case all = "全部自由回顾"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var saved: SavedExpressionStore
    @EnvironmentObject private var srs: FSRS6Store
    @Environment(\.appReduceMotion) private var reduceMotion
    @Binding var tab: AppTab
    @State private var mode: Mode = .fsrs
    @State private var session: ReviewSession?
    @State private var revealed = false
    @State private var source: ReviewCard?
    @State private var demo = false
    @State private var dragOffset: CGSize = .zero
    @State private var dragThresholdCrossed = false
    @State private var isDismissingCard = false
    private let speechOwner = UUID()
    private let swipeThreshold: CGFloat = 76

    private var dragIntent: (rating: ReviewRating, title: String, color: Color, strength: Double)? {
        guard revealed else { return nil }
        let dx = dragOffset.width
        let dy = dragOffset.height
        if abs(dx) >= abs(dy) && abs(dx) > 18 {
            let strength = min(1, Double((abs(dx) - 18) / (swipeThreshold - 18)))
            return dx < 0
                ? (.again, "不认识", Brand.red, strength)
                : (.good, "认识", Brand.success, strength)
        } else if dy < -18 && abs(dy) > abs(dx) {
            let strength = min(1, Double((abs(dy) - 18) / (swipeThreshold - 18)))
            return (.hard, "模糊", Brand.amber, strength)
        }
        return nil
    }

    private var dragProgress: Double {
        guard revealed else { return 0 }
        let dist = max(abs(dragOffset.width), max(0, -dragOffset.height))
        return min(1, Double(dist / swipeThreshold))
    }

    var body: some View {
        PageScroll(spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(mode == .fsrs ? "FSRS-6 SPACED REVIEW" : "FREE REVIEW")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.8)
                    .foregroundStyle(Brand.cyan)
                Text("科学复习与回顾")
                    .pageTitle()
                    .foregroundStyle(Brand.ink)
            }
            if session == nil {
                SlidingPillBar(
                    items: Mode.allCases,
                    selection: mode,
                    activeFill: Brand.buttonFill,
                    inactiveFill: Brand.surface2,
                    scrollable: false,
                    spacing: 8
                ) { nextMode in
                    mode = nextMode
                } label: { item, selected in
                    Text(item.rawValue)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selected ? Brand.onPrimary : Brand.muted)
                        .frame(minHeight: 38)
                }
            }
            if let session, session.isFinished {
                finished(session)
            } else if let session, let card = session.current {
                active(session, card)
            } else {
                idle
            }
            Notice(text: mode == .fsrs
                   ? "已接入 21 参数 FSRS-6 记忆曲线算法（目标保留率 90%），评分结果与 Mac / 服务端同步。"
                   : "自由回顾模式不影响 FSRS 记忆排期，适合随时全量刷词巩固。")
        }
        .navigationTitle("表达回顾")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { srs.syncWithSavedExpressions(saved.items, tombstones: saved.deletedTombstones) }
        .onDisappear { NaturalSpeechService.shared.stop(owner: speechOwner) }
        .sheet(item: $source) { card in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(card.sourceTitle ?? "未记录来源").listTitle().foregroundStyle(Brand.ink)
                        Text(card.text).reviewSentence().foregroundStyle(Brand.ink)
                        Text(card.translation ?? "未记录译文").chineseTranslation().foregroundStyle(Brand.muted)
                    }.pagePadding().padding(.vertical, 12)
                }
                .background(PageBackdrop())
                .navigationTitle("表达出处")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { source = nil } } }
            }
            .presentationDetents([.medium])
        }
    }

    private func finished(_ session: ReviewSession) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 38))
                .foregroundStyle(Brand.success)
            Text("本轮回顾完成")
                .pageTitle()
                .foregroundStyle(Brand.ink)
            Text("共评 \(session.reviewed) 张，其中 \(session.reinserted) 张重看巩固。")
                .listSub()
                .foregroundStyle(Brand.muted)
            Button("回到首页") { dismiss(); tab = .today }.buttonStyle(PrimaryButtonStyle())
            Button("再来一轮") { begin(demo: demo) }.buttonStyle(SecondaryButtonStyle())
        }
        .floatingPanel(padding: 20, radius: 22)
    }

    private func active(_ session: ReviewSession, _ card: ReviewCard) -> some View {
        let nextCard = session.queue.count > 1 ? session.queue[1] : nil
        let intent = dragIntent

        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("先回忆，再揭晓").footnoteText().foregroundStyle(Brand.muted)
                Spacer()
                HStack(spacing: 4) {
                    Text("剩余")
                    RollingNumberText(text: "\(session.queue.count)", countsDown: true)
                    Text("· 已评")
                    RollingNumberText(text: "\(session.reviewed)")
                }
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Brand.cyan)
            }

            ZStack {
                // Underneath next card (dnd-kit spatial handoff: rises into place as top card moves)
                if let nextCard {
                    VStack(alignment: .leading, spacing: 14) {
                        Badge(nextCard.kind.title, color: Brand.muted)
                        Text(nextCard.text)
                            .reviewSentence()
                            .foregroundStyle(Brand.ink)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
                    .floatingPanel(padding: 20, radius: 22)
                    .scaleEffect(0.94 + dragProgress * 0.06)
                    .offset(y: 12 - dragProgress * 12)
                    .opacity(0.45 + dragProgress * 0.55)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }

                // Active draggable review card
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Badge(card.kind.title, color: Brand.cyan)
                        if card.isDemo { Badge("示例", color: Brand.muted) }
                        if let intent {
                            Badge(intent.title, color: intent.color)
                                .opacity(intent.strength)
                                .scaleEffect(0.92 + intent.strength * 0.08)
                        }
                        Spacer()
                        Button {
                            NaturalSpeechService.shared.speak(card.text, language: "en-US", owner: speechOwner)
                            Haptics.selection()
                        } label: {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Brand.cyan)
                                .frame(width: 34, height: 34)
                                .background(Brand.selection, in: Circle())
                        }
                        .buttonStyle(PressScaleButtonStyle(scale: 0.94))
                        .accessibilityLabel("朗读本条表达")
                        Button("出处") { source = card }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Brand.cyan)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        Text(card.text)
                            .reviewSentence()
                            .foregroundStyle(Brand.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                        if revealed {
                            Divider().overlay(Brand.line)
                            Text(card.translation?.isEmpty == false ? card.translation! : "暂无译文，可查看出处。")
                                .chineseTranslation()
                                .foregroundStyle(Brand.muted)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        } else {
                            Text("轻触卡片或下方按钮揭晓释义")
                                .font(.system(size: 13))
                                .foregroundStyle(Brand.muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !revealed else { return }
                        withAnimation(AppMotion.smoothMorph(reduceMotion)) { revealed = true }
                        Haptics.selection()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
                .floatingPanel(padding: 20, radius: 22, accent: intent?.color)
                .offset(x: dragOffset.width, y: dragOffset.height)
                .rotationEffect(.degrees(revealed ? Double(dragOffset.width / 24) : 0))
                .opacity(isDismissingCard ? 0 : 1)
                .animation(AppMotion.smoothMorph(reduceMotion), value: revealed)
                .gesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            guard revealed, !isDismissingCard else { return }
                            dragOffset = value.translation
                            let dist = max(abs(value.translation.width), max(0, -value.translation.height))
                            let crossed = dist >= swipeThreshold
                            if crossed && !dragThresholdCrossed {
                                dragThresholdCrossed = true
                                Haptics.lap()
                            } else if !crossed && dragThresholdCrossed {
                                dragThresholdCrossed = false
                            }
                        }
                        .onEnded { value in
                            guard revealed, !isDismissingCard else { return }
                            dragThresholdCrossed = false
                            if value.translation.width <= -swipeThreshold {
                                flingAndApply(.again, target: CGSize(width: -240, height: value.translation.height), to: session)
                            } else if value.translation.width >= swipeThreshold {
                                flingAndApply(.good, target: CGSize(width: 240, height: value.translation.height), to: session)
                            } else if value.translation.height <= -swipeThreshold {
                                flingAndApply(.hard, target: CGSize(width: value.translation.width, height: -220), to: session)
                            } else {
                                withAnimation(AppMotion.springSettle(reduceMotion)) { dragOffset = .zero }
                            }
                        }
                )
            }
            .padding(.bottom, nextCard != nil ? 10 : 0)

            if revealed {
                let intervals = (mode == .fsrs && !card.isDemo) ? srs.previewIntervals(for: card.id) : [:]
                HStack(spacing: 10) {
                    rating("不认识", interval: intervals[.again], .again, Brand.red, session)
                    rating("模糊", interval: intervals[.hard], .hard, Brand.amber, session)
                    rating("认识", interval: intervals[.good], .good, Brand.success, session)
                }
                Text("左滑不认识 · 上滑模糊 · 右滑认识")
                    .font(.system(size: 11))
                    .foregroundStyle(Brand.muted)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                Button("揭晓释义") {
                    withAnimation(AppMotion.smoothMorph(reduceMotion)) { revealed = true }
                    Haptics.selection()
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            Button("结束本轮") { self.session = nil; revealed = false; dragOffset = .zero; dragThresholdCrossed = false; isDismissingCard = false }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.muted)
                .frame(maxWidth: .infinity, minHeight: 40)
        }
    }

    private var idle: some View {
        let dueCards = srs.dueCards()
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                RollingNumberText(text: "\(mode == .fsrs ? dueCards.count : saved.count)")
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.cyan)
                Text(mode == .fsrs ? "张今日待复习" : "条全部收藏")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Brand.muted)
            }
            if saved.items.isEmpty {
                Text("还没有收藏表达。在跟读页点击单词或收藏整句后，会自动进入 FSRS-6 记忆队列。")
                    .listSub().foregroundStyle(Brand.muted).lineSpacing(4)
                Button("体验 3 条示例句") { begin(demo: true) }.buttonStyle(PrimaryButtonStyle())
            } else if mode == .fsrs {
                if dueCards.isEmpty {
                    Text("今日到期的 FSRS 卡片已全部复习完成！你仍可切换到「全部自由回顾」随时巩固。")
                        .listSub().foregroundStyle(Brand.success).lineSpacing(4)
                    Button("进入全部自由回顾") {
                        mode = .all
                        begin(demo: false)
                    }.buttonStyle(SecondaryButtonStyle())
                } else {
                    Text("共有 \(dueCards.count) 张到期表达（总收藏 \(saved.count) 条），按 FSRS-6 遗忘曲线自动排期。")
                        .listSub().foregroundStyle(Brand.muted).lineSpacing(4)
                    Button("开始 FSRS 科学复习") { begin(demo: false) }.buttonStyle(PrimaryButtonStyle())
                }
            } else {
                Text("共 \(saved.count) 条收藏，按当前收藏建立自由回顾队列（不改动 FSRS 间隔）。")
                    .listSub().foregroundStyle(Brand.muted).lineSpacing(4)
                Button("开始自由回顾") { begin(demo: false) }.buttonStyle(PrimaryButtonStyle())
            }
        }
        .floatingPanel(padding: 20, radius: 22)
    }

    private func rating(_ title: String, interval: String?, _ value: ReviewRating, _ tone: Color, _ session: ReviewSession) -> some View {
        Button {
            apply(value, to: session)
        } label: {
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                if let interval {
                    Text(interval)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .opacity(0.85)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(RatingButtonStyle(tone: tone))
        .frame(maxWidth: .infinity)
    }

    private func flingAndApply(_ value: ReviewRating, target: CGSize, to session: ReviewSession) {
        guard revealed, !isDismissingCard else { return }
        NaturalSpeechService.shared.stop(owner: speechOwner)
        if reduceMotion {
            apply(value, to: session)
            return
        }
        isDismissingCard = true
        Haptics.selection()
        withAnimation(.timingCurve(0.20, 0.80, 0.20, 1.0, duration: 0.16)) {
            dragOffset = target
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 155_000_000)
            dragOffset = .zero
            isDismissingCard = false
            recordRatingIfNeeded(value)
            self.session?.rate(value)
            revealed = false
        }
    }

    private func apply(_ value: ReviewRating, to session: ReviewSession) {
        guard revealed else { return }
        NaturalSpeechService.shared.stop(owner: speechOwner)
        Haptics.selection()
        withAnimation(AppMotion.springSettle(reduceMotion)) { dragOffset = .zero }
        recordRatingIfNeeded(value)
        self.session?.rate(value)
        revealed = false
    }

    private func recordRatingIfNeeded(_ value: ReviewRating) {
        guard mode == .fsrs, let card = session?.current, !card.isDemo else { return }
        srs.rate(cardKey: card.id, rating: SrsRating(from: value))
    }

    private func begin(demo: Bool) {
        self.demo = demo
        if demo {
            session = ReviewSession(cards: ReviewCard.demo)
        } else if mode == .fsrs {
            srs.syncWithSavedExpressions(saved.items, tombstones: saved.deletedTombstones)
            session = ReviewSession(cards: srs.dueCards().map { $0.toReviewCard() })
        } else {
            session = ReviewSession(cards: saved.items.map(ReviewCard.init(expression:)))
        }
        revealed = false; dragOffset = .zero; dragThresholdCrossed = false; isDismissingCard = false
    }
}
