import SwiftUI
import ShadowCore

// MARK: - 三卡精讲卡片与详情（场景理解 / 表达拆解 / 用法对照，中英双语分段朗读）

struct LessonCardView: View {
    @EnvironmentObject var app: AppState
    let card: LessonCard
    let lesson: IntensiveLesson
    @ObservedObject private var narrator = LessonNarrator.shared

    private var accent: Color {
        switch card.kind {
        case "scene": return Theme.orange
        case "expression": return Theme.violet
        default: return Theme.teal
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(card.title, systemImage: card.icon).font(.subheadline.weight(.bold))
                Spacer()
                if !card.speech.isEmpty {
                    Button {
                        LessonNarrator.shared.toggle(key: "\(lesson.id)-\(card.id)", segments: card.speech, rate: app.prefs.lessonSpeechRate)
                    } label: {
                        Label(narrator.activeKey == "\(lesson.id)-\(card.id)" ? "停止朗读" : "朗读本卡",
                              systemImage: narrator.activeKey == "\(lesson.id)-\(card.id)" ? "stop.circle.fill" : "speaker.wave.2.fill")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless).foregroundStyle(accent)
                }
            }
            .foregroundStyle(card.kind == "scene" ? Theme.orangeDeep : (card.kind == "expression" ? Theme.violet : Color(hex: 0x0E8576)))

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(card.focus).font(.system(size: 17, weight: .bold)).textSelection(.enabled)
                Button {
                    LessonNarrator.shared.speak(key: "word-" + card.id, segments: [LessonSpeechSegment(language: "en-US", text: card.focus)], rate: 160)
                } label: {
                    Image(systemName: "speaker.wave.2.circle.fill").font(.callout).foregroundStyle(.secondary)
                }.buttonStyle(.borderless)
            }

            HStack(alignment: .top, spacing: 10) {
                if !card.pattern.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("可复用句型").font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(card.pattern).font(.callout.weight(.semibold)).textSelection(.enabled)
                    }
                    .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.09)))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("此处含义").font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(card.meaning.isEmpty ? "—" : card.meaning).font(.callout.weight(.medium)).textSelection(.enabled)
                }
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }

            if !card.explanation.isEmpty {
                Text(card.explanation).font(.callout).foregroundStyle(.primary).lineSpacing(2)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !card.tip.isEmpty {
                Label(card.tip, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Theme.orangeDeep)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Theme.orange.opacity(0.09)))
            }

            if !card.examples.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("例句对照（点击 ▶ 听示范发音）").font(.caption2).foregroundStyle(.secondary)
                    ForEach(card.examples) { ex in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .top, spacing: 6) {
                                Button {
                                    LessonNarrator.shared.speak(key: "ex-" + ex.id, segments: [LessonSpeechSegment(language: "en-US", text: ex.english)], rate: 160)
                                } label: {
                                    Image(systemName: "play.circle.fill").font(.callout).foregroundStyle(accent)
                                }.buttonStyle(.borderless)
                                Text(ex.english).font(.callout.weight(.medium)).textSelection(.enabled)
                            }
                            HStack {
                                if !ex.situation.isEmpty {
                                    Text("【\(ex.situation)】").font(.caption2).foregroundStyle(.tertiary)
                                }
                                Text(ex.chinese).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }.padding(.leading, 22)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(accent.opacity(0.28), lineWidth: 1.2))
    }
}

struct LessonDetailContent: View {
    @EnvironmentObject var app: AppState
    let lesson: IntensiveLesson
    var onRegenerate: (() -> Void)? = nil
    var onPlayOriginal: (() -> Void)? = nil
    @ObservedObject private var narrator = LessonNarrator.shared

