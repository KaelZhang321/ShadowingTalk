import SwiftUI
import ShadowCore

// MARK: - 三卡精讲（对齐参考 lesson-dialog.jpg：顶部三胶囊切单卡 + 暖米大卡 + 底部绿色「播放讲解」立体钮）

struct LessonDetailContent: View {
    @EnvironmentObject var app: AppState
    let lesson: IntensiveLesson
    var onRegenerate: (() -> Void)? = nil
    var onPlayOriginal: (() -> Void)? = nil
    var extraActionTitle: String? = nil
    var onExtraAction: (() -> Void)? = nil

    @State private var cardIdx = 0
    @ObservedObject private var narrator = LessonNarrator.shared

    private var currentCard: LessonCard {
        lesson.cards[min(max(0, cardIdx), max(0, lesson.cards.count - 1))]
    }

    private var currentPlaying: Bool {
        narrator.activeKey == "\(lesson.id)-\(currentCard.id)"
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                ForEach(Array(lesson.cards.enumerated()), id: \.element.id) { idx, c in
                    let active = idx == cardIdx
                    Button { withAnimation(.easeInOut(duration: 0.15)) { cardIdx = idx } } label: {
                        HStack(spacing: 3) {
                            if active { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)) }
                            Text(c.title).font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(active ? Theme.primaryBlueDark : Theme.textPrimary)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 10).fill(active ? Color(hex: 0xE0F2FE) : Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? Color(hex: 0xBAE6FD) : Theme.borderGray, lineWidth: 1.2))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 2)
                Text("免 Token 复看")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                    .lineLimit(1)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    warmCard(currentCard)
                    lessonExtraBlocks
                }
                .padding(.bottom, 4)
            }

            footerBar
                .padding(.top, 2)
        }
        .onChange(of: lesson.id) { _ in cardIdx = 0 }
        .onDisappear {
            if narrator.activeKey?.contains(lesson.id) == true { LessonNarrator.shared.stop() }
        }
    }

    @ViewBuilder
    private var lessonExtraBlocks: some View {
        // 六段式精讲补充维度：难度 / 语用文化 / 学习建议
        if !lesson.difficultyLevel.isEmpty || !lesson.culturalNote.isEmpty || !lesson.learningTips.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("六段精讲补充").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.heading)
                if !lesson.difficultyLevel.isEmpty {
                    Label(lesson.difficultyLevel, systemImage: "chart.bar.fill")
                        .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.primaryBlueDark)
                }
                if !lesson.culturalNote.isEmpty {
                    Label(lesson.culturalNote, systemImage: "globe")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !lesson.learningTips.isEmpty {
                    Label(lesson.learningTips, systemImage: "mic.fill")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.brandGreenDark)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.skyLight.opacity(0.65)))
        }

        // 奶油黄生词卡（IPA + 语境义 + 搭配 + 例句 + 星标收词）
        if !lesson.allVocab.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("生词词卡").font(.system(size: 12.5, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("点星标收进 FSRS 复习中心").font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                    Spacer()
                }
                ForEach(lesson.allVocab) { v in
                    let starred = app.isWordCollectedInSrs(v.word)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Text(v.word).font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.heading)
                            if !v.ipa.isEmpty {
                                Text(v.ipa).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Button {
                                LessonNarrator.shared.speak(key: "lvocab-\(v.id)", segments: [LessonSpeechSegment(language: "en-US", text: v.word)], rate: app.prefs.lessonSpeechRate)
                            } label: {
                                Image(systemName: "speaker.wave.2.fill").font(.system(size: 13)).foregroundStyle(Theme.brandGreen)
                            }.buttonStyle(.plain).help("朗读单词")
                            Button {
                                app.toggleSrsWord(front: v.word, ipa: v.ipa, back: v.meaning,
                                                  note: v.usage.isEmpty ? v.example : "\(v.usage) · \(v.example)",
                                                  sourceSentence: lesson.english, sourceZh: lesson.overallMeaning,
                                                  vid: lesson.vid, courseTitle: lesson.courseTitle,
                                                  sec: lesson.sectionN, si: lesson.si, startMs: lesson.startMs, endMs: lesson.endMs)
                            } label: {
                                Image(systemName: starred ? "star.fill" : "star").font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(starred ? Theme.amber : Theme.textSecondary)
                            }.buttonStyle(.plain).help(starred ? "已星标收进复习中心，点击取消" : "星标收进复习中心（带 IPA 与原句出处）")
                        }
                        Text(v.meaning).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                        if !v.usage.isEmpty {
                            Text("搭配：\(v.usage)").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                        }
                        if !v.example.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(v.example).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.textPrimary)
                                if !v.exampleZh.isEmpty { Text(v.exampleZh).font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary) }
                            }
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Theme.warmCardBg))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(starred ? Theme.amber.opacity(0.5) : Theme.warmCardStroke, lineWidth: 1.2))
                }
            }
        }
    }

    private func warmCard(_ card: LessonCard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("第 \(lesson.sectionN) 节 · \(lesson.timeLabel)").font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                Spacer()
                Text(lesson.sourceTag).font(.system(size: 10, weight: .bold))
                    .foregroundStyle(lesson.isLLM ? Theme.violet : Theme.brandGreenDark)
                    .lineLimit(1)
                if let onRegenerate {
                    Button { onRegenerate() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                    }
                    .buttonStyle(.plain).help("重新解析精讲")
                }
            }

            // 原句对话气泡 + 吉祥物
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 7) {
                    highlightedSentence(lesson.english, focus: card.focus)
                    Text(lesson.overallMeaning)
                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.textSecondary).lineLimit(3)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.warmCardStroke, lineWidth: 1.4))

                MascotParrot(size: 58)
            }

            // 红棕大号 focus + 黄色下划线
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(card.focus)
                        .font(.system(size: 23, weight: .heavy))
                        .foregroundStyle(Theme.focusRed)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Capsule().fill(Theme.yellow).frame(width: 84, height: 4)
                }
                Spacer()
                Button {
                    LessonNarrator.shared.speak(key: "focus-" + card.id, segments: [LessonSpeechSegment(language: "en-US", text: card.focus)], rate: app.prefs.lessonSpeechRate)
                } label: {
                    Image(systemName: "speaker.wave.2.circle.fill").font(.system(size: 23)).foregroundStyle(Theme.brandGreen)
                }.buttonStyle(.plain)
            }

            if !card.meaning.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    ZStack {
                        Circle().fill(Color(hex: 0xEF4444)).frame(width: 19, height: 19)
                        Text("!").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
                    }
                    .padding(.top, 1)
                    Text(card.meaning).font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !card.explanation.isEmpty {
                Text(card.explanation).font(.system(size: 13)).foregroundStyle(Theme.textPrimary).lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            let bannerText = card.pattern.isEmpty ? card.tip : "\(card.pattern)\(card.tip.isEmpty ? "" : " —— \(card.tip)")"
            if !bannerText.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(Theme.yellow).padding(.top, 2)
                    Text(bannerText).font(.system(size: 12.5, weight: .bold)).foregroundStyle(Color(hex: 0x8C5A12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0xFEF3C7)))
            }

            if !card.examples.isEmpty {
                Label("把这个表达放进对话里", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13.5, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                    .padding(.top, 2)

                ForEach(card.examples) { ex in
                    HStack(alignment: .top, spacing: 10) {
                        ZStack {
                            Circle().fill(Theme.skyLight).frame(width: 28, height: 28)
                            Image(systemName: "person.fill").font(.system(size: 13)).foregroundStyle(Theme.primaryBlueDark)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            if !ex.situation.isEmpty {
                                Text(ex.situation).font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                            }
                            Text(ex.english).font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.heading)
                                .fixedSize(horizontal: false, vertical: true)
                            if !ex.chinese.isEmpty {
                                Text(ex.chinese).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                        Button {
                            LessonNarrator.shared.speak(key: "ex-" + ex.id, segments: [LessonSpeechSegment(language: "en-US", text: ex.english)], rate: app.prefs.lessonSpeechRate)
                        } label: {
                            Image(systemName: "play.circle.fill").font(.system(size: 19)).foregroundStyle(Theme.brandGreen)
                        }.buttonStyle(.plain)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 15).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.warmCardStroke, lineWidth: 1.2))
                }
            }

            if !lesson.sceneClue.isEmpty {
                Text("场景线索：" + lesson.sceneClue)
                    .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.warmCardBg))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.warmCardStroke, lineWidth: 1.2))
    }

    private func highlightedSentence(_ text: String, focus: String) -> Text {
        let ns = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor(Theme.heading)
        ])
        let cleanFocus = focus.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanFocus.isEmpty, let range = text.range(of: cleanFocus, options: [.caseInsensitive]) {
            ns.addAttributes([
                .font: NSFont.systemFont(ofSize: 14, weight: .heavy),
                .foregroundColor: NSColor(Theme.focusRed)
            ], range: NSRange(range, in: text))
        }
        return Text(AttributedString(ns))
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach([130, 145, 160, 175, 195], id: \.self) { r in
                    Button("语速 \(r) wpm") { app.prefs.lessonSpeechRate = Double(r); app.savePrefs() }
                }
                Divider()
                Button("连续朗读全部三张卡") {
                    var segs: [LessonSpeechSegment] = []
                    for c in lesson.cards { segs.append(contentsOf: c.speech) }
                    LessonNarrator.shared.toggle(key: "all-" + lesson.id, segments: segs, rate: app.prefs.lessonSpeechRate)
                }
            } label: {
                Text("语速 \(Int(app.prefs.lessonSpeechRate))").font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.borderGray, lineWidth: 1.2))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()

            Spacer(minLength: 2)

            Button {
                let segs = currentCard.speech.isEmpty ? [LessonSpeechSegment(language: "en-US", text: currentCard.focus)] : currentCard.speech
                LessonNarrator.shared.toggle(key: "\(lesson.id)-\(currentCard.id)", segments: segs, rate: app.prefs.lessonSpeechRate)
            } label: {
                Label(currentPlaying ? "停止" : "播放讲解", systemImage: currentPlaying ? "stop.fill" : "speaker.wave.3.fill")
            }
            .toyPrimary(currentPlaying ? Theme.orangeAccent : Theme.brandGreen, fontSize: 12)

            if let onPlayOriginal {
                Button("原声", action: onPlayOriginal).toyOutline(Theme.primaryBlueDark, fontSize: 11.5)
            }

            if let extraActionTitle, let onExtraAction {
                Button("原句练习", action: onExtraAction).toyOutline(Theme.brandGreenDark, fontSize: 11.5)
                    .help(extraActionTitle)
            }
        }
    }
}

