import SwiftUI
import ShadowCore

/// 多词选择操作条：少于 2 个词时提示继续选或查单词；≥2 个词时提供区间试听、加入短语库、短语讲解。
struct PhraseSelectionBar: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: PracticeSession
    let sentence: Sentence

    var body: some View {
        let sel = session.phraseSelection
        let phrase = session.selectedPhraseText(in: sentence)
        let isSaved = !phrase.isEmpty && app.isPhraseSaved(english: phrase, vid: session.course.id, startMs: phraseStartMs)

        VStack(alignment: .leading, spacing: 5) {
            if sel.count == 1 {
                HStack(spacing: 8) {
                    Image(systemName: "hand.point.up.left.fill").font(.system(size: 11)).foregroundStyle(Theme.primaryBlueDark)
                    Text("已选 1 个词「\(phrase)」· 再点句中另一个词组成短语（单词默认只进生词本）")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Spacer(minLength: 4)
                    Button("查看该单词") {
                        session.selectedWord = WordCardContext(raw: phrase, ctxS: sentence,
                                                               ctxSi: sel.sentenceIndex ?? session.P.s,
                                                               ctxWi: sel.sorted.first ?? 0, autoSpeak: true)
                    }
                    .toyOutline(Theme.primaryBlueDark, fontSize: 10.5)
                    Button("取消") { session.clearPhraseSelection() }
                        .buttonStyle(.plain).font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.textSecondary)
                }
            } else if sel.count >= 2 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "text.badge.plus").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                        Text(phrase).font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                            .lineLimit(1).truncationMode(.tail)
                        Text(sessionPhraseGloss(phrase))
                            .font(.system(size: 12, weight: .bold)).foregroundStyle(Color(hex: 0x0E8C8C))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("已选 \(sel.count) 词").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    }
                    HStack(spacing: 8) {
                        Button { session.playSelectedPhraseAudio() } label: {
                            Label("试听这段", systemImage: "play.circle.fill")
                        }
                        .toyOutline(Theme.primaryBlueDark, fontSize: 10.5)

                        Button {
                            session.toggleSaveSelectedPhrase()
                        } label: {
                            Label(isSaved ? "移出短语库" : "加入短语库", systemImage: isSaved ? "checkmark" : "plus")
                        }
                        .toyPrimary(isSaved ? Theme.brandGreenDark : Theme.brandGreen, fontSize: 11)

                        Button { session.openSelectedPhraseCard() } label: {
                            Label("词卡 / AI 解析", systemImage: "sparkles")
                        }
                        .toyOutline(Theme.brandGreenDark, fontSize: 10.5)

                        Spacer(minLength: 4)
                        Button("清空选择") { session.clearPhraseSelection() }
                            .buttonStyle(.plain).font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11).fill(Color(hex: 0xF0FDFA)))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color(hex: 0x99F6E4), lineWidth: 1))
    }

    private var phraseStartMs: Int {
        let idx = session.phraseSelection.sorted.first ?? 0
        let words = sentence.words
        guard idx >= 0, idx < words.count else { return sentence.startMs }
        return sentence.startMs + words[idx].t
    }

    private func sessionPhraseGloss(_ phrase: String) -> String {
        // 1 词时不显示成短语释义，只有多词时显示整体中文
        let g = LessonBuilder.phraseGloss(deck: app.deck, text: phrase)
        return g.isEmpty ? "整组理解，避免逐词直译" : "= \(g)"
    }
}
