import SwiftUI
import AppKit
import ShadowCore

@MainActor
final class SpeechSpeaker: ObservableObject {
    private let synth = NSSpeechSynthesizer()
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
    @State private var showPrompt = false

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

        VStack(spacing: 0) {
            // 头部
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(info.raw.isEmpty ? raw : info.raw).font(.system(size: 32, weight: .bold))
                    if let e = info.e, !e.p.isEmpty {
                        Text("/\(e.p)/").font(.title3).foregroundStyle(.secondary)
                    }
                    if let e = info.e, !e.ps.isEmpty {
                        BrandBadge(text: e.ps, color: Theme.teal)
                    }
                    Spacer()
                    Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                if !info.note.isEmpty {
                    Text(info.note).font(.callout).foregroundStyle(Theme.orangeDeep)
                }
                HStack(spacing: 10) {
                    Button { speaker.speak(key) } label: { Label("朗读单词", systemImage: "speaker.wave.2.fill") }
                        .buttonStyle(.bordered)
                    if let s = ctxS, let session {
                        Button { session.previewSentenceAudio(s) } label: { Label("播放所在原句", systemImage: "play.circle") }
                            .buttonStyle(.bordered)
                    }
                    Button {
                        _ = app.toggleVocab(wordKey: key, atLabel: "今天")
                    } label: {
                        Label(inVocab ? "移出生词本" : "加入生词本", systemImage: inVocab ? "checkmark.book.fill" : "book.badge.plus")
                    }.buttonStyle(.borderedProminent).tint(inVocab ? Theme.teal : Theme.orange)

                    Spacer()
                    Button {
                        runAi(info)
                    } label: {
                        if aiLoading { ProgressView().controlSize(.small).padding(.trailing, 4) }
                        Label(overrideSections != nil ? "重新 LLM 解析" : "AI 深度解析", systemImage: "sparkles")
                    }.buttonStyle(.bordered).tint(Theme.violet).disabled(aiLoading)
                }
                Text(aiTag.isEmpty ? "当前来源：内置词库与词根本地模板" : aiTag)
                    .font(.caption).foregroundStyle(.secondary)
                if !aiErr.isEmpty {
                    Text(aiErr).font(.caption).foregroundStyle(Theme.red)
                }
            }
            .padding(20).background(Theme.surface)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(secs) { s in
                        VStack(alignment: .leading, spacing: 7) {
                            Text(s.h).font(.headline).foregroundStyle(Theme.orangeDeep)
                            Text(s.t).font(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 11).fill(Theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.stroke))
                    }

                    DisclosureGroup("查看发给 LLM 的提示词（仅调试/核对用）", isExpanded: $showPrompt) {
                        Text(AiTemplates.wordPromptWithContext(info: info, ctxS: ctxS))
                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.raised))
                    }.font(.caption).foregroundStyle(.secondary)
                }.padding(18)
            }
        }
        .frame(minWidth: 620, idealWidth: 700, minHeight: 600)
        .background(Theme.surface2)
    }

    private func runAi(_ info: WordInfo) {
        aiLoading = true
        aiErr = ""
        Task {
            do {
                let prompt = AiTemplates.wordPromptWithContext(info: info, ctxS: ctxS)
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