// MARK: - 跟读工作台右侧内嵌「精讲」页签

struct InlineLessonPanel: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: PracticeSession

    @State private var subTab: Int = 0   // 0 重点单词 / 1 整句语法 / 2 连读精讲 / 3 AI 三卡
    @State private var loadedStartMs: Int = -1
    @State private var kwItems: [KeyWordLesson] = []
    @State private var gram: GrammarLesson? = nil
    @State private var lia: LiaisonLesson? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("这句，讲明白").font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text(subTab == 3 ? (session.lessonLoading ? "正在解析 AI 三卡精讲…" : "已自动保存 · 复看不请求 AI") : "本地即时精讲 · 无需等待 AI")
                        .font(.system(size: 10.5)).foregroundStyle(Theme.brandGreenDark)
                }
                Spacer(minLength: 2)
                if session.curSentence != nil {
                    Button { if let s = session.curSentence { session.previewSentenceAudio(s) } } label: {
                        Image(systemName: "speaker.wave.2.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                            .frame(width: 28, height: 26)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.greenTint))
                    }
                    .buttonStyle(.plain).help("播放本句原声，结合下方讲解听")
                }
            }

            // 三块精讲子页签 + 保留 AI 三卡精讲入口
            HStack(spacing: 5) {
                lessonSubTabButton(0, title: "重点单词", icon: "textformat.size.larger")
                lessonSubTabButton(1, title: "整句语法", icon: "text.quote")
                lessonSubTabButton(2, title: "连读精讲", icon: "waveform")
                lessonSubTabButton(3, title: "AI 三卡", icon: "sparkles")
            }

            if subTab == 3 {
                aiThreeCardsContent
            } else if let s = session.curSentence {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        // 当前讲解句子锚点
                        HStack(alignment: .top, spacing: 6) {
                            Text("\(Fmt.fmtMs(s.startMs))").font(.system(size: 9.5, weight: .bold, design: .rounded)).foregroundStyle(Theme.brandGreenDark)
                                .padding(.horizontal, 5).padding(.vertical, 2).background(Capsule().fill(Theme.greenTint))
                            Text(s.text).font(.system(size: 12.5, weight: .bold)).foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 11).fill(Theme.softGray.opacity(0.7)))

                        switch subTab {
                        case 0: keyWordBlock(s)
                        case 1: grammarBlock(s)
                        default: liaisonBlock(s)
                        }
                    }
                    .padding(.bottom, 6)
                }
                .frame(maxHeight: .infinity)
            } else {
                Text("先选择一句字幕，再查看重点单词、整句语法与连读精讲。")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            if let forced = UISnapshotHints.initialLessonSubTab { subTab = forced }
            rebuildBlocksIfNeeded()
            if subTab == 3 && session.activeLesson == nil && session.curSentence != nil { session.openLessonForCurrent() }
        }
        .onChange(of: session.curSentence?.startMs) { _ in rebuildBlocksIfNeeded() }
        .onChange(of: subTab) { newVal in
            if newVal == 3 && session.activeLesson == nil && session.curSentence != nil && !session.lessonLoading {
                session.openLessonForCurrent()
            }
        }
    }

    private func lessonSubTabButton(_ tag: Int, title: String, icon: String) -> some View {
        let active = subTab == tag
        return Button {
            withAnimation(.easeInOut(duration: 0.14)) { subTab = tag }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold))
                Text(title).font(.system(size: 10.5, weight: active ? .heavy : .bold)).lineLimit(1)
            }
            .foregroundStyle(active ? Color.white : (tag == 3 ? Theme.primaryBlueDark : Theme.textPrimary))
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(active ? (tag == 3 ? Theme.primaryBlue : Theme.brandGreen) : (tag == 3 ? Theme.skyLight.opacity(0.7) : Theme.softGray)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(active ? Color.clear : Theme.borderGray, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func rebuildBlocksIfNeeded() {
        guard let s = session.curSentence else { return }
        if loadedStartMs == s.startMs, gram != nil { return }
        loadedStartMs = s.startMs
        let pool = session.course.sections.flatMap { $0.sentences }
        kwItems = SubtitleCoach.keyWordLessons(deck: app.deck, s: s, courseSentences: pool)
        gram = SubtitleCoach.grammarLesson(deck: app.deck, s: s)
        lia = SubtitleCoach.liaisonLesson(deck: app.deck, s: s)
    }

    // MARK: 第 1 块：重点单词精讲

    private func keyWordBlock(_ s: Sentence) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) {
                Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Theme.orangeAccent)
                Text("本句重点单词（\(kwItems.count) 个）").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.heading)
                Spacer()
                Text("点「词卡」看详解").font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
            }
            if kwItems.isEmpty {
                Text("本句没有需要单拎精讲的生词，可切到「整句语法」或「连读精讲」。")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
            }
            ForEach(kwItems) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(item.word).font(.system(size: 17, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                        if !item.pos.isEmpty {
                            Text(item.pos).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Theme.skyLight))
                        }
                        if !item.examTag.isEmpty {
                            Text(item.examTag).font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.orangeDeep)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Capsule().fill(Color(hex: 0xFFF7E8)))
                        }
                        Spacer(minLength: 2)
                        Button { session.collectKeyWord(item) } label: {
                            let starred = app.isWordCollectedInSrs(item.word.isEmpty ? item.token : item.word)
                            Image(systemName: starred ? "star.fill" : "star")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(starred ? Theme.amber : Theme.textSecondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain).help("星标收进复习中心（含 IPA 与原句出处）")
                        Button {
                            session.tapWord(item.token, wordIdx: item.wordIdx, sentIdx: session.P.s, sentence: s)
                        } label: {
                            Text("词卡 ›").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(Capsule().fill(Theme.greenTint))
                        }.buttonStyle(.plain)
                    }
                    if !item.phonetic.isEmpty || !item.weakForm.isEmpty {
                        HStack(spacing: 8) {
                            if !item.phonetic.isEmpty {
                                Text(item.phonetic).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(Theme.textSecondary)
                            }
                            if !item.weakForm.isEmpty {
                                Text("弱读 \(item.weakForm)").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.orangeDeep)
                            }
                        }
                    }
                    Text(item.meaning).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                    FlowLayout(spacing: 5, rowSpacing: 4, alignment: .leading) {
                        if !item.syllables.isEmpty {
                            miniTag("拼读：\(item.syllables)", bg: Color(hex: 0xF1EDFA), fg: Theme.violet)
                        }
                        if !item.rootText.isEmpty {
                            miniTag("词根：\(item.rootText)", bg: Theme.warmCardBg, fg: Color(hex: 0x8C5A12))
                        }
                        if !item.inflectNote.isEmpty {
                            miniTag(item.inflectNote, bg: Theme.softGray, fg: Theme.textSecondary)
                        }
                    }
                    ForEach(item.examples.prefix(1)) { ex in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "text.quote").font(.system(size: 9)).foregroundStyle(Theme.brandGreen).padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ex.english).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.heading)
                                    .fixedSize(horizontal: false, vertical: true)
                                if !ex.chinese.isEmpty {
                                    Text(ex.chinese).font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 0)
                            Button {
                                LessonNarrator.shared.speak(key: "kwex-\(ex.id)", segments: [LessonSpeechSegment(language: "en-US", text: ex.english)], rate: app.prefs.lessonSpeechRate)
                            } label: {
                                Image(systemName: "play.circle.fill").font(.system(size: 16)).foregroundStyle(Theme.brandGreen)
                            }.buttonStyle(.plain).help("朗读例句")
                        }
                        .padding(7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface2))
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 13).fill(Color(hex: 0xF4FAF7)))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.brandGreen.opacity(0.2), lineWidth: 1))
            }
        }
    }

    // MARK: 第 2 块：整句语法精讲

    private func grammarBlock(_ s: Sentence) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let g = gram {
                VStack(alignment: .leading, spacing: 5) {
                    Label(g.isFullTranslation ? "整句中文译文" : "词义参考（本句暂无整句译文）",
                          systemImage: g.isFullTranslation ? "checkmark.seal.fill" : "info.circle.fill")
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundStyle(g.isFullTranslation ? Theme.brandGreenDark : Theme.orangeDeep)
                    Text(g.isFullTranslation ? g.translation : (g.glossLine.isEmpty ? "可点上方原声听整句，或稍后生成中文字幕。" : g.glossLine))
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.heading)
                        .fixedSize(horizontal: false, vertical: true).lineSpacing(2.5)
                    if g.isFullTranslation && !g.glossLine.isEmpty {
                        Divider().padding(.vertical, 1)
                        Text("词义参考：" + g.glossLine).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 13).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.brandGreen.opacity(0.25), lineWidth: 1.2))

                if !g.chunks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("意群切分 · 按块理解不按单词蹦").font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                        FlowLayout(spacing: 6, rowSpacing: 6, alignment: .leading) {
                            ForEach(g.chunks) { ch in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ch.text).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.heading)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(ch.gloss).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color(hex: 0x0E8C8C))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.horizontal, 9).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.greenTint.opacity(0.65)))
                            }
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Color(hex: 0xF4FAF7)))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("语法结构与句式要点").font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Theme.heading)
                    ForEach(Array(g.lines.prefix(8).enumerated()), id: \.offset) { idx, line in
                        HStack(alignment: .top, spacing: 7) {
                            Text("\(idx + 1)").font(.system(size: 10, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                                .frame(width: 17, height: 17).background(Circle().fill(Theme.brandGreen)).padding(.top, 1)
                            Text(line).font(.system(size: 12)).foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                        }
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 13).fill(Theme.warmCardBg))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.warmCardStroke, lineWidth: 1))
            }
        }
    }

    // MARK: 第 3 块：连读精讲

    private func liaisonBlock(_ s: Sentence) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("先对照颜色读一遍").font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                    Spacer()
                    Button { session.previewSentenceAudio(s) } label: {
                        Label("听原声模仿", systemImage: "speaker.wave.2.fill").font(.system(size: 11, weight: .bold))
                    }.toyPrimary(Theme.brandGreen, shadow: Theme.brandGreenDark, fontSize: 11)
                }
                LiaisonSubtitleView(sentence: s, deck: app.deck, showGloss: true, showLiaison: true, fontSize: 15.5, collectedForms: app.srsDeck.collectedSurfaceForms)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 13).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color(hex: 0xB7E4C7), lineWidth: 1.2))

            VStack(alignment: .leading, spacing: 7) {
                Text("颜色与符号说明（为什么这样标）").font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Theme.heading)
                ForEach(lia?.legend ?? SubtitleCoach.legend()) { item in
                    HStack(alignment: .top, spacing: 8) {
                        legendSwatch(style: item.lineStyle, hex: item.colorHex)
                            .frame(width: 26, alignment: .center).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Color(hex: item.colorHex))
                            Text(item.detail).font(.system(size: 10.5)).foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                        }
                    }
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 13).fill(Theme.surface2))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.borderGray, lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                Text("本句连读点逐处拆解（\(lia?.spans.count ?? 0) 处）").font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Theme.heading)
                if let a = lia?.analysis, a.audioCalibrated {
                    Text("语音时长校准：检测到 \(a.pauseCount) 处停顿（已抑制跨停顿误标）· \(a.tightLinkCount) 处紧连确认")
                        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let spans = lia?.spans ?? []
                if spans.isEmpty {
                    Text("本句未检出明显跨词连读边界，注意把每个词尾收干净，意群内部气流不要断。")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(spans.prefix(8)) { sp in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(sp.kind.badgeTitle).font(.system(size: 9.5, weight: .heavy)).foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Capsule().fill(Color(hex: sp.kind.colorHex)))
                                Text(sp.fromText).font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.heading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            Text(sp.tip).font(.system(size: 11, weight: .bold)).foregroundStyle(Color(hex: sp.kind.colorHex))
                            if !sp.evidence.isEmpty {
                                Text(sp.evidence).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                            }
                            Text(sp.howTo).font(.system(size: 11.5)).foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true).lineSpacing(2.5)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(hex: sp.kind.colorHex).opacity(0.3), lineWidth: 1))
                    }
                }
                if let weakNotes = lia?.weakNotes, !weakNotes.isEmpty {
                    Divider()
                    Text("弱读补充提醒").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.orangeDeep)
                    ForEach(Array(weakNotes.enumerated()), id: \.offset) { _, w in
                        Text("· " + w).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func legendSwatch(style: String, hex: UInt32) -> some View {
        switch style {
        case "wave":
            WavyLineShape(amplitude: 1.8, wavelength: 6).stroke(Color(hex: hex), lineWidth: 2).frame(width: 24, height: 7)
        case "straight":
            Capsule().fill(Color(hex: hex)).frame(width: 22, height: 3)
        case "redLetter":
            (Text("an").foregroundColor(Theme.textSecondary) + Text("d").foregroundColor(Color(hex: hex)))
                .font(.system(size: 12, weight: .heavy))
        case "greenWord":
            Text("Aa").font(.system(size: 13, weight: .heavy)).foregroundStyle(Color(hex: hex))
        case "pause":
            RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: hex)).frame(width: 3, height: 13)
        default:
            Text("中").font(.system(size: 11, weight: .heavy)).foregroundStyle(Color(hex: hex))
        }
    }

    private func miniTag(_ text: String, bg: Color, fg: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .medium)).foregroundStyle(fg)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(bg))
            .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: AI 三卡精讲（保留原三卡能力、缓存与快捷键 P）

    private var aiThreeCardsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(session.lessonLoading ? "AI 正在生成场景 / 表达 / 用法三卡…" : (session.activeLesson != nil ? "场景理解 · 表达拆解 · 用法对照" : "按语境生成 AI 三卡深度讲解"))
                    .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 2)
                if session.lessonLoading { ProgressView().controlSize(.small) }
                if session.activeLesson != nil {
                    Button("去对话") { session.rightTab = 3 }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                    Button("重新生成") { session.openLessonForCurrent(forceLLM: true) }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                        .disabled(session.lessonLoading)
                }
            }

            if !session.lessonError.isEmpty {
                Text(session.lessonError).font(.system(size: 11, weight: .medium)).foregroundStyle(Color(hex: 0xB45309))
                    .padding(8).background(RoundedRectangle(cornerRadius: 9).fill(Color(hex: 0xFEF3C7)))
            }

            if let l = session.activeLesson, !session.lessonLoading || session.lessonMatchesCurrent(l) {
                LessonDetailContent(lesson: l,
                                    onRegenerate: { session.openLessonForCurrent(forceLLM: true) },
                                    onPlayOriginal: {
                                        if let s = session.curSentence { session.previewSentenceAudio(s) }
                                    })
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("从一句想弄明白的句子开始").font(.system(size: 17, weight: .heavy)).foregroundStyle(Theme.heading)
                            Text("点下方按钮生成「场景理解 · 表达拆解 · 用法对照」三卡精讲。生成后自动保存到本机「精讲库」，复看不再请求 AI。")
                                .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary).lineSpacing(3)
                            if let s = session.curSentence {
                                Text(s.text).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                                    .padding(12).background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                            }
                            Button { session.openLessonForCurrent() } label: {
                                Label("精讲这句 (P)", systemImage: "sparkles")
                            }
                            .toyPrimary(fontSize: 14)
                            .disabled(session.curSentence == nil || session.lessonLoading)
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 22).fill(Theme.warmCardBg))
                        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.warmCardStroke, lineWidth: 1.2))

                        let others = app.lessonStore.lessons(forVid: session.course.id).filter { l in
                            l.startMs != session.curSentence?.startMs
                        }
                        if !others.isEmpty {
                            Text("本课已缓存精讲（\(others.count)）").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                            ForEach(others.prefix(12)) { item in
                                Button {
                                    if let idx = session.sentences.firstIndex(where: { $0.startMs == item.startMs }) {
                                        session.jumpToSentence(idx)
                                    }
                                    session.activeLesson = item
                                } label: {
                                    HStack {
                                        Text(item.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(Theme.brandGreenDark)
                                        Text(item.english).font(.caption).lineLimit(2).foregroundStyle(Theme.heading)
                                        Spacer()
                                    }
                                    .padding(10).background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

// MARK: - 精讲库独立页面（对齐 lesson-library.jpg：暖米卡片网格 + 卡片/列表切换 + 弹窗详情）

private struct LessonDialogTarget: Identifiable {
    let lesson: IntensiveLesson
    var id: String { lesson.id }
}

struct LessonLibraryView: View {
    @EnvironmentObject var app: AppState
    @State private var query = ""
    @State private var sourceFilter = 0
    @State private var viewMode = 0
    @State private var dialogTarget: LessonDialogTarget?

    private var filtered: [IntensiveLesson] {
        app.lessonStore.lessons.filter { l in
            if sourceFilter == 1 && !l.isLLM { return false }
            if sourceFilter == 2 && l.isLLM { return false }
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            if q.isEmpty { return true }
            return l.english.lowercased().contains(q) || l.overallMeaning.lowercased().contains(q) || l.courseTitle.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("精讲").font(.system(size: 28, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("回到那些终于听明白的句子，再听、再理解。")
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                StreakTimerPill()
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("让表达留在场景里").font(.system(size: 24, weight: .heavy)).foregroundStyle(Theme.heading)
                Text("播放器生成的三卡精讲会自动保存在这里，复习时无需再次请求 AI。")
                    .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            }

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.system(size: 15)).foregroundStyle(Theme.textSecondary)
                TextField("搜索原句、表达或中文含义", text: $query).textFieldStyle(.plain).font(.system(size: 14))
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(hex: 0xCBD5E1), lineWidth: 1.2))

            HStack(spacing: 8) {
                ForEach([(0, "✓ 全部"), (1, "LLM 精讲"), (2, "本地精讲")], id: \.0) { tag, label in
                    let active = sourceFilter == tag
                    Button { sourceFilter = tag } label: {
                        Text(label).font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(active ? Theme.primaryBlueDark : Theme.textPrimary)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(active ? Theme.skyLight.opacity(0.85) : Color.white))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? Color.clear : Theme.borderGray, lineWidth: 1.2))
                    }.buttonStyle(.plain)
                }

                Spacer()

                Menu {
                    Button("导出 CSV (.csv)") {
                        ExportHelper.saveWithPanel(rows: app.exportRows(for: .lessons), format: .csv, defaultName: "ShadowingTalk_精讲库", app: app)
                    }
                    Button("导出 TSV (.tsv)") {
                        ExportHelper.saveWithPanel(rows: app.exportRows(for: .lessons), format: .tsv, defaultName: "ShadowingTalk_精讲库", app: app)
                    }
                } label: {
                    Label("导出", systemImage: "square.and.arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textPrimary)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.borderGray))
            }

            HStack {
                Text("共 \(filtered.count) 组精讲").font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                Spacer()
                HStack(spacing: 0) {
                    ForEach([(0, "卡片"), (1, "列表")], id: \.0) { m, label in
                        let active = viewMode == m
                        Button { viewMode = m } label: {
                            Label(label, systemImage: m == 0 ? "square.grid.2x2.fill" : "list.bullet")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(active ? Theme.primaryBlueDark : Theme.textSecondary)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 9).fill(active ? Theme.skyLight.opacity(0.85) : Color.clear))
                        }.buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.borderGray))
            }

            if filtered.isEmpty {
                EmptyStateView(icon: "sparkles.rectangle.stack", title: query.isEmpty ? "精讲库还没有内容" : "没有匹配的精讲",
                               subtitle: "在跟读工作台点「精讲这句」（快捷键 P）生成并自动缓存",
                               primaryTitle: "去选课练习", primaryAction: { app.selection = .shelf })
            } else if viewMode == 0 {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: 20)], spacing: 20) {
                        ForEach(filtered) { l in
                            libraryCard(l)
                        }
                    }
                    .padding(.bottom, 70)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filtered) { l in
                            Button { dialogTarget = LessonDialogTarget(lesson: l) } label: {
                                HStack(spacing: 14) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12).fill(Theme.skyLight).frame(width: 44, height: 44)
                                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.primaryBlueDark)
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(l.english).font(.body.weight(.semibold)).foregroundStyle(Theme.heading).lineLimit(1)
                                        Text("\(l.courseTitle) · \(l.timeLabel) · \(l.isLLM ? "LLM" : "本地模板")")
                                            .font(.caption).foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer()
                                    Button { app.deleteLesson(id: l.id) } label: {
                                        Image(systemName: "trash").foregroundStyle(Theme.textSecondary)
                                    }.buttonStyle(.plain)
                                }
                                .padding(14)
                                .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
                                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.borderGray))
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 70)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 6)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $dialogTarget) { t in
            LessonDialogSheet(lesson: t.lesson, onJumpSource: { l in
                dialogTarget = nil
                Task { await jumpToSource(l) }
            })
            .environmentObject(app)
        }
        .onAppear {
            if UISnapshotHints.pendingLessonDialog {
                UISnapshotHints.pendingLessonDialog = false
                if let first = filtered.first { dialogTarget = LessonDialogTarget(lesson: first) }
            }
        }
    }

    private func libraryCard(_ l: IntensiveLesson) -> some View {
        let headTitle = l.cards.first?.focus ?? l.english
        return Button {
            dialogTarget = LessonDialogTarget(lesson: l)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(headTitle).font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.focusRed).lineLimit(1)
                        Capsule().fill(Theme.yellow).frame(width: 58, height: 3)
                    }
                    Spacer()
                    Text("\(l.cards.count) 张卡片").font(.system(size: 11)).foregroundStyle(Theme.textSecondary).fixedSize()
                }

                Text(l.english).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.textPrimary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(l.overallMeaning).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(2)

                Spacer(minLength: 4)
                Rectangle().fill(Theme.warmCardStroke).frame(height: 1)
                Text(l.courseTitle).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                HStack {
                    Label("含讲解稿 · \(l.timeLabel)", systemImage: "speaker.wave.2.fill")
                        .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button { app.deleteLesson(id: l.id) } label: {
                        Image(systemName: "trash").font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    }.buttonStyle(.plain)
                }
            }
            .padding(20)
            .frame(minHeight: 224, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.warmCardBg))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.warmCardStroke, lineWidth: 1.2))
            .shadow(color: Color.black.opacity(0.04), radius: 12, y: 5)
        }
        .buttonStyle(.plain)
    }

    private func jumpToSource(_ l: IntensiveLesson) async {
        let full: Video?
        if let lite = app.catalog.first(where: { $0.id == l.vid }) {
            full = try? await app.fetchFullVideo(lite)
        } else {
            full = try? await APIClient.shared.video(app.baseURL, l.vid)
        }
        guard let full else { app.showToast("找不到该精讲对应的课程"); return }
        var targetSec = full.sections.first { s in s.sentences.contains { $0.startMs == l.startMs } }
        if targetSec == nil { targetSec = full.sections.first { $0.n == l.sectionN } }
        guard let sec = targetSec else { app.showToast("该精讲句子不在服务端下发的精编小节内"); return }
        let si = sec.sentences.firstIndex { $0.startMs == l.startMs } ?? 0
        app.startPractice(full: full, section: sec, resumeS: si)
        if let newSession = app.activePractice {
            newSession.activeLesson = l
            newSession.rightTab = 2
        }
    }
}

private struct LessonDialogSheet: View {
    let lesson: IntensiveLesson
    let onJumpSource: (IntensiveLesson) -> Void
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var snippet = OriginalSnippetPlayer()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("这句，讲明白").font(.system(size: 24, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("\(lesson.courseTitle) · 第 \(lesson.sectionN) 节 · \(lesson.timeLabel)")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textSecondary)
                        .frame(width: 32, height: 32).background(Circle().fill(Theme.softGray))
                }.buttonStyle(.plain)
            }

            LessonDetailContent(lesson: lesson,
                                onPlayOriginal: {
                                    snippet.toggle(key: lesson.id, app: app, vid: lesson.vid, startMs: lesson.startMs, endMs: lesson.endMs)
                                },
                                extraActionTitle: "在原句自由精听中打开",
                                onExtraAction: {
                                    dismiss()
                                    onJumpSource(lesson)
                                })
        }
        .padding(24)
        .frame(minWidth: 780, idealWidth: 880, minHeight: 650)
        .background(Color.white)
    }
}
