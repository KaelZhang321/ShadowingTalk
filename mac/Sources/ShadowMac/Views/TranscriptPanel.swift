import SwiftUI
import ShadowCore

/// 全文阅读器（对齐参考 full-transcript-reader.png）：
/// 绿色 Switch 开关释义、当前句浅绿底 + 左 4px 绿竖条、单词均匀铺开、当前词白底绿框圆角高亮。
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
            HStack(spacing: 10) {
                if session.subMode != .chinese && session.subMode != .hidden {
                    Toggle("释义", isOn: $showGloss)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                        .toggleStyle(.switch)
                        .tint(Theme.brandGreen)
                        .onChange(of: showGloss) { v in
                            app.prefs.readerShowGloss = v
                            app.savePrefs()
                        }

                    Button {
                        session.togglePhraseSelectionMode()
                    } label: {
                        Label(session.phraseSelection.modeEnabled ? "退出选短语" : "选短语", systemImage: "text.badge.plus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(session.phraseSelection.modeEnabled ? Color.white : Theme.primaryBlueDark)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(session.phraseSelection.modeEnabled ? Theme.primaryBlue : Color(hex: 0xEFF6FF)))
                    }
                    .buttonStyle(.plain)
                    .help("开启后依次点击两个词，选中其间的连续多词短语（也可按住 Shift 点击首尾词）")
                } else {
                    Text(session.subMode == .chinese ? "仅显示中文字幕（第2遍核对）" : "当前阶段字幕已隐藏")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                }

                Spacer()

                Button { session.adjustFontSize(-2) } label: {
                    Text("Aa").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .background(Circle().fill(Color.white))
                .overlay(Circle().strokeBorder(Theme.brandGreen.opacity(0.55), lineWidth: 1.2))

                Button { session.adjustFontSize(2) } label: {
                    Image(systemName: "textformat.size.larger").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .background(Circle().fill(Theme.greenTint))
                .help("放大字号")
            }
            .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 8)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
                TextField("筛选句子…", text: $filter).textFieldStyle(.plain).font(.caption)
                if !filter.isEmpty {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").font(.caption) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 9).fill(Theme.softGray))
            .padding(.horizontal, 10).padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(session.sentences.enumerated()), id: \.offset) { idx, s in
                            if filter.trimmingCharacters(in: .whitespaces).isEmpty || s.text.localizedCaseInsensitiveContains(filter) {
                                lineBlock(idx, s)
                                    .id(idx)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 12)
                }
                .onAppear {
                    showGloss = app.prefs.readerShowGloss
                    proxy.scrollTo(session.displaySentenceIndex, anchor: .center)
                }
                .onChange(of: scrollNonce) { _ in
                    withAnimation { proxy.scrollTo(session.displaySentenceIndex, anchor: .center) }
                }
                .onChange(of: session.displaySentenceIndex) { newVal in
                    withAnimation(.easeOut(duration: 0.22)) { proxy.scrollTo(newVal, anchor: .center) }
                }
            }

            if session.phraseSelection.count > 0 {
                let si = min(max(0, session.phraseSelection.sentenceIndex ?? 0), max(0, session.sentences.count - 1))
                if session.sentences.indices.contains(si) {
                    PhraseSelectionBar(session: session, sentence: session.sentences[si])
                        .environmentObject(app)
                        .padding(.horizontal, 10).padding(.bottom, 6)
                }
            }

            HStack {
                Text("点词查单词 · 多词短语用「选短语」或 Shift+连点").font(.system(size: 10)).foregroundStyle(.tertiary)
                Spacer()
                Button("定位当前句") { scrollNonce += 1 }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.white)
        }
    }

    private func lineBlock(_ idx: Int, _ s: Sentence) -> some View {
        let isCur = session.displaySentenceIndex == idx
        let absElapsed = player.currentAbsMs - Double(session.subtitleDelayMs) - Double(s.startMs)
        let activeWord = (isCur && player.isPlaying) ? s.wordIndexAt(elapsedMs: absElapsed) : -1
        let wordFont = min(24, max(15, session.fontSize - 7))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button {
                    session.playFromTranscript(idx)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: player.isPlaying && isCur ? "speaker.wave.2.fill" : "play.fill").font(.system(size: 9))
                        Text("\(Fmt.fmtMs(s.startMs))").font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(isCur ? Theme.brandGreenDark : Theme.primaryBlueDark)
                }
                .buttonStyle(.plain)
                Spacer()
                Button("AB") { session.loopSentenceAB(idx) }
                    .buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.primaryBlueDark)
                Button("精讲") { session.openLessonForSentence(idx) }
                    .buttonStyle(.plain).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.violet)
            }

            if session.subMode == .hidden {
                HStack(spacing: 8) {
                    Image(systemName: "eye.slash").foregroundStyle(.secondary)
                    Text("字幕已隐藏 · 先听声音抓大意").font(.callout).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else if session.subMode == .chinese {
                Text(s.zh.isEmpty ? "（中文字幕生成中…）" : s.zh)
                    .font(.system(size: wordFont)).foregroundStyle(Theme.heading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
            FlowLayout(spacing: 20, rowSpacing: 12) {
                ForEach(Array(s.words.enumerated()), id: \.offset) { wi, w in
                    let gloss = SubtitleCoach.shortGloss(deck: app.deck, token: w.w)
                    let hot = wi == activeWord
                    let selOn = session.phraseSelection.sentenceIndex == idx && session.phraseSelection.indices.contains(wi)
                    Button {
                        session.handleWordTap(w.w, wordIdx: wi, sentIdx: idx, sentence: s)
                    } label: {
                        VStack(spacing: 3) {
                            Text(w.w)
                                .font(.system(size: hot ? wordFont + 1 : wordFont, weight: hot ? .bold : .medium))
                                .foregroundStyle(hot ? Theme.brandGreenDark : Color(hex: 0x334155))
                            if showGloss {
                                Text(gloss.isEmpty ? "·" : gloss)
                                    .font(.system(size: max(9.5, wordFont * 0.55), weight: .medium))
                                    .foregroundStyle(hot ? Theme.brandGreenDark : (gloss.isEmpty ? Color(hex: 0xCBD5E1) : Color(hex: 0x8B7355)))
                            }
                        }
                        .padding(.horizontal, hot ? 6 : 1)
                        .padding(.vertical, hot ? 4 : 1)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selOn ? Color(hex: 0x99F6E4).opacity(0.75) : (hot ? Color.white : Color.clear))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(selOn ? Color(hex: 0x14B8A6) : (hot ? Theme.brandGreen : Color.clear), lineWidth: selOn ? 1.5 : 2)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("点击查看「\(w.w)」词卡")
                }
            }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isCur ? Color(hex: 0xE6F7EC) : Color.clear)
        .overlay(alignment: .leading) {
            if isCur {
                Rectangle().fill(Theme.brandGreen).frame(width: 4)
            }
        }
        .overlay(alignment: .bottom) {
            if !isCur {
                Rectangle().fill(Color(hex: 0xEEF2F6)).frame(height: 1).padding(.horizontal, 10)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            session.playFromTranscript(idx)
        }
    }
}