    private var allSpeech: [LessonSpeechSegment] {
        var out: [LessonSpeechSegment] = []
        for c in lesson.cards { out.append(contentsOf: c.speech) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SurfaceCard(padding: 14) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        BrandBadge(text: lesson.isLLM ? "LLM 精讲" : "本地模板", color: lesson.isLLM ? Theme.violet : Theme.teal)
                        BrandBadge(text: "已缓存 · 免 Token", color: Theme.orange)
                        Spacer()
                        if lesson.startMs > 0 {
                            Text("\(Fmt.fmtMs(lesson.startMs))–\(Fmt.fmtMs(lesson.endMs))")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                        }
                        if let onPlayOriginal {
                            Button { onPlayOriginal() } label: { Label("原声", systemImage: "play.circle") }
                                .buttonStyle(.borderless).font(.caption).fixedSize()
                        }
                    }
                    Text(lesson.sourceTag).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    Text(lesson.english).font(.body.weight(.semibold)).textSelection(.enabled)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(lesson.isLLM ? "整句自然译文" : "词义参考（本地词库逐词拼接，非通顺译文）")
                            .font(.caption2).foregroundStyle(.secondary)
                        Text(lesson.overallMeaning).font(.callout).foregroundStyle(Theme.orangeDeep).textSelection(.enabled)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Button {
                                LessonNarrator.shared.toggle(key: "all-" + lesson.id, segments: allSpeech, rate: app.prefs.lessonSpeechRate)
                            } label: {
                                Label(narrator.activeKey == "all-" + lesson.id ? "停止整组朗读" : "连续朗读三张卡",
                                      systemImage: narrator.activeKey == "all-" + lesson.id ? "stop.circle.fill" : "speaker.wave.3.fill")
                            }.buttonStyle(.bordered).controlSize(.small).fixedSize()
                            Spacer()
                            if let onRegenerate {
                                Button { onRegenerate() } label: {
                                    Label(lesson.isLLM ? "重新生成" : (app.health?.llm.configured == true ? "用 LLM 重试" : "刷新精讲"),
                                          systemImage: "arrow.clockwise")
                                        .font(.caption)
                                }.buttonStyle(.link).fixedSize()
                            }
                        }
                        HStack(spacing: 6) {
                            Text("朗读语速").font(.caption).foregroundStyle(.secondary).fixedSize()
                            Slider(value: Binding(get: { app.prefs.lessonSpeechRate },
                                                  set: { app.prefs.lessonSpeechRate = $0; app.savePrefs() }),
                                   in: 130...205, step: 5).frame(maxWidth: 150)
                            Text("\(Int(app.prefs.lessonSpeechRate))").font(.caption.monospacedDigit()).frame(width: 26)
                        }
                    }
                }
            }

            ForEach(lesson.cards) { c in
                LessonCardView(card: c, lesson: lesson)
            }
        }
        .onDisappear {
            if narrator.activeKey?.contains(lesson.id) == true { LessonNarrator.shared.stop() }
        }
    }
}

// MARK: - 跟读工作台右侧内嵌「精讲」页签

struct InlineLessonPanel: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: PracticeSession

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    session.openLessonForCurrent()
                } label: {
                    Label(session.lessonLoading ? "正在解析…" : "精讲这句", systemImage: "sparkles")
                        .font(.callout.weight(.semibold))
                }
                .buttonStyle(.borderedProminent).tint(Theme.violet)
                .disabled(session.curSentence == nil || session.lessonLoading)

                Spacer()
                if session.lessonLoading { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)

            if !session.lessonError.isEmpty {
                Text(session.lessonError).font(.caption).foregroundStyle(Theme.amber)
                    .padding(.horizontal, 14).padding(.bottom, 6)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let l = session.activeLesson, session.lessonMatchesCurrent(l) || session.lessonLoading {
                        Text(l.courseTitle).font(.caption).foregroundStyle(.secondary)
                        LessonDetailContent(lesson: l,
                                            onRegenerate: { session.openLessonForCurrent(forceLLM: true) },
                                            onPlayOriginal: {
                                                if let s = session.curSentence { session.previewSentenceAudio(s) }
                                            })
                    } else if let s = session.curSentence {
                        SurfaceCard(padding: 18) {
                            VStack(alignment: .leading, spacing: 10) {
                                Image(systemName: "sparkles.rectangle.stack").font(.system(size: 30)).foregroundStyle(Theme.violet)
                                Text("从一句想弄明白的句子开始").font(.headline)
                                Text("点上方「精讲这句」（快捷键 P），生成「场景理解 · 表达拆解 · 用法对照」三张卡。\n生成后自动保存在本机「精讲库」，下次打开直接复看，不再消耗 Token。")
                                    .font(.caption).foregroundStyle(.secondary).lineSpacing(3)
                                Text("当前句：" + s.text).font(.callout.weight(.medium)).padding(.top, 4)
                            }
                        }
                    } else {
                        Text("本区间无逐句字幕，无法做单句精讲。").font(.callout).foregroundStyle(.secondary).padding()
                    }

                    let others = app.lessonStore.lessons(forVid: session.course.id).filter { l in
                        session.activeLesson?.id != l.id && l.startMs != session.curSentence?.startMs
                    }
                    if !others.isEmpty {
                        Text("本课已缓存的其他精讲（\(others.count)）").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.top, 4)
                        ForEach(others.prefix(20)) { l in
                            Button {
                                if let idx = session.sentences.firstIndex(where: { $0.startMs == l.startMs }) {
                                    session.jumpToSentence(idx)
                                    session.activeLesson = l
                                } else {
                                    session.activeLesson = l
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(Fmt.fmtMs(l.startMs)).font(.caption.monospacedDigit()).foregroundStyle(Theme.orangeDeep)
                                        BrandBadge(text: l.isLLM ? "LLM" : "本地", color: l.isLLM ? Theme.violet : Theme.teal)
                                        Spacer()
                                    }
                                    Text(l.english).font(.callout).lineLimit(2).foregroundStyle(.primary)
                                }
                                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.surface))
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 18)
            }
        }
    }

}

