import SwiftUI
import ShadowCore

private struct PhraseEditTarget: Identifiable {
    let entry: PhraseEntry
    var id: String { entry.id }
}

struct PhrasesView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var speaker = SpeechSpeaker()
    @StateObject private var snippet = OriginalSnippetPlayer()

    // 截图冒烟模式下默认落在「待复习」以展示闪卡面板；正常启动默认「全部」
    @State private var filter = CommandLine.arguments.contains("--ui-snapshot") ? 1 : 0 // 0 全部 / 1 今天待复习 / 2 未掌握 / 3 已掌握
    @State private var query = ""
    @State private var reviewIndex = 0
    @State private var revealMeaning = false
    @State private var editTarget: PhraseEditTarget?

    private var allSorted: [PhraseEntry] { app.phraseBook.all }

    private func filtered(_ today: Int) -> [PhraseEntry] {
        allSorted.filter { p in
            switch filter {
            case 1: guard p.isDue(today) else { return false }
            case 2: guard !p.isMastered else { return false }
            case 3: guard p.isMastered else { return false }
            default: break
            }
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            if q.isEmpty { return true }
            return p.english.lowercased().contains(q) || p.chinese.lowercased().contains(q) || p.courseTitle.lowercased().contains(q)
        }
    }

    var body: some View {
        let today = Dates.today()
        let items = filtered(today)
        let dueToday = app.phraseBook.dueCount(today)

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("短语库").font(.system(size: 26, weight: .bold))
                        Text("收藏意群与实用句型，按 1→3→7→15 天间隔复习，满 5 档掌握毕业。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Button("导出 CSV (.csv)") {
                            ExportHelper.saveWithPanel(rows: app.exportRows(for: .phrases), format: .csv, defaultName: "鹦鹉跟读_短语库", app: app)
                        }
                        Button("导出 TSV (.tsv)") {
                            ExportHelper.saveWithPanel(rows: app.exportRows(for: .phrases), format: .tsv, defaultName: "鹦鹉跟读_短语库", app: app)
                        }
                    } label: {
                        Label("导出短语", systemImage: "square.and.arrow.up")
                    }.menuStyle(.borderedButton).fixedSize()
                }

                HStack(spacing: 12) {
                    Picker("筛选", selection: $filter) {
                        Text("全部（\(allSorted.count)）").tag(0)
                        Text("待复习（\(dueToday)）").tag(1)
                        Text("未掌握").tag(2)
                        Text("已掌握").tag(3)
                    }.pickerStyle(.segmented).frame(width: 400)

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索英文短语、中文意思或课程…", text: $query).textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))
                    Spacer()
                }
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)

            if filter == 1 && !items.isEmpty {
                phraseReviewPanel(items, today: today)
                    .padding(.horizontal, 24).padding(.bottom, 14)
            }

            if items.isEmpty {
                EmptyStateView(icon: "text.quote", title: query.isEmpty ? "短语库还没有内容" : "没有匹配的短语",
                               subtitle: "在跟读工作台点击意群胶囊、句子「☆ 收藏短语」按钮即可加入短语库",
                               primaryTitle: "去跟读工作台", primaryAction: { app.selection = .practice })
            } else {
                List(items) { p in
                    PhraseRowView(phrase: p, today: today, snippet: snippet,
                                  onEdit: { editTarget = PhraseEditTarget(entry: p) },
                                  onOpenSource: { Task { await jumpToSource(p) } },
                                  onSpeak: { speaker.speak(p.english) })
                }
                .listStyle(.inset)
            }
        }
        .background(Theme.surface2)
        .onDisappear { snippet.stop(); speaker.synth.stopSpeaking() }
        .sheet(item: $editTarget) { t in
            PhraseEditSheet(entry: t.entry)
        }
    }

    private func phraseReviewPanel(_ items: [PhraseEntry], today: Int) -> some View {
        let idx = min(max(0, reviewIndex), max(0, items.count - 1))
        let p = items[idx]
        return SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("闪卡复习 · 第 \(idx + 1) / \(items.count) 张", systemImage: "rectangle.stack.fill").font(.headline)
                    Spacer()
                    Text("先回忆中文意思，再翻面核对").font(.caption).foregroundStyle(.secondary)
                }
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(p.english).font(.system(size: 24, weight: .bold))
                        if revealMeaning {
                            Text(p.chinese.isEmpty ? "（暂未填写中文意思，可点右侧编辑补充）" : p.chinese)
                                .font(.body).foregroundStyle(Theme.orangeDeep)
                            if !p.note.isEmpty { Text("笔记：" + p.note).font(.caption).foregroundStyle(.secondary) }
                        } else {
                            Text("先回忆它的中文意思，再点击「翻面看释义」核对")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 8) {
                            Button { speaker.speak(p.english) } label: { Label("朗读", systemImage: "speaker.wave.2.fill") }
                                .buttonStyle(.bordered).controlSize(.small)
                            Button {
                                snippet.toggle(key: p.id, app: app, vid: p.vid, startMs: p.startMs, endMs: p.endMs)
                            } label: { Label("原声", systemImage: "waveform") }.buttonStyle(.bordered).controlSize(.small)
                        }
                        HStack(spacing: 8) {
                            if revealMeaning {
                                Button("模糊 · 重练") {
                                    app.markPhraseReview(id: p.id, remembered: false)
                                    revealMeaning = false
                                }.buttonStyle(.bordered).tint(Theme.red).controlSize(.small)
                                Button("认识 · 升档") {
                                    app.markPhraseReview(id: p.id, remembered: true)
                                    revealMeaning = false
                                    reviewIndex = min(reviewIndex + 1, max(0, items.count - 2))
                                }.buttonStyle(.borderedProminent).tint(Theme.orange).controlSize(.small)
                            } else {
                                Button("翻面看释义") { revealMeaning = true }
                                    .buttonStyle(.borderedProminent).tint(Theme.orange).controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }

    private func jumpToSource(_ p: PhraseEntry) async {
        let full: Video?
        if let lite = app.catalog.first(where: { $0.id == p.vid }) {
            full = try? await app.fetchFullVideo(lite)
        } else {
            full = try? await APIClient.shared.video(app.baseURL, p.vid)
        }
        guard let full else { app.showToast("找不到短语来源课程"); return }
        var sec = full.sections.first { s in s.sentences.contains { $0.startMs == p.startMs } }
        if sec == nil { sec = full.sections.first { $0.n == p.sec } ?? full.sections.first }
        guard let target = sec else { app.showToast("来源课程暂无精编字幕"); return }
        let si = target.sentences.firstIndex { $0.startMs == p.startMs } ?? 0
        app.startPractice(full: full, section: target, resumeS: si, mode: .freeListen)
        snippet.stop()
    }
}

