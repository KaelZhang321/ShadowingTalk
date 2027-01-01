import SwiftUI
import AppKit
import ShadowCore

@MainActor
final class SpeechSpeaker: ObservableObject {
    let synth = NaturalSpeechHandle()
    func speak(_ text: String, language: String = "en-US") {
        synth.language = language
        synth.startSpeaking(text)
    }
}

struct WordCardContext: Identifiable {
    let id = UUID()
    let raw: String
    let ctxS: Sentence?
    let ctxSi: Int
    let ctxWi: Int
    let autoSpeak: Bool

    init(raw: String, ctxS: Sentence?, ctxSi: Int, ctxWi: Int, autoSpeak: Bool = false) {
        self.raw = raw
        self.ctxS = ctxS
        self.ctxSi = ctxSi
        self.ctxWi = ctxWi
        self.autoSpeak = autoSpeak
    }
}

/// 点击关联词后再开一张词典卡（嵌套 sheet），不打断当前学习流程。
private struct RelatedLookup: Identifiable {
    let id = UUID()
    let raw: String
}

private enum WordDetailSection: String, CaseIterable, Identifiable {
    case definitions, collocations, examples, roots, relations, forms, etymology, grammar, memory, context
    var id: String { rawValue }

    var title: String {
        switch self {
        case .definitions: return "释义"
        case .collocations: return "搭配"
        case .examples: return "例句"
        case .roots: return "词根"
        case .relations: return "近反义"
        case .forms: return "词形"
        case .etymology: return "词源"
        case .grammar: return "语法"
        case .memory: return "记忆"
        case .context: return "原句"
        }
    }

    var icon: String {
        switch self {
        case .definitions: return "character.book.closed"
        case .collocations: return "link"
        case .examples: return "text.quote"
        case .roots: return "puzzlepiece.extension"
        case .relations: return "arrow.left.arrow.right"
        case .forms: return "textformat.size"
        case .etymology: return "book.closed"
        case .grammar: return "checkmark.seal"
        case .memory: return "lightbulb"
        case .context: return "text.alignleft"
        }
    }
}

