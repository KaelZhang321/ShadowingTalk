import SwiftUI

/// Parrot Shadowing 2.0 — Immersive Word Dictionary Panel (with Synonym Back-Navigation)
struct DictionarySheetView: View {
    let word: String
    let historyCount: Int
    let hints: [Material.PronunciationChange]
    let sentenceText: String?
    let youdaoDetail: YoudaoWordDetail?
    let youdaoLoading: Bool
    let youdaoError: String?
    let collectionFeedback: String?
    let onSpeak: (String, String) -> Void
    let onLookupWord: (String) -> Void
    let onGoBack: () -> Void
    let onRetryYoudao: () -> Void
    let onSaveWord: (String) -> Void

    @EnvironmentObject private var account: AccountSession
    @ObservedObject private var aiService = AIService.shared
    private let entry: Lexicon.Word?
    @State private var showAllSenses = false
    @State private var aiWordEntry: AILessonEntry?
    @State private var aiExpanded = false

    init(
        word: String,
        historyCount: Int,
        hints: [Material.PronunciationChange],
        sentenceText: String?,
        youdaoDetail: YoudaoWordDetail?,
        youdaoLoading: Bool,
        youdaoError: String?,
        collectionFeedback: String?,
        onSpeak: @escaping (String, String) -> Void,
        onLookupWord: @escaping (String) -> Void,
        onGoBack: @escaping () -> Void,
        onRetryYoudao: @escaping () -> Void,
        onSaveWord: @escaping (String) -> Void
    ) {
        self.word = word
        self.historyCount = historyCount
        self.hints = hints
        self.sentenceText = sentenceText
        self.youdaoDetail = youdaoDetail
        self.youdaoLoading = youdaoLoading
        self.youdaoError = youdaoError
        self.collectionFeedback = collectionFeedback
        self.onSpeak = onSpeak
        self.onLookupWord = onLookupWord
        self.onGoBack = onGoBack
        self.onRetryYoudao = onRetryYoudao
        self.onSaveWord = onSaveWord
        self.entry = LexiconStore.lookup(word)
    }