// MARK: - 精讲库独立页面

struct LessonLibraryView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject private var narrator = LessonNarrator.shared
    @State private var query = ""
    @State private var sourceFilter = 0 // 0 全部 / 1 仅 LLM / 2 仅本地
    @State private var selectedID: String?
    @StateObject private var snippet = OriginalSnippetPlayer()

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
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("精讲库").font(.system(size: 26, weight: .bold))
                    Text("三卡精讲自动缓存在本机；再次打开直接复看、免费朗读，不消耗 Token。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $sourceFilter) {
                    Text("全部").tag(0); Text("LLM 精讲").tag(1); Text("本地精讲").tag(2)
                }.pickerStyle(.segmented).frame(width: 240)
                Menu {
                    Button("导出 CSV (.csv)") {
                        ExportHelper.saveWithPanel(rows: app.exportRows(for: .lessons), format: .csv, defaultName: "鹦鹉跟读_精讲库", app: app)
                    }
                    Button("导出 TSV (.tsv)") {
                        ExportHelper.saveWithPanel(rows: app.exportRows(for: .lessons), format: .tsv, defaultName: "鹦鹉跟读_精讲库", app: app)
                    }
                } label: {
                    Label("导出", systemImage: "square.and.arrow.up")
                }.menuStyle(.borderedButton).fixedSize()
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)

            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索英文句子、中文释义或课程名…", text: $query).textFieldStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.stroke))
            .padding(.horizontal, 24).padding(.bottom, 12)

            if filtered.isEmpty {
                EmptyStateView(icon: "sparkles.rectangle.stack", title: query.isEmpty ? "精讲库还没有内容" : "没有匹配的精讲",
                               subtitle: "在跟读工作台点「精讲这句」（快捷键 P）生成并自动缓存",
                               primaryTitle: "去跟读工作台", primaryAction: { app.selection = .practice })
            } else {
                HSplitView {
                    List(filtered, selection: Binding(get: { selectedID ?? filtered.first?.id }, set: { selectedID = $0 })) { l in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                BrandBadge(text: l.isLLM ? "LLM" : "本地", color: l.isLLM ? Theme.violet : Theme.teal)
                                Text(l.courseTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                Text(Fmt.fmtMs(l.startMs)).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                            }
                            Text(l.english).font(.callout.weight(.medium)).lineLimit(2)
                        }
                        .padding(.vertical, 4)
                        .tag(l.id)
                    }
                    .frame(minWidth: 280, idealWidth: 320, maxWidth: 400)

                    ScrollView {
                        if let current = filtered.first(where: { $0.id == (selectedID ?? filtered.first?.id) }) {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack(spacing: 10) {
                                    Button {
                                        snippet.toggle(key: current.id, app: app, vid: current.vid, startMs: current.startMs, endMs: current.endMs)
                                    } label: {
                                        Label("试听原声", systemImage: "play.circle.fill")
                                    }.buttonStyle(.bordered)
                                    Button {
                                        Task { await jumpToSource(current) }
                                    } label: {
                                        Label("在练习中打开这句", systemImage: "arrow.up.right.square")
                                    }.buttonStyle(.bordered)
                                    Spacer()
                                    Button(role: .destructive) {
                                        app.deleteLesson(id: current.id)
                                        if selectedID == current.id { selectedID = nil }
                                    } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                                }
                                LessonDetailContent(lesson: current)
                            }
                            .padding(20)
                        }
                    }
                    .background(Theme.surface2)
                }
            }
        }
        .background(Theme.surface2)
        .onAppear { selectedID = filtered.first?.id }
    }

    private func jumpToSource(_ l: IntensiveLesson) async {
        if let lite = app.catalog.first(where: { $0.id == l.vid }), let full = try? await app.fetchFullVideo(lite) {
            openInPractice(full, l)
        } else if let full = try? await APIClient.shared.video(app.baseURL, l.vid) {
            openInPractice(full, l)
        } else {
            app.showToast("找不到该精讲对应的课程")
        }
    }

    private func openInPractice(_ full: Video, _ l: IntensiveLesson) {
        var targetSec = full.sections.first { s in s.sentences.contains { $0.startMs == l.startMs } }
        if targetSec == nil {
            targetSec = full.sections.first { $0.n == l.sectionN }
        }
        guard let sec = targetSec else { app.showToast("该精讲句子不在服务端下发的精编小节内"); return }
        let si = sec.sentences.firstIndex { $0.startMs == l.startMs } ?? 0
        app.startPractice(full: full, section: sec, resumeS: si, mode: .freeListen)
        if let newSession = app.activePractice {
            newSession.activeLesson = l
            newSession.rightTab = 2
        }
        snippet.stop()
    }
}
