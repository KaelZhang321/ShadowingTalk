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
                        if let p = info.e?.p, !p.isEmpty {
                            Text("/\(p)/").font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    if !info.note.isEmpty {
                        Text(info.note).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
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
                        Text(mainGloss.isEmpty ? "内置词库暂未收录该词释义，可点击下方「AI 深度解析」获取讲解" : mainGloss)
                            .font(.system(size: 21, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let fullZh = info.e?.zh, !fullZh.isEmpty, fullZh != mainGloss {
                            Text(fullZh).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(3)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color(hex: 0xF2FBE7)))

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

                    // AI 深度解析行
                    HStack(spacing: 10) {
                        Button {
                            runAi(info)
                        } label: {
                            if aiLoading { ProgressView().controlSize(.small).padding(.trailing, 2) }
                            Label(overrideSections != nil ? "重新 AI 解析" : "AI 深度解析", systemImage: "sparkles")
                                .font(.system(size: 12, weight: .bold))
                        }.buttonStyle(.plain).foregroundStyle(Theme.primaryBlueDark).disabled(aiLoading)
                        Text(aiTag.isEmpty ? "来源：内置词库与词根模板" : aiTag)
                            .font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        Spacer()
                    }
                    if !aiErr.isEmpty {
                        Text(aiErr).font(.system(size: 11)).foregroundStyle(Theme.red)
                    }
                }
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
        .frame(width: 560, height: 620)
        .background(Color.white)
        .onDisappear { speaker.synth.stopSpeaking() }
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