    private var displayWord: String {
        if !word.isEmpty { return word }
        return entry?.raw ?? word
    }
    private var localIpa: String? {
        guard let ipa = entry?.ipa, !ipa.isEmpty else { return nil }
        return ipa.contains("BrE") ? ipa : "/\(ipa)/"
    }
    private var posTag: String {
        youdaoDetail?.definitions.first(where: { !$0.pos.isEmpty })?.pos ?? entry?.partOfSpeech ?? ""
    }
    private var youdaoHasMeaning: Bool {
        guard let d = youdaoDetail else { return false }
        return !(d.primaryTranslationZH ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !d.definitions.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if historyCount > 0 {
                Button(action: onGoBack) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                        Text("返回上一词").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Brand.cyan)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Brand.cyan.opacity(0.12), in: Capsule())
                }
                .buttonStyle(PressScaleButtonStyle())
            }

            wordHeroHeader

            if youdaoLoading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).tint(Brand.cyan)
                    Text("正在查询有道词典…")
                        .font(.system(size: 13)).foregroundStyle(Brand.muted)
                    Spacer()
                }
                .contentSurface(padding: 14, radius: 16)
            } else if let detail = youdaoDetail, !detail.isEmpty {
                youdaoSections(detail)
            } else if let youdaoError {
                VStack(alignment: .leading, spacing: 10) {
                    Text(youdaoError).font(.system(size: 13)).foregroundStyle(Brand.muted)
                    Button("重试有道查询", action: onRetryYoudao).buttonStyle(GhostButtonStyle())
                }
                .contentSurface(padding: 14, radius: 16)
            }

            if let entry {
                if !youdaoHasMeaning {
                    localMeaningCard(entry)
                }
                morphologySection(entry)
                systemDictionarySection(entry)
            } else if youdaoDetail == nil && !youdaoLoading && youdaoError == nil {
                Notice(text: "本机词库暂未收录该词释义。")
            }

            if !hints.isEmpty { pronunciationHintsSection }
            if let sentenceText, !sentenceText.isEmpty { sentenceContextSection(sentenceText) }

            aiWordSection

            VStack(spacing: 10) {
                Button("收藏单词（自动加入 FSRS 复习）") { onSaveWord(displayWord) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(displayWord.isEmpty)

                if let collectionFeedback {
                    Text(collectionFeedback)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Brand.success)
                }
            }

            Text("释义与例句来自有道公开词典；词根与系统释义来自 Mac 本机词库；AI 精讲调用你在「设置 → 大模型配置」中配置的 OpenAI 协议接口（支持 DeepSeek / 千问 / 豆包）。")
                .font(.system(size: 11))
                .foregroundStyle(Brand.muted)
                .lineSpacing(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var aiWordSection: some View {
        let key = AIService.cacheKey(kind: "word", text: displayWord)
        let cached = aiWordEntry ?? aiService.cachedEntry(kind: "word", text: displayWord)
        let loading = aiService.loadingKey == key

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.violet)
                    Text("AI 语境精讲")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                }
                Spacer()
                if cached == nil && !loading {
                    Button("生成精讲") {
                        aiExpanded = true
                        Task {
                            aiWordEntry = await aiService.fetchLesson(
                                kind: "word",
                                text: displayWord,
                                translation: sentenceText,
                                forceRefresh: false
                            )
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Brand.violet)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .background(Brand.violet.opacity(0.12), in: Capsule())
                    .buttonStyle(PressScaleButtonStyle())
                }
            }
            if loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Brand.violet)
                    Text("正在调用 \(LLMConfigStore.shared.selectedProvider.displayName) 生成语境精讲…")
                        .font(.system(size: 12))
                        .foregroundStyle(Brand.muted)
                }
            } else if let cached {
                AILessonMarkdownBody(content: cached.content)
            } else if aiExpanded, let err = aiService.lastError {
                VStack(alignment: .leading, spacing: 10) {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if aiService.needsLLMConfig {
                        NavigationLink {
                            LLMSettingsView {
                                Task {
                                    aiWordEntry = await aiService.fetchLesson(
                                        kind: "word",
                                        text: displayWord,
                                        translation: sentenceText,
                                        forceRefresh: true
                                    )
                                }
                            }
                        } label: {
                            Text("前往配置大模型密钥")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 34)
                                .background(Brand.violet, in: Capsule())
                        }
                        .buttonStyle(PressScaleButtonStyle())
                    }
                }
            } else {
                Text("结合当前例句语境，调用远端大模型一键拆解核心用法、连读与地道搭配。")
                    .font(.system(size: 12))
                    .foregroundStyle(Brand.muted)
            }
        }
        .contentSurface(padding: 14, radius: 16)
    }

    // MARK: - Editorial Headword Hero

    private var wordHeroHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(displayWord)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .textSelection(.enabled)
                if !posTag.isEmpty {
                    Badge(posTag, color: Brand.muted)
                }
                Spacer(minLength: 0)
                Button {
                    onSpeak(displayWord, "en-US")
                    Haptics.selection()
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Brand.onPrimary)
                        .frame(width: 44, height: 44)
                        .background(Brand.buttonFill, in: Circle())
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.94))
                .accessibilityLabel("播放 \(displayWord) 发音")
            }

            phoneticRow

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if youdaoLoading {
                        Badge("有道查询中", color: Brand.cyan)
                    } else if let d = youdaoDetail, !d.isEmpty {
                        Badge("有道词典", color: Brand.cyan)
                    }
                    if let entry {
                        Badge(entry.meaningSource, color: Brand.success)
                    }
                }
            }
        }
    }

    @ViewBuilder private var phoneticRow: some View {
        let us = youdaoDetail?.phoneticUS?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let uk = youdaoDetail?.phoneticUK?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !us.isEmpty || !uk.isEmpty {
            HStack(spacing: 8) {
                if !us.isEmpty {
                    phoneticButton(label: "美", ipa: us, lang: "en-US")
                }
                if !uk.isEmpty {
                    phoneticButton(label: "英", ipa: uk, lang: "en-GB")
                }
            }
        } else if let localIpa {
            Button {
                onSpeak(displayWord, "en-US"); Haptics.selection()
            } label: {
                HStack(spacing: 6) {
                    Text(localIpa).font(.system(size: 16)).foregroundStyle(Brand.muted)
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.cyan)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Brand.surface, in: Capsule())
                .overlay(Capsule().stroke(Brand.line, lineWidth: AppMetrics.hairline))
            }
            .buttonStyle(PressScaleButtonStyle())
        }
    }

    private func phoneticButton(label: String, ipa: String, lang: String) -> some View {
        Button {
            onSpeak(displayWord, lang)
            Haptics.selection()
        } label: {
            HStack(spacing: 6) {
                Text(label).font(.system(size: 11, weight: .bold)).foregroundStyle(Brand.cyan)
                Text("/\(ipa)/").font(.system(size: 15, weight: .medium)).foregroundStyle(Brand.ink)
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.cyan)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Brand.surface, in: Capsule())
            .overlay(Capsule().stroke(Brand.line, lineWidth: AppMetrics.hairline))
            .frame(minHeight: 40)
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel("播放\(label)式发音 /\(ipa)/")
    }

    // MARK: - Youdao Detail Cards

    @ViewBuilder private func youdaoSections(_ detail: YoudaoWordDetail) -> some View {
        let primary = (detail.primaryTranslationZH ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty || !detail.definitions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if !primary.isEmpty {
                    Text(primary)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(detail.definitions.indices, id: \.self) { i in
                    let item = detail.definitions[i]
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if !item.pos.isEmpty {
                            Text(item.pos)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Brand.cyan)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Brand.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                        }
                        Text(item.text).font(.system(size: 14)).foregroundStyle(Brand.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !detail.englishDefinitions.isEmpty {
                    DisclosureGroup("英文释义 (\(detail.englishDefinitions.count))") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(detail.englishDefinitions.indices, id: \.self) { i in
                                let item = detail.englishDefinitions[i]
                                Text((item.pos.isEmpty ? "" : "\(item.pos) ") + item.text)
                                    .font(.system(size: 13)).foregroundStyle(Brand.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }.padding(.top, 6)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .tint(Brand.cyan)
                }
            }
            .contentSurface(padding: 15, radius: 18)
        }

        if !detail.examples.isEmpty {
            let examples = Array(detail.examples.prefix(6))
            VStack(alignment: .leading, spacing: 12) {
                sectionLabel("EXAMPLES · 双语例句")
                ForEach(examples.indices, id: \.self) { i in
                    let ex = examples[i]
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ex.en)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Brand.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            if !ex.zh.isEmpty {
                                Text(ex.zh)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Brand.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 4)
                        Button {
                            onSpeak(ex.en, "en-US"); Haptics.selection()
                        } label: {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Brand.cyan)
                                .frame(width: 38, height: 38)
                                .background(Brand.surface2, in: Circle())
                        }
                        .buttonStyle(PressScaleButtonStyle())
                        .accessibilityLabel("播放例句：\(ex.en)")
                    }
                    if i < examples.count - 1 { Divider().overlay(Brand.line) }
                }
            }
            .contentSurface(padding: 15, radius: 18)
        }

        if !detail.synonyms.isEmpty || !detail.cognates.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionLabel("SYNONYMS & COGNATES · 近义与同根")
                let synWords = detail.synonyms.flatMap(\.words)
                if !synWords.isEmpty {
                    WordFlowLayout(spacing: 7, lineSpacing: 7) {
                        ForEach(Array(synWords.prefix(12)), id: \.self) { syn in
                            Button {
                                Haptics.selection()
                                onLookupWord(syn)
                            } label: {
                                Text(syn)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Brand.ink)
                                    .padding(.horizontal, 11).padding(.vertical, 6)
                                    .background(Brand.surface2, in: Capsule())
                                    .overlay(Capsule().stroke(Brand.line, lineWidth: AppMetrics.hairline))
                            }
                            .buttonStyle(PressScaleButtonStyle())
                        }
                    }
                }
                if !detail.cognates.isEmpty {
                    Divider().overlay(Brand.line)
                    ForEach(detail.cognates.prefix(6).indices, id: \.self) { i in
                        let cog = detail.cognates[i]
                        Button {
                            Haptics.selection()
                            onLookupWord(cog.word)
                        } label: {
                            HStack {
                                Text(cog.word).font(.system(size: 14, weight: .semibold)).foregroundStyle(Brand.cyan)
                                if !cog.pos.isEmpty {
                                    Text(cog.pos).font(.system(size: 11)).foregroundStyle(Brand.muted)
                                }
                                Spacer()
                                Text(cog.translation).font(.system(size: 12)).foregroundStyle(Brand.muted).lineLimit(1)
                            }
                            .frame(minHeight: 32)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .contentSurface(padding: 15, radius: 18)
        }

        if !detail.collocations.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("COLLOCATIONS · 常见搭配")
                ForEach(detail.collocations.prefix(8).indices, id: \.self) { i in
                    let col = detail.collocations[i]
                    HStack(alignment: .firstTextBaseline) {
                        Text(col.phrase).font(.system(size: 14, weight: .semibold)).foregroundStyle(Brand.ink)
                        Spacer(minLength: 8)
                        Text(col.translation).font(.system(size: 12)).foregroundStyle(Brand.muted).multilineTextAlignment(.trailing)
                    }
                }
            }
            .contentSurface(padding: 15, radius: 18)
        }
    }

    // MARK: - Local Lexicon Fallback & Morphology

    private func localMeaningCard(_ entry: Lexicon.Word) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionLabel("本机词库释义")
            Text(entry.primaryMeaning.isEmpty ? "本机词库暂未收录释义" : entry.primaryMeaning)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Brand.ink)
            if let full = entry.fullZh, !full.isEmpty, full != entry.primaryMeaning {
                Text(full).font(.system(size: 13)).foregroundStyle(Brand.muted)
            }
        }
        .contentSurface(padding: 15, radius: 18, accentBorder: Brand.cyan)
    }

    @ViewBuilder private func morphologySection(_ entry: Lexicon.Word) -> some View {
        if !entry.morphemes.isEmpty || !(entry.rootLabel ?? "").isEmpty || !entry.relatedWords.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionLabel("MORPHOLOGY · 词根词缀")
                if !entry.morphemes.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 8) {
                        ForEach(Array(entry.morphemes.enumerated()), id: \.offset) { _, part in
                            let tone = part.kind == "prefix" ? Brand.cyan : (part.kind == "suffix" ? Brand.amber : Brand.success)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(part.kindName).font(.system(size: 10, weight: .bold)).foregroundStyle(tone)
                                Text(part.text).font(.system(size: 14, weight: .bold)).foregroundStyle(Brand.ink)
                                Text(part.meaning).font(.system(size: 11)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(tone.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                if !entry.relatedWords.isEmpty {
                    WordFlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(entry.relatedWords.prefix(10), id: \.self) { rel in
                            Button {
                                Haptics.selection()
                                onLookupWord(rel.word)
                            } label: {
                                Text(rel.word)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Brand.ink)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Brand.surface2, in: Capsule())
                            }
                            .buttonStyle(PressScaleButtonStyle())
                        }
                    }
                }
            }
            .contentSurface(padding: 15, radius: 18)
        }
    }

    @ViewBuilder private func systemDictionarySection(_ entry: Lexicon.Word) -> some View {
        if let formatted = entry.formatted, !formatted.senses.isEmpty {
            let visible = showAllSenses ? formatted.senses : Array(formatted.senses.prefix(2))
            VStack(alignment: .leading, spacing: 10) {
                sectionLabel("SYSTEM DICTIONARY · 详解")
                ForEach(Array(visible.enumerated()), id: \.offset) { idx, sense in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(sense.badge).font(.system(size: 12, weight: .bold)).foregroundStyle(Brand.cyan)
                            Text(sense.coreMeaning).font(.system(size: 14, weight: .semibold)).foregroundStyle(Brand.ink)
                        }
                        ForEach(Array(sense.examples.prefix(1).enumerated()), id: \.offset) { _, ex in
                            Text("▸ \(ex.english)").font(.system(size: 12)).foregroundStyle(Brand.muted)
                        }
                    }
                    if idx < visible.count - 1 { Divider().overlay(Brand.line) }
                }
                if formatted.senses.count > 2 {
                    Button(showAllSenses ? "收起" : "展开全部 \(formatted.senses.count) 个义项") {
                        showAllSenses.toggle()
                    }
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.cyan)
                }
            }
            .contentSurface(padding: 15, radius: 18)
        }
    }

    private var pronunciationHintsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("PRONUNCIATION · 连读与弱读")
            ForEach(hints.indices, id: \.self) { i in
                let hint = hints[i]
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(hint.type)  \(hint.from)\(hint.to?.isEmpty == false ? " → \(hint.to!)" : "")")
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Brand.liaison)
                    if let detail = hint.hint, !detail.isEmpty {
                        Text(detail).font(.system(size: 12)).foregroundStyle(Brand.muted)
                    }
                }
            }
        }
        .contentSurface(padding: 15, radius: 18, accentBorder: Brand.liaison)
    }

    private func sentenceContextSection(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionLabel("CONTEXT · 原句")
                Spacer()
                Button {
                    onSpeak(text, "en-US"); Haptics.selection()
                } label: {
                    Label("朗读原句", systemImage: "speaker.wave.2.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.cyan)
                }
                .buttonStyle(.plain)
            }
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Brand.ink)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .contentSurface(padding: 15, radius: 18)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .tracking(1.4)
            .foregroundStyle(Brand.muted)
    }
}
