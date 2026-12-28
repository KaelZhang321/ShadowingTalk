import SwiftUI
import ShadowCore

/// 全文阅读器（参考 full-transcript-reader）：整段连续阅读、词下释义开关、逐词点击查词、点句原声播放。
struct FullTranscriptPanel: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: PracticeSession
    @ObservedObject private var player: SegmentPlayer

    @State private var showGloss: Bool = true
    @State private var filter = ""
    @State private var scrollNonce = 0

    init(session: PracticeSession) {
        self.session = session
        _player = ObservedObject(wrappedValue: session.player)
        _showGloss = State(initialValue: true)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Toggle("词下释义", isOn: $showGloss).toggleStyle(.checkbox).font(.callout)
                    .onChange(of: showGloss) { v in
                        app.prefs.readerShowGloss = v
                        app.savePrefs()
                    }
                Spacer()
                Button { session.adjustFontSize(-2) } label: { Text("A-") }.buttonStyle(.bordered).controlSize(.small)
                Button { session.adjustFontSize(2) } label: { Text("A+") }.buttonStyle(.bordered).controlSize(.small)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
                TextField("筛选句子…", text: $filter).textFieldStyle(.plain).font(.callout)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.stroke))
            .padding(.horizontal, 12).padding(.bottom, 8)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(session.sentences.enumerated()), id: \.offset) { idx, s in
                            if filter.trimmingCharacters(in: .whitespaces).isEmpty || s.text.localizedCaseInsensitiveContains(filter) {
                                lineCard(idx, s)
                                    .id(idx)
                            }
                        }
                    }.padding(10)
                }
                .onAppear {
                    showGloss = app.prefs.readerShowGloss
                    proxy.scrollTo(session.P.s, anchor: .top)
                }
                .onChange(of: scrollNonce) { _ in
                    withAnimation { proxy.scrollTo(session.P.s, anchor: .top) }
                }
            }

            HStack {
                Text("未收录词下方显示「·」").font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Button("回到当前句") {
                    scrollNonce += 1
                }.buttonStyle(.link).font(.caption)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .background(Theme.surface2.opacity(0.6))
    }

    private func lineCard(_ idx: Int, _ s: Sentence) -> some View {
        let isCur = session.P.s == idx
        let absElapsed = player.currentAbsMs - Double(s.startMs)
        let activeWord = (isCur && player.isPlaying) ? s.wordIndexAt(elapsedMs: absElapsed) : -1
        let wordFont = min(26, max(16, session.fontSize - (showGloss ? 4 : 5)))

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Button {
                    session.playFromTranscript(idx)
                } label: {
                    Label("\(idx + 1) · \(Fmt.fmtMs(s.startMs))", systemImage: player.isPlaying && isCur ? "speaker.wave.2.fill" : "play.circle.fill")
                        .font(.caption.weight(.semibold))
                }.buttonStyle(.borderless).foregroundStyle(Theme.orangeDeep)

                Spacer()
                Button("AB") { session.loopSentenceAB(idx) }
                    .buttonStyle(.borderless).font(.caption).foregroundStyle(Theme.teal).help("循环播放这一句")
                Button("精讲") { session.openLessonForSentence(idx) }
                    .buttonStyle(.borderless).font(.caption).foregroundStyle(Theme.violet)
                Button {
                    session.P.s = idx
                    session.toggleCurrentSentencePhrase()
                } label: {
                    Image(systemName: app.isPhraseSaved(english: s.text, vid: session.course.id, startMs: s.startMs) ? "star.fill" : "star")
                        .font(.caption)
                }.buttonStyle(.borderless).foregroundStyle(Theme.amber)
            }

            if showGloss {
                FlowLayout(spacing: 6, rowSpacing: 9) {
                    ForEach(Array(s.words.enumerated()), id: \.offset) { wi, w in
                        let gloss = LessonBuilder.wordGloss(deck: app.deck, token: w.w)
                        let hot = wi == activeWord
                        Button {
                            session.tapWord(w.w, wordIdx: wi, sentIdx: idx, sentence: s)
                        } label: {
                            VStack(spacing: 2) {
                                Text(w.w)
                                    .font(.system(size: wordFont, weight: hot ? .bold : .medium))
                                    .foregroundStyle(hot ? Color.white : Color.primary)
                                Text(gloss.isEmpty ? "·" : gloss)
                                    .font(.system(size: max(10, wordFont * 0.5)))
                                    .foregroundStyle(hot ? Color.white.opacity(0.92) : (gloss.isEmpty ? Color.secondary.opacity(0.45) : Color(hex: 0xB2541B)))
                            }
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 6).fill(hot ? Theme.orange : Color.clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                FlowLayout(spacing: 4, rowSpacing: 6) {
                    ForEach(Array(s.words.enumerated()), id: \.offset) { wi, w in
                        let hot = wi == activeWord
                        Button {
                            session.tapWord(w.w, wordIdx: wi, sentIdx: idx, sentence: s)
                        } label: {
                            Text(w.w)
                                .font(.system(size: wordFont + 3, weight: hot ? .bold : .regular))
                                .foregroundStyle(hot ? Color.white : Color.primary)
                                .padding(.horizontal, 3).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 5).fill(hot ? Theme.orange : Color.clear))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(isCur ? Theme.orange.opacity(0.08) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isCur ? Theme.orange.opacity(0.35) : Color.clear))
    }
}
