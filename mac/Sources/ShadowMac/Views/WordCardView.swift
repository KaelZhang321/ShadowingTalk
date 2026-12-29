import SwiftUI
import AppKit
import ShadowCore

@MainActor
final class SpeechSpeaker: ObservableObject {
    let synth = NSSpeechSynthesizer()
    init() {
        if let en = NSSpeechSynthesizer.availableVoices.first(where: { $0.rawValue.contains("en_US") || $0.rawValue.contains("en-US") }) {
            synth.setVoice(en)
        }
        synth.rate = 165
    }
    func speak(_ text: String) {
        if synth.isSpeaking { synth.stopSpeaking() }
        synth.startSpeaking(text)
    }
}

struct WordCardContext: Identifiable {
    let id = UUID()
    let raw: String
    let ctxS: Sentence?
    let ctxSi: Int
    let ctxWi: Int
}

/// 点击关联词后再开一张词典卡（嵌套 sheet），不打断当前学习流程。
private struct RelatedLookup: Identifiable {
    let id = UUID()
    let raw: String
}

struct WordCardSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var speaker = SpeechSpeaker()

    let raw: String
    let ctxS: Sentence?
    let ctxSi: Int
    let ctxWi: Int
    var session: PracticeSession? = nil

    @State private var overrideSections: [AISection]? = nil
    @State private var aiTag: String = ""
    @State private var aiLoading = false
    @State private var aiErr = ""
    @State private var showMore = false
    @State private var showAllSenses = false
    @State private var insightOverride: WordInsight? = nil
    @State private var onlineLoading = false
    @State private var onlineErr = ""
    @State private var relatedRequest: RelatedLookup? = nil

    init(ctx: WordCardContext, session: PracticeSession? = nil) {
        self.raw = ctx.raw; self.ctxS = ctx.ctxS; self.ctxSi = ctx.ctxSi; self.ctxWi = ctx.ctxWi
        self.session = session
    }

    init(raw: String, sentence: Sentence? = nil) {
        self.raw = raw; self.ctxS = sentence; self.ctxSi = 0; self.ctxWi = 0
        self.session = nil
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
        let insight = insightOverride ?? WordInsightBuilder.build(deck: app.deck, raw: raw, savedVocabulary: savedGlosses)
        let displayGloss = insight.primaryMeaning.isEmpty ? mainGloss : insight.primaryMeaning
        let vid = session?.course.id ?? "wordlookup"
        let startMs = ctxS?.startMs ?? Int(Date().timeIntervalSince1970 * 1000)
        let phraseSaved = app.isPhraseSaved(english: key, vid: vid, startMs: startMs)

        VStack(spacing: 0) {
            // 顶部：单词 + 词性灰标签 + 音标 + 右上 X 关闭
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(info.raw.isEmpty ? raw : info.raw)
                        .font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.heading)
                    HStack(spacing: 8) {
                        Text(info.e?.ps.isEmpty == false ? (info.e?.ps ?? "英文单词") : "英文单词")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.softGray))
                        if !insight.ipa.isEmpty {
                            Text(insight.ipa.contains("BrE") ? insight.ipa : "/\(insight.ipa)/")
                                .font(.system(size: insight.ipa.contains("BrE") ? 11 : 14))
                                .foregroundStyle(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !info.note.isEmpty {
                        Text(info.note).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                    }
                    HStack(spacing: 6) {
                        sourcePill(insight.meaningSource.displayName, color: Theme.brandGreenDark)
                        if insight.formatted != nil {
                            sourcePill("系统词典详解", color: Theme.primaryBlueDark)
                        }
                        if let t = insight.onlineTranslation {
                            sourcePill(t.provider.meaningSource.displayName, color: Theme.amber)
                        }
                    }
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textPrimary)
                        .frame(width: 32, height: 32).background(Circle().fill(Theme.softGray))
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }
            .padding(.bottom, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 中文义项（浅绿框 + 右上小喇叭）
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("中文义项").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                            Spacer()
                            Button { speaker.speak(key) } label: {
                                Image(systemName: "speaker.wave.2.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.primaryBlueDark)
                            }.buttonStyle(.plain)
                        }
                        Text(displayGloss.isEmpty ? "本机词库暂未收录该词释义，可点下方「在线翻译」或「AI 深度解析」获取讲解" : displayGloss)
                            .font(.system(size: 21, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let fullZh = info.e?.zh, !fullZh.isEmpty, fullZh != displayGloss {
                            Text(fullZh).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(3)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF2FBE7)))

                    if let t = insight.onlineTranslation, !t.text.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(t.provider.meaningSource.displayName)
                                .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.amber)
                            Text(t.text).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: 0xF8FAFC)))
                    }

                    morphologySection(insight)
                    systemDictionarySection(insight)

                    // 词根与讲解（展示前 3 段核心内容，其余收进展开区）
                    let headSecs = Array(secs.prefix(min(3, secs.count)))
                    let restSecs = Array(secs.dropFirst(headSecs.count))
                    VStack(alignment: .leading, spacing: 10) {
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

                    // 原句上下文
                    if let s = ctxS {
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
                            }
                        }
                        .padding(15)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF8FAFC)))
                    }

                    if !aiErr.isEmpty {
                        Text(aiErr).font(.system(size: 11)).foregroundStyle(Theme.red)
                    }
                }
            }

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
                    runOnlineTranslation(insight)
                } label: {
                    if onlineLoading { ProgressView().controlSize(.small).padding(.trailing, 2) }
                    Label(onlineButtonTitle, systemImage: "network")
                        .font(.system(size: 12, weight: .bold))
                }.buttonStyle(.plain).foregroundStyle(Theme.brandGreenDark)
                    .disabled(onlineLoading || TranslationPreferences.provider == .off)
                Spacer()
            }
            .padding(.top, 10)
            if !aiTag.isEmpty || !onlineErr.isEmpty {
                Text(!onlineErr.isEmpty ? onlineErr : aiTag)
                    .font(.system(size: 10.5)).foregroundStyle(onlineErr.isEmpty ? Theme.textSecondary : Theme.red)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }

            Divider().padding(.vertical, 12)

            // 底部操作行（对齐参考：书签 + 绿色「加入短语库」立体钮 + 白底「播放发音」）
            HStack(spacing: 12) {
                Button {
                    _ = app.toggleVocab(wordKey: key, atLabel: "今天")
                    app.showToast(inVocab ? "已移出生词本" : "已加入生词本")
                } label: {
                    Image(systemName: inVocab ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(inVocab ? Theme.brandGreenDark : Theme.textSecondary)
                        .frame(width: 42, height: 42)
                        .background(RoundedRectangle(cornerRadius: 12).fill(inVocab ? Theme.greenTint : Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.borderGray, lineWidth: 1.2))
                }
                .buttonStyle(.plain)
                .help(inVocab ? "移出生词本" : "加入生词本")

                Spacer()

                Button {
                    app.togglePhrase(english: key, vid: vid, courseTitle: session?.course.title ?? "查词收藏",
                                     sec: session?.section.n ?? 0, si: ctxSi,
                                     startMs: startMs, endMs: ctxS?.endMs ?? (startMs + 1000),
                                     chinese: mainGloss)
                } label: {
                    Label(phraseSaved ? "移出短语库" : "加入短语库", systemImage: phraseSaved ? "checkmark" : "text.badge.plus")
                }
                .toyPrimary(phraseSaved ? Theme.brandGreenDark : Theme.brandGreen, fontSize: 14)

                Button {
                    speaker.speak(key)
                } label: {
                    Text("播放发音")
                }
                .toyOutline(Theme.primaryBlueDark, fontSize: 14)
            }
        }
        .padding(24)
        .frame(width: 600, height: 700)
        .background(Color.white)
        .onDisappear { speaker.synth.stopSpeaking() }
        .sheet(item: $relatedRequest) { req in
            WordCardSheet(raw: req.raw)
        }
    }

    private var onlineButtonTitle: String {
        switch TranslationPreferences.provider {
        case .off: return "在线翻译已关闭"
        case .google: return insightOverride?.onlineTranslation == nil ? "Google 在线翻译" : "重新 Google 翻译"
        case .deepl: return insightOverride?.onlineTranslation == nil ? "DeepL 在线翻译" : "重新 DeepL 翻译"
        }
    }

    private var onlineHint: String {
        switch TranslationPreferences.provider {
        case .off: return "可在「设置 → 词典与翻译」开启 Google 或 DeepL"
        case .google: return "Google 免费翻译（免 Key，仅发送当前单词）"
        case .deepl: return DeepLKeyStore.hasKey ? "DeepL Key 已存钥匙串，点击即翻译" : "需先在「设置 → 词典与翻译」保存 DeepL Key"
        }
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
        if !insight.combinedMorphemes.isEmpty || !insight.relatedWords.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("词根词缀 · 关联单词").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.textSecondary)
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
                if !insight.relatedWords.isEmpty {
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
                        ForEach(sense.examples.prefix(2)) { example in
                            VStack(alignment: .leading, spacing: 1) {
                                Text("▸ \(example.english)").font(.system(size: 11.5)).foregroundStyle(Theme.heading)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let zh = example.chinese, !zh.isEmpty {
                                    Text("  \(zh)").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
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

    private func runOnlineTranslation(_ insight: WordInsight) {
        let provider = TranslationPreferences.provider
        guard provider != .off, !onlineLoading else { return }
        onlineLoading = true
        onlineErr = ""
        Task {
            do {
                let translation = try await OnlineTranslateService.translate(insight.lemma.isEmpty ? insight.raw : insight.lemma,
                                                                            provider: provider)
                insightOverride = insight.applying(translation)
            } catch {
                onlineErr = error.localizedDescription
            }
            onlineLoading = false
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
                let insight = insightOverride ?? WordInsightBuilder.build(deck: app.deck, raw: raw, savedVocabulary: savedGlosses)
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
