import SwiftUI

struct ReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var saved: SavedExpressionStore
    @Environment(\.appReduceMotion) private var reduceMotion
    @Binding var tab: AppTab
    @State private var session: ReviewSession?
    @State private var revealed = false
    @State private var source: ReviewCard?
    @State private var demo = false
    @State private var dragOffset: CGSize = .zero

    private let againFill = Brand.hex(0xA94432)
    private let hardFill = Brand.hex(0xB45309)
    private let goodFill = Brand.hex(0x167D6B)

    var body: some View {
        PageScroll(spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("WORDS WORTH KEEPING").font(.caption2.weight(.semibold)).tracking(2).foregroundStyle(Brand.muted)
                Text("复习").pageTitle().foregroundStyle(Brand.ink)
            }
            if let session, session.isFinished {
                finished(session)
            } else if let session, let card = session.current {
                active(session, card)
            } else {
                idle
            }
            Notice(text: "仅本次回顾，非 FSRS 排期；不写入记忆调度、不上传评分，不是到期任务。")
        }
        .navigationTitle("复习").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $source) { card in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Text(card.sourceTitle ?? "未记录来源标题").listTitle().foregroundStyle(Brand.ink)
                        Text(card.text).reviewSentence().foregroundStyle(Brand.ink)
                        Text(card.translation ?? "未记录译文").chineseTranslation().foregroundStyle(Brand.muted)
                        Notice(text: "仅展示保存的来源和表达，不提供虚构的原句音频或录音。关闭后保持当前卡、揭晓与队列状态。")
                    }.pagePadding().padding(.vertical, 12)
                }.background(Brand.paper)
                    .navigationTitle("表达出处").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { source = nil }.frame(minHeight: AppMetrics.touch) } }
            }.presentationDetents([.medium])
        }
    }

    private func finished(_ session: ReviewSession) -> some View {
        PaperCard {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "checkmark.circle").font(.title).foregroundStyle(Brand.green).accessibilityHidden(true)
                Text("这一轮，再熟悉一点。").courseTitle().foregroundStyle(Brand.ink)
                Text("本轮完成：评分 \(session.reviewed) 张，\(session.reinserted) 张稍后再看。")
                    .listSub().foregroundStyle(Brand.muted).lineSpacing(4)
                Button("回到今天") { dismiss(); tab = .today }.buttonStyle(PrimaryButtonStyle())
                Button("重新开始") { begin(demo: demo) }.buttonStyle(SecondaryButtonStyle())
                Button("回到概览") { self.session = nil; revealed = false }.font(.footnote.weight(.medium)).frame(minHeight: AppMetrics.touch)
            }
        }
    }

    private func active(_ session: ReviewSession, _ card: ReviewCard) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("先回忆，再揭晓").footnoteText().foregroundStyle(Brand.muted)
                Spacer()
                Text("还剩 \(session.queue.count) 张 · 已评 \(session.reviewed) 次").footnoteText().foregroundStyle(Brand.muted)
            }
            PaperCard {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Badge(card.kind.title, color: Brand.green)
                        if card.isDemo { Badge("原创示例 · 非本机收藏", color: Brand.muted) }
                        Spacer()
                    }
                    Text(card.text).reviewSentence().foregroundStyle(Brand.ink)
                        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    if revealed {
                        Text(card.translation?.isEmpty == false ? card.translation! : "这条收藏没有释义，可回看原文与出处。")
                            .chineseTranslation().foregroundStyle(Brand.muted)
                    } else {
                        Text("先回忆一下，再评价。").listSub().foregroundStyle(Brand.muted)
                    }
                    HStack {
                        Button("看出处") { source = card }.font(.footnote.weight(.medium)).frame(minHeight: AppMetrics.touch)
                        Spacer()
                    }
                }.frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
            }
            .offset(x: dragOffset.width, y: dragOffset.height)
            .rotationEffect(.degrees(revealed ? Double(dragOffset.width / 20) : 0))
            .gesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { value in guard revealed else { return }; dragOffset = value.translation }
                    .onEnded { value in
                        guard revealed else { return }
                        if value.translation.width < -70 { apply(.again, to: session) }
                        else if value.translation.width > 70 { apply(.good, to: session) }
                        else if value.translation.height < -70 { apply(.hard, to: session) }
                        else { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { dragOffset = .zero } }
                    }
            )
            if revealed {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        rating("不认识", .again, againFill, session)
                        rating("模糊", .hard, hardFill, session)
                        rating("认识", .good, goodFill, session)
                    }
                    VStack(spacing: 10) {
                        rating("不认识", .again, againFill, session)
                        rating("模糊", .hard, hardFill, session)
                        rating("认识", .good, goodFill, session)
                    }
                }
                Text("不认识与模糊会间隔插回本轮，不计算天数或记忆稳定性。")
                    .font(.caption).foregroundStyle(Brand.muted).lineSpacing(3)
                Text("左滑「不认识」· 右滑「认识」· 上滑「模糊」").font(.caption).foregroundStyle(Brand.muted)
            } else {
                Button("揭晓表达") { revealed = true; Haptics.selection() }.buttonStyle(PrimaryButtonStyle())
            }
            Button("结束并回到概览") { self.session = nil; revealed = false; dragOffset = .zero }
                .font(.footnote.weight(.medium)).frame(minHeight: AppMetrics.touch)
        }
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 16) {
            PaperCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("本机表达回顾").listTitle().foregroundStyle(Brand.ink)
                    Text("\(saved.count)").scaledFont(size: 56, weight: .bold, design: .rounded, relativeTo: .largeTitle)
                        .monospacedDigit().foregroundStyle(Brand.green)
                    if saved.items.isEmpty {
                        Text("还没有收藏。在练习页点词、选短语或收藏整句，再回来回顾。")
                            .listSub().foregroundStyle(Brand.muted).lineSpacing(4)
                        Button("用 3 条原创句体验回顾") { begin(demo: true) }.buttonStyle(PrimaryButtonStyle())
                    } else {
                        Text("\(saved.count) 条本机表达，按当前收藏建立本轮队列。")
                            .listSub().foregroundStyle(Brand.muted).lineSpacing(4)
                        Button("开始本机回顾") { begin(demo: false) }.buttonStyle(PrimaryButtonStyle())
                    }
                }
            }
        }
    }

    private func rating(_ title: String, _ value: ReviewRating, _ tone: Color, _ session: ReviewSession) -> some View {
        Button(title) { apply(value, to: session) }
            .buttonStyle(RatingButtonStyle(tone: tone))
            .frame(maxWidth: .infinity)
            .accessibilityLabel(title)
    }
    private func apply(_ value: ReviewRating, to session: ReviewSession) {
        guard revealed else { return }
        Haptics.selection()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { dragOffset = .zero }
        self.session?.rate(value)
        revealed = false
    }
    private func begin(demo: Bool) {
        self.demo = demo
        session = ReviewSession(cards: demo ? ReviewCard.demo : saved.items.map(ReviewCard.init(expression:)))
        revealed = false; dragOffset = .zero
    }
}