struct WordCardSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var speaker = SpeechSpeaker()

    let raw: String
    let ctxS: Sentence?
    let ctxSi: Int
    let ctxWi: Int
    let autoSpeak: Bool
    var session: PracticeSession? = nil
    @State private var didAutoSpeak = false

    @State private var overrideSections: [AISection]? = nil
    @State private var aiTag: String = ""
    @State private var aiLoading = false
    @State private var aiErr = ""
    @State private var showMore = false
    @State private var showAllSenses = false
    @State private var youdaoDetail: YoudaoWordDetail? = nil
    @State private var youdaoLoading = false
    @State private var youdaoError = ""
    @State private var relatedRequest: RelatedLookup? = nil
    @State private var selectedSection: WordDetailSection = .definitions

    init(ctx: WordCardContext, session: PracticeSession? = nil) {
        self.raw = ctx.raw; self.ctxS = ctx.ctxS; self.ctxSi = ctx.ctxSi; self.ctxWi = ctx.ctxWi
        self.autoSpeak = ctx.autoSpeak
        self.session = session
    }

    init(raw: String, sentence: Sentence? = nil) {
        self.raw = raw; self.ctxS = sentence; self.ctxSi = 0; self.ctxWi = 0
        self.autoSpeak = false
        self.session = nil
    }

    private var hasYoudaoDefinitions: Bool {
        guard let yd = youdaoDetail else { return false }
        return !yd.definitions.isEmpty || !(yd.primaryTranslationZH ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let info = WordResolver.resolve(app.deck, raw)
        let key = info.key ?? info.raw
        let inVocab = app.vocab.contains(key)
        let localSecs = AiTemplates.wordSections(deck: app.deck, info: info, ctxS: ctxS, ctxSi: ctxSi, ctxWi: ctxWi)
        let secs = overrideSections ?? localSecs
        let mainGloss = info.e.map { WordResolver.zhShort($0) } ?? ""
        let savedGlosses = app.srsDeck.all.filter { $0.kind == "word" && !$0.front.isEmpty }
            .map { SavedGloss(term: $0.front, meaning: $0.back) }
        let insight = WordInsightBuilder.build(deck: app.deck, raw: raw, savedVocabulary: savedGlosses)
        let displayGloss = insight.primaryMeaning.isEmpty ? mainGloss : insight.primaryMeaning
        let vid = session?.course.id ?? "wordlookup"
        let startMs = ctxS?.startMs ?? Int(Date().timeIntervalSince1970 * 1000)
        let phraseSaved = app.isPhraseSaved(english: key, vid: vid, startMs: startMs)
        let isSingleWord = SrsCardKind.classify(front: key) == .word
        let collectionSaved = isSingleWord ? inVocab : phraseSaved
        let sections = visibleSections(insight: insight)

        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                headerView(info: info, insight: insight, key: key, displayGloss: displayGloss)
                    .padding(.bottom, 12)

                detailTabBar(sections: sections, proxy: proxy)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        definitionsSection(insight: insight, info: info, displayGloss: displayGloss)
                            .id(WordDetailSection.definitions)

                        if sections.contains(.collocations) {
                            collocationsSection
                                .id(WordDetailSection.collocations)
                        }
                        if sections.contains(.examples) {
                            examplesSection(insight: insight)
                                .id(WordDetailSection.examples)
                        }
                        if sections.contains(.roots) {
                            morphologySection(insight)
                                .id(WordDetailSection.roots)
                        }
                        if sections.contains(.relations) {
                            relationsSection(insight: insight)
                                .id(WordDetailSection.relations)
                        }
                        if sections.contains(.forms) {
                            formsSection(insight: insight)
                                .id(WordDetailSection.forms)
                        }
                        if sections.contains(.etymology) {
                            etymologySection
                                .id(WordDetailSection.etymology)
                        }
                        if sections.contains(.grammar) {
                            grammarSection(insight: insight)
                                .id(WordDetailSection.grammar)
                        }
                        memorySection(secs: secs)
                            .id(WordDetailSection.memory)
                        if sections.contains(.context), let s = ctxS {
                            contextSection(sentence: s)
                                .id(WordDetailSection.context)
                        }

                        if !aiErr.isEmpty {
                            Text(aiErr).font(.system(size: 11)).foregroundStyle(Theme.red)
                        }
                    }
                    .padding(.bottom, 6)
                }

                bottomActionArea(info: info, key: key, mainGloss: mainGloss,
                                 isSingleWord: isSingleWord, collectionSaved: collectionSaved,
                                 vid: vid, startMs: startMs)
            }
        }
        .padding(24)
        .frame(width: 680, height: 700)
        .background(Color.white)
        .textSelection(.enabled)
        .onAppear {
            if autoSpeak && !didAutoSpeak {
                didAutoSpeak = true
                speaker.speak(raw, language: "en-US")
            }
        }
        .onDisappear { speaker.synth.stopSpeaking() }
        .sheet(item: $relatedRequest) { req in
            WordCardSheet(raw: req.raw)
        }
        .task(id: raw) { await loadYoudao(force: false) }
    }

    // MARK: - Header / tabs

    private func headerView(info: WordInfo, insight: WordInsight, key: String, displayGloss: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(info.raw.isEmpty ? raw : info.raw)
                    .font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.heading)
                HStack(spacing: 8) {
                    Text(info.e?.ps.isEmpty == false ? (info.e?.ps ?? "英文单词") : "英文单词")
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.softGray))
                    if let yd = youdaoDetail {
                        if let us = yd.phoneticUS, !us.isEmpty {
                            Button { speaker.speak(info.raw.isEmpty ? raw : info.raw, language: "en-US") } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 10, weight: .bold))
                                    Text("美 /\(us)/").font(.system(size: 12.5, weight: .semibold))
                                }
                                .foregroundStyle(Theme.primaryBlueDark)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Theme.skyLight.opacity(0.85)))
                            }.buttonStyle(.plain).help("播放美式发音")
                        }
                        if let uk = yd.phoneticUK, !uk.isEmpty {
                            Button { speaker.speak(info.raw.isEmpty ? raw : info.raw, language: "en-GB") } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 10, weight: .bold))
                                    Text("英 /\(uk)/").font(.system(size: 12.5, weight: .semibold))
                                }
                                .foregroundStyle(Theme.textPrimary)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Capsule().fill(Theme.softGray))
                            }.buttonStyle(.plain).help("播放英式发音")
                        }
                    } else if !insight.ipa.isEmpty {
                        Button { speaker.speak(raw, language: "en-US") } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "speaker.wave.2.fill").font(.system(size: 10, weight: .bold))
                                Text(insight.ipa.contains("BrE") ? insight.ipa : "/\(insight.ipa)/")
                                    .font(.system(size: insight.ipa.contains("BrE") ? 11 : 13))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundStyle(Theme.primaryBlueDark)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Theme.skyLight.opacity(0.85)))
                        }.buttonStyle(.plain).help("播放美式发音")
                    }
                }
                if !info.note.isEmpty {
                    Text(info.note).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                }
                HStack(spacing: 6) {
                    if youdaoDetail != nil {
                        sourcePill("有道词典", color: Theme.primaryBlue)
                    } else if youdaoLoading {
                        sourcePill("有道查询中", color: Theme.primaryBlue)
                    }
                    // 本机词典仅在未取到有道释义时作为兜底展示
                    if !hasYoudaoDefinitions && !youdaoLoading {
                        sourcePill(insight.meaningSource.displayName, color: Theme.brandGreenDark)
                        if insight.formatted != nil {
                            sourcePill("系统词典详解", color: Theme.primaryBlueDark)
                        }
                    }
                }
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textPrimary)
                    .frame(width: 32, height: 32).background(Circle().fill(Theme.softGray))
            }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
        }
    }

    private func detailTabBar(sections: [WordDetailSection], proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sections) { section in
                    Button {
                        selectedSection = section
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(section, anchor: .top)
                        }
                    } label: {
                        Label(section.title, systemImage: section.icon)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(selectedSection == section ? Color.white : Theme.textPrimary)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(selectedSection == section ? Theme.brandGreen : Theme.softGray.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
        }
        .padding(.bottom, 10)
    }

    private func visibleSections(insight: WordInsight) -> [WordDetailSection] {
        var result: [WordDetailSection] = [.definitions]
        if let yd = youdaoDetail, !yd.collocations.isEmpty { result.append(.collocations) }
        let hasYoudaoExamples = !(youdaoDetail?.examples.isEmpty ?? true)
        let hasLocalExamples = !localDictionaryExamples(insight).isEmpty
        if hasYoudaoExamples || (!hasYoudaoDefinitions && hasLocalExamples) { result.append(.examples) }
        if !insight.combinedMorphemes.isEmpty || !(insight.morphology?.rootLabel ?? "").isEmpty { result.append(.roots) }
        let hasRelations = !(youdaoDetail?.synonyms.isEmpty ?? true)
            || !(youdaoDetail?.cognates.isEmpty ?? true)
            || !insight.relatedWords.isEmpty
        if hasRelations { result.append(.relations) }
        if !(youdaoDetail?.wordForms.isEmpty ?? true) || !insight.deckInfo.note.isEmpty { result.append(.forms) }
        if !(youdaoDetail?.etymologies.isEmpty ?? true) { result.append(.etymology) }
        let grammarNote = insight.formatted?.grammarNote ?? ""
        let weakForm = insight.deckInfo.e?.wk ?? ""
        if !grammarNote.isEmpty || !weakForm.isEmpty { result.append(.grammar) }
        result.append(.memory)
        if ctxS != nil { result.append(.context) }
        return result
    }

    private func localDictionaryExamples(_ insight: WordInsight) -> [(en: String, zh: String)] {
        guard let formatted = insight.formatted else { return [] }
        var out: [(en: String, zh: String)] = []
        var seen = Set<String>()
        for sense in formatted.senses {
            for example in sense.examples {
                let en = example.english.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !en.isEmpty, !seen.contains(en) else { continue }
                seen.insert(en)
                out.append((en: en, zh: (example.chinese ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
                if out.count >= 6 { return out }
            }
        }
        return out
    }

    // MARK: - Definition (Youdao primary, local fallback)

    @ViewBuilder
    private func definitionsSection(insight: WordInsight, info: WordInfo, displayGloss: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            let yd = youdaoDetail
            let hasYoudaoDefinitions = yd.map { !$0.definitions.isEmpty || !($0.primaryTranslationZH ?? "").isEmpty } ?? false

            // 有道词典释义卡：主数据源
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("有道释义", systemImage: "book.closed.fill")
                        .font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.primaryBlueDark)
                    if let yd, !yd.isEmpty {
                        BrandBadge(text: "来源 · 有道词典", color: Theme.primaryBlue)
                    }
                    if youdaoLoading {
                        ProgressView().controlSize(.mini)
                        Text("正在查询有道…").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    if youdaoLoading {
                        // 查询中不重复触发
                    } else {
                        Button {
                            Task { await loadYoudao(force: true) }
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                        .toyOutline(Theme.primaryBlueDark, fontSize: 11)
                    }
                }

                if hasYoudaoDefinitions, let yd {
                    if !yd.definitions.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(yd.definitions.enumerated()), id: \.offset) { index, item in
                                let previousPos = index > 0 ? yd.definitions[index - 1].pos : nil
                                let showPos = index == 0 || item.pos != previousPos
                                VStack(alignment: .leading, spacing: 5) {
                                    if showPos, !item.pos.isEmpty {
                                        Text(item.pos)
                                            .font(.system(size: 11.5, weight: .heavy))
                                            .foregroundStyle(Theme.primaryBlueDark)
                                            .padding(.horizontal, 7).padding(.vertical, 2.5)
                                            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.skyLight))
                                    }
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text("•")
                                            .font(.system(size: 14, weight: .heavy))
                                            .foregroundStyle(Theme.primaryBlue)
                                        Text(item.text)
                                            .font(.system(size: 14.5, weight: index == 0 ? .semibold : .regular))
                                            .foregroundStyle(Theme.textPrimary)
                                            .textSelection(.enabled)
                                            .lineSpacing(3)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        }
                    } else if let primary = yd.primaryTranslationZH, !primary.isEmpty {
                        Text(primary)
                            .font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.heading)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    if !yd.englishDefinitions.isEmpty {
                        Divider()
                        HStack(spacing: 6) {
                            Text("英文释义").font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Theme.primaryBlueDark)
                            BrandBadge(text: "WordNet", color: Theme.primaryBlue)
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(yd.englishDefinitions.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    if !item.pos.isEmpty {
                                        Text(item.pos)
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(Theme.primaryBlueDark)
                                            .frame(minWidth: 26, alignment: .leading)
                                    }
                                    Text(item.text)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(Theme.textPrimary)
                                        .textSelection(.enabled)
                                        .lineSpacing(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }
                } else if youdaoLoading {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在从有道词典获取释义、搭配与例句…")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 8)
                } else {
                    if !youdaoError.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Theme.orangeAccent)
                            Text(youdaoError).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button("重试") { Task { await loadYoudao(force: true) } }.toyOutline(Theme.orangeDeep, fontSize: 11)
                        }
                    } else {
                        Text("有道词典暂未返回释义，以下使用本机词典兜底。")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(hasYoudaoDefinitions ? Theme.skyLight.opacity(0.55) : Theme.surface2))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.primaryBlue.opacity(0.22)))

            // 默认只展示有道详情；本机词典仅在无网络 / 有道不可用时兜底
            if !hasYoudaoDefinitions && !youdaoLoading {
                localGlossCard(info: info, insight: insight, displayGloss: displayGloss)
                systemDictionarySection(insight)
            }
        }
    }

    private func localGlossCard(info: WordInfo, insight: WordInsight, displayGloss: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("本机词典（兜底）")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                sourcePill(insight.meaningSource.displayName, color: Theme.brandGreenDark)
                Spacer()
                Button { speaker.speak(info.raw.isEmpty ? raw : info.raw) } label: {
                    Image(systemName: "speaker.wave.2.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.primaryBlueDark)
                }.buttonStyle(.plain)
            }
            Text(displayGloss.isEmpty ? "本机词库暂未收录该词释义，可查看上方有道释义或点击下方「AI 深度解析」。" : displayGloss)
                .font(.system(size: 19, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let fullZh = info.e?.zh, !fullZh.isEmpty, fullZh != displayGloss {
                Text(fullZh).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(3)
            }
            if let wk = info.e?.wk, !wk.isEmpty {
                Text("弱读 / 语流：\(wk)").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF2FBE7)))
    }

    @ViewBuilder
    private var collocationsSection: some View {
        if let yd = youdaoDetail, !yd.collocations.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("高频词语搭配").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    BrandBadge(text: "有道词典", color: Theme.primaryBlue)
                }
                VStack(spacing: 0) {
                    ForEach(Array(yd.collocations.enumerated()), id: \.offset) { index, item in
                        Button {
                            relatedRequest = RelatedLookup(raw: item.phrase)
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.phrase).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.heading)
                                        .multilineTextAlignment(.leading)
                                    if !item.translation.isEmpty {
                                        Text(item.translation).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textSecondary)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < yd.collocations.count - 1 { Divider() }
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
        }
    }

    @ViewBuilder
    private func examplesSection(insight: WordInsight) -> some View {
        let ydExamples = youdaoDetail?.examples ?? []
        let localExamples = hasYoudaoDefinitions ? [] : localDictionaryExamples(insight)
        if !ydExamples.isEmpty || !localExamples.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("双语例句").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    Text("\(ydExamples.count + localExamples.count)").font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.softGray))
                    Spacer()
                    if !ydExamples.isEmpty { BrandBadge(text: "有道词典", color: Theme.primaryBlue) }
                }
                if !ydExamples.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(ydExamples.enumerated()), id: \.offset) { index, ex in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(index + 1). \(ex.en)")
                                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.heading)
                                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    if !ex.zh.isEmpty {
                                        Text(ex.zh).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Button { speaker.speak(ex.en, language: "en-US") } label: {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(Theme.primaryBlueDark)
                                        .frame(width: 24, height: 24)
                                        .background(Circle().fill(Theme.skyLight.opacity(0.85)))
                                }.buttonStyle(.plain).help("朗读例句（美音）")
                            }
                            if index < ydExamples.count - 1 { Divider() }
                        }
                    }
                }
                if !localExamples.isEmpty {
                    if !ydExamples.isEmpty {
                        Divider()
                        Text("macOS 系统词典例句").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(localExamples.enumerated()), id: \.offset) { _, ex in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("▸ \(ex.en)").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.heading)
                                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    if !ex.zh.isEmpty {
                                        Text(ex.zh).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Button { speaker.speak(ex.en, language: "en-US") } label: {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(Theme.primaryBlueDark)
                                        .frame(width: 24, height: 24)
                                        .background(Circle().fill(Theme.skyLight.opacity(0.85)))
                                }.buttonStyle(.plain).help("朗读例句（美音）")
                            }
                        }
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
        }
    }

    @ViewBuilder
    private func relationsSection(insight: WordInsight) -> some View {
        let synonyms = youdaoDetail?.synonyms ?? []
        let cognates = youdaoDetail?.cognates ?? []
        if !synonyms.isEmpty || !cognates.isEmpty || !insight.relatedWords.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("近义词 / 同根词").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    if !synonyms.isEmpty || !cognates.isEmpty { BrandBadge(text: "有道词典", color: Theme.primaryBlue) }
                }
                if !synonyms.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(synonyms.enumerated()), id: \.offset) { _, group in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    if !group.pos.isEmpty {
                                        Text(group.pos)
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(Theme.primaryBlueDark)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.skyLight))
                                    }
                                    if !group.translation.isEmpty {
                                        Text(group.translation)
                                            .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                                            .lineLimit(2)
                                    }
                                    Spacer(minLength: 0)
                                }
                                FlowLayout(spacing: 6, rowSpacing: 5, alignment: .leading) {
                                    ForEach(group.words, id: \.self) { word in
                                        Button {
                                            relatedRequest = RelatedLookup(raw: word)
                                        } label: {
                                            Text(word)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(Theme.heading)
                                                .padding(.horizontal, 9).padding(.vertical, 4)
                                                .background(Capsule().fill(Theme.skyLight.opacity(0.8)))
                                                .overlay(Capsule().strokeBorder(Theme.primaryBlue.opacity(0.2)))
                                        }
                                        .buttonStyle(.plain)
                                        .help("查询近义词「\(word)」")
                                    }
                                }
                            }
                        }
                    }
                }
                if !cognates.isEmpty {
                    if !synonyms.isEmpty {
                        Divider()
                        Text("同根词").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(cognates.enumerated()), id: \.offset) { index, cog in
                            Button {
                                relatedRequest = RelatedLookup(raw: cog.word)
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    if !cog.pos.isEmpty {
                                        Text(cog.pos)
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(Theme.primaryBlueDark)
                                            .frame(minWidth: 30, alignment: .leading)
                                    }
                                    Text(cog.word)
                                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.heading)
                                    Text(cog.translation)
                                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.textSecondary)
                                }
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if index < cognates.count - 1 { Divider() }
                        }
                    }
                }
                if !insight.relatedWords.isEmpty {
                    if !cognates.isEmpty || !synonyms.isEmpty {
                        Divider()
                        Text("本机词根关联").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    }
                    FlowWordChips(words: insight.relatedWords) { word in
                        relatedRequest = RelatedLookup(raw: word)
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
        }
    }

    @ViewBuilder
    private func formsSection(insight: WordInsight) -> some View {
        let forms = youdaoDetail?.wordForms ?? []
        let note = insight.deckInfo.note
        if !forms.isEmpty || !note.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("词形变化").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    if !forms.isEmpty { BrandBadge(text: "有道词典", color: Theme.primaryBlue) }
                }
                if !forms.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(forms.enumerated()), id: \.offset) { _, form in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(form.name)
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(Theme.primaryBlueDark)
                                    .frame(width: 64, alignment: .leading)
                                Text(form.value)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(Theme.textPrimary)
                                    .textSelection(.enabled)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                if !note.isEmpty {
                    if !forms.isEmpty { Divider() }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("词形线索").font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.textSecondary)
                        Text(note).font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
        }
    }

    @ViewBuilder
    private var etymologySection: some View {
        if let yd = youdaoDetail, !yd.etymologies.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("词源与记忆").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    BrandBadge(text: "有道词典", color: Theme.primaryBlue)
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(yd.etymologies.enumerated()), id: \.offset) { index, item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.text)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.textPrimary)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            if !item.source.isEmpty {
                                Text("来源：\(item.source)").font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                            }
                        }
                        if index < yd.etymologies.count - 1 { Divider() }
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
        }
    }

    @ViewBuilder
    private func grammarSection(insight: WordInsight) -> some View {
        let grammarNote = insight.formatted?.grammarNote ?? ""
        let weakForm = insight.deckInfo.e?.wk ?? ""
        if !grammarNote.isEmpty || !weakForm.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("语法与用法").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                if !grammarNote.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("语法说明").font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                        Text(grammarNote).font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary)
                            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !weakForm.isEmpty {
                    if !grammarNote.isEmpty { Divider() }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("弱读 / 语流").font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.amber)
                        Text(weakForm).font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary)
                            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
        }
    }

    private func memorySection(secs: [AISection]) -> some View {
        let headSecs = Array(secs.prefix(min(3, secs.count)))
        let restSecs = Array(secs.dropFirst(headSecs.count))
        return VStack(alignment: .leading, spacing: 10) {
            Text(overrideSections != nil ? "AI 解析" : "词根拆解与记忆")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
            ForEach(headSecs) { s in
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.h).font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text(s.t).font(.system(size: 13)).foregroundStyle(Theme.textPrimary).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !restSecs.isEmpty {
                DisclosureGroup(isExpanded: $showMore) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(restSecs) { s in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.h).font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.heading)
                                Text(s.t).font(.system(size: 13)).foregroundStyle(Theme.textPrimary).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.padding(.top, 8)
                } label: {
                    Text("展开全部 \(secs.count) 段详解").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                }.padding(.top, 2)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
    }

    private func contextSection(sentence s: Sentence) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("原句上下文").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                Spacer()
                Button { speaker.speak(s.text) } label: {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 13)).foregroundStyle(Theme.primaryBlueDark)
                }.buttonStyle(.plain)
            }
            Text(s.text).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.heading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                if let session {
                    Button { session.previewSentenceAudio(s) } label: {
                        Label("播放原声片段", systemImage: "play.circle.fill")
                            .font(.system(size: 12, weight: .bold))
                    }.buttonStyle(.plain).foregroundStyle(Theme.primaryBlueDark)
                }
                Spacer()
                Button { copyText(s.text, label: "原句") } label: {
                    Label("复制原句", systemImage: "doc.on.doc")
                        .font(.system(size: 11.5, weight: .semibold))
                }.buttonStyle(.plain).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
    }

    private func bottomActionArea(info: WordInfo, key: String, mainGloss: String,
                                 isSingleWord: Bool, collectionSaved: Bool, vid: String, startMs: Int) -> some View {
        VStack(spacing: 0) {
            // 固定操作区：AI 深度解析与在线翻译始终可见，不必滚动到底部
            HStack(spacing: 14) {
                Button {
                    runAi(info)
                } label: {
                    if aiLoading { ProgressView().controlSize(.small).padding(.trailing, 2) }
                    Label(overrideSections != nil ? "重新 AI 解析" : "AI 深度解析", systemImage: "sparkles")
                        .font(.system(size: 12, weight: .bold))
                }.buttonStyle(.plain).foregroundStyle(Theme.primaryBlueDark).disabled(aiLoading)
                Button {
                    Task { await loadYoudao(force: true) }
                } label: {
                    if youdaoLoading { ProgressView().controlSize(.small).padding(.trailing, 2) }
                    Label(youdaoDetail == nil ? "查询有道释义" : "刷新有道释义", systemImage: "book.closed")
                        .font(.system(size: 12, weight: .bold))
                }.buttonStyle(.plain).foregroundStyle(Theme.brandGreenDark)
                    .disabled(youdaoLoading)
                Spacer()
            }
            .padding(.top, 10)

            if !aiTag.isEmpty {
                Text(aiTag)
                    .font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }

            Divider().padding(.vertical, 12)

            // 底部操作行：单词进生词本，多词表达才进短语库；两者都会同步进 FSRS 复习中心。
            HStack(spacing: 12) {
                Spacer()
                Button {
                    if isSingleWord {
                        _ = app.toggleVocab(wordKey: key, atLabel: "今天")
                    } else {
                        app.togglePhrase(english: key, vid: vid, courseTitle: session?.course.title ?? "查词收藏",
                                         sec: session?.section.n ?? 0, si: ctxSi,
                                         startMs: startMs, endMs: ctxS?.endMs ?? (startMs + 1000),
                                         chinese: mainGloss)
                    }
                } label: {
                    Label(collectionSaved ? (isSingleWord ? "移出生词本" : "移出短语库") : (isSingleWord ? "加入生词本" : "加入短语库"),
                          systemImage: collectionSaved ? "checkmark" : (isSingleWord ? "bookmark" : "text.badge.plus"))
                }
                .toyPrimary(collectionSaved ? Theme.brandGreenDark : Theme.brandGreen, fontSize: 14)

                Button {
                    speaker.speak(key, language: "en-US")
                } label: {
                    Label("播放发音（美音）", systemImage: "speaker.wave.2.fill")
                }
                .toyOutline(Theme.primaryBlueDark, fontSize: 14)
            }
        }
    }

    private func copyText(_ text: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        app.showToast("已复制\(label)")
    }

    private func loadYoudao(force: Bool) async {
        if youdaoLoading { return }
        if !force, youdaoDetail != nil { return }
        let term = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty else { return }
        youdaoLoading = true
        youdaoError = ""
        let primary = await YoudaoDictionaryClient.shared.lookupEnglish(word: term)
        var detail = primary
        if detail == nil {
            let lemma = SystemDictionary.lemma(of: term)
            if lemma != term, !lemma.isEmpty {
                detail = await YoudaoDictionaryClient.shared.lookupEnglish(word: lemma)
            }
        }
        guard !Task.isCancelled else {
            youdaoLoading = false
            return
        }
        if let detail, !detail.isEmpty {
            youdaoDetail = detail
        } else {
            youdaoError = "有道词典暂未查询到「\(term)」，请检查网络后重试；本机词典仍然可用。"
        }
        youdaoLoading = false
    }

    private func sourcePill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(0.10)))
    }

    /// 词根词缀拆解 + 同根/关联单词（迁移自 snapper 的词根族引擎，融合 Anki 词条数据）
    @ViewBuilder
    private func morphologySection(_ insight: WordInsight) -> some View {
        if !insight.combinedMorphemes.isEmpty || !(insight.morphology?.rootLabel ?? "").isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("词根词缀").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
                if !insight.combinedMorphemes.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(Array(insight.combinedMorphemes.enumerated()), id: \.offset) { _, part in
                            let color = part.kind == .prefix ? Theme.primaryBlueDark : (part.kind == .suffix ? Theme.amber : Theme.brandGreenDark)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(part.kind.displayName).font(.system(size: 9, weight: .bold)).foregroundStyle(color)
                                Text(part.text).font(.system(size: 15, weight: .heavy)).foregroundStyle(Theme.heading)
                                Text(part.meaning).font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 9).padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10).fill(color.opacity(0.08)))
                        }
                    }
                }
                if let rootLabel = insight.morphology?.rootLabel, !rootLabel.isEmpty {
                    Text("词根家族：\(rootLabel)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
        }
    }

    /// macOS 系统词典（本机牛津英汉双解）结构化义项与双语例句
    @ViewBuilder
    private func systemDictionarySection(_ insight: WordInsight) -> some View {
        if let formatted = insight.formatted, !formatted.senses.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("macOS 系统词典 · 义项与例句").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                if let grammar = formatted.grammarNote, !grammar.isEmpty {
                    Text(grammar).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let headSenses = Array(formatted.senses.prefix(showAllSenses ? formatted.senses.count : 3))
                ForEach(headSenses) { sense in
                    VStack(alignment: .leading, spacing: 4) {
                        // 多子义项时直接列出子义项，避免与核心句重复；单子义项只显示核心句并保留领域标签
                        let subList = sense.subMeanings.count > 1 ? sense.subMeanings : []
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(sense.badge).font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.primaryBlueDark)
                            if let pos = sense.posSection, !pos.isEmpty {
                                Text(pos).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textSecondary)
                            }
                            if subList.isEmpty {
                                Text(sense.coreMeaning).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textPrimary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let cue = sense.subMeanings.first?.cue, !cue.isEmpty {
                                    Text(cue).font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.amber)
                                }
                            }
                        }
                        ForEach(subList) { sub in
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                if let cue = sub.cue, !cue.isEmpty {
                                    Text(cue).font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.amber)
                                }
                                Text(sub.meaning).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                if formatted.senses.count > 3 {
                    Button(showAllSenses ? "收起义项" : "展开全部 \(formatted.senses.count) 个义项") {
                        showAllSenses.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
        }
    }

    private func runAi(_ info: WordInfo) {
        aiLoading = true
        aiErr = ""
        Task {
            do {
                var prompt = AiTemplates.wordPromptWithContext(info: info, ctxS: ctxS)
                let savedGlosses = app.srsDeck.all.filter { $0.kind == "word" && !$0.front.isEmpty }
                    .map { SavedGloss(term: $0.front, meaning: $0.back) }
                let insight = WordInsightBuilder.build(deck: app.deck, raw: raw, savedVocabulary: savedGlosses)
                let extra = insight.aiContext()
                if !extra.isEmpty {
                    prompt += "\n以下是本机 Anki 词库、macOS 系统词典与词根引擎已查到的真实资料，请优先参考并与之保持一致，不要编造词根或释义：\n" + extra
                }
                let r = try await APIClient.shared.ai(app.baseURL, kind: "word", prompt: prompt)
                if let text = r.text, !text.isEmpty {
                    let parsed = AiTemplates.splitLlm(word: true, text: text)
                    overrideSections = parsed.isEmpty ? nil : parsed
                    aiTag = AiTemplates.tagLlm(r.model)
                }
            } catch {
                aiErr = "LLM 暂不可用（\(error.localizedDescription)），已保留本地词根模板讲解。"
                aiTag = AiTemplates.TAG_LOCAL
            }
            aiLoading = false
        }
    }
}

/// 关联词芯片流：点击任一关联词即可继续查词（同根词族 / Anki 同根形近词）。
private struct FlowWordChips: View {
    let words: [RelatedMorphologyWord]
    let onTap: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(words) { rw in
                Button { onTap(rw.word) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(rw.word).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.primaryBlueDark).lineLimit(1)
                        if !rw.meaning.isEmpty {
                            Text(rw.meaning).font(.system(size: 10)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.borderGray))
                }
                .buttonStyle(.plain)
                .help(rw.breakdown.isEmpty ? "点击查询 \(rw.word)" : "\(rw.breakdown) · 点击查询 \(rw.word)")
            }
        }
    }
}