private struct PhraseRowView: View {
    @EnvironmentObject var app: AppState
    let phrase: PhraseEntry
    let today: Int
    @ObservedObject var snippet: OriginalSnippetPlayer
    let onEdit: () -> Void
    let onOpenSource: () -> Void
    let onSpeak: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(phrase.english).font(.title3.weight(.semibold))
                    BrandBadge(text: phrase.reviewLabel(today), color: phrase.isMastered ? Theme.teal : Theme.orange)
                    stars(phrase.rating)
                }
                Text(phrase.chinese.isEmpty ? "（点「编辑」补充中文意思）" : phrase.chinese)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                if !phrase.note.isEmpty {
                    Text("笔记：\(phrase.note)").font(.caption).foregroundStyle(Theme.orangeDeep).lineLimit(1)
                }
                Text("\(phrase.courseTitle) · 第 \(phrase.sec) 节 · \(Fmt.fmtMs(phrase.startMs))–\(Fmt.fmtMs(phrase.endMs)) · 已复习 \(phrase.reviewCount) 次")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            HStack(spacing: 6) {
                Button { onSpeak() } label: { Image(systemName: "speaker.wave.2.fill") }
                    .buttonStyle(.bordered).controlSize(.small).help("朗读短语")
                Button {
                    snippet.toggle(key: phrase.id, app: app, vid: phrase.vid, startMs: phrase.startMs, endMs: phrase.endMs)
                } label: {
                    Image(systemName: snippet.playingKey == phrase.id && snippet.player.isPlaying ? "stop.fill" : "waveform")
                }.buttonStyle(.bordered).controlSize(.small).help("试听原声片段")

                Button("认识") { app.markPhraseReview(id: phrase.id, remembered: true) }
                    .buttonStyle(.bordered).tint(Theme.teal).controlSize(.small)
                Button("模糊") { app.markPhraseReview(id: phrase.id, remembered: false) }
                    .buttonStyle(.bordered).controlSize(.small)
                Button("编辑", action: onEdit).buttonStyle(.bordered).controlSize(.small)
                Button(action: onOpenSource) { Image(systemName: "arrow.up.right.square") }
                    .buttonStyle(.bordered).controlSize(.small).help("跳回来源原句练习")
                Button { app.removePhrase(id: phrase.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }

    private func stars(_ n: Int) -> some View {
        HStack(spacing: 1) {
            ForEach(0..<5, id: \.self) { i in
                Image(systemName: i < n ? "star.fill" : "star").font(.system(size: 9))
                    .foregroundStyle(i < n ? Theme.amber : Color.secondary.opacity(0.35))
            }
        }
    }
}

struct PhraseEditSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    let entry: PhraseEntry
    @State private var chinese = ""
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("编辑短语释义与笔记").font(.title3.weight(.bold))
            Text(entry.english).font(.body.weight(.medium)).textSelection(.enabled)
            TextField("中文含义 / 使用场景…", text: $chinese).textFieldStyle(.roundedBorder)
            TextField("个人笔记（可选）…", text: $note).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    app.updatePhrase(id: entry.id, chinese: chinese, note: note)
                    dismiss()
                }.buttonStyle(.borderedProminent).tint(Theme.orange)
            }
        }
        .padding(22).frame(width: 460)
        .onAppear { chinese = entry.chinese; note = entry.note }
    }
}
