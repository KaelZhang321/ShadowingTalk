import SwiftUI
import ShadowCore

private struct PhraseEditTarget: Identifiable {
    let entry: PhraseEntry
    var id: String { entry.id }
}

private struct NewPhraseDraft: Identifiable {
    let id = UUID()
}

struct PhrasesView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var speaker = SpeechSpeaker()
    @StateObject private var snippet = OriginalSnippetPlayer()

    // 0 全部 / 1 待复习 / 2 未掌握 / 3 已掌握（分段控件展示参考的 待复习/全部/已掌握）
    @State private var filter = 1
    @State private var query = ""
    @State private var selectedCourse: String? = nil
    @State private var editTarget: PhraseEditTarget?
    @State private var showNewSheet = false

    // 专注闪卡复习状态（快照队列，避免评分后列表重排跳动）
    @State private var reviewMode = false
    @State private var reviewQueue: [PhraseEntry] = []
    @State private var reviewIndex = 0
    @State private var revealMeaning = false

    private var allSorted: [PhraseEntry] { app.phraseBook.all }

    private var courseNames: [String] {
        Array(Set(allSorted.map { $0.courseTitle })).sorted()
    }

    private func filtered(_ today: Int) -> [PhraseEntry] {
        allSorted.filter { p in
            switch filter {
            case 1: guard p.isDue(today) else { return false }
            case 2: guard !p.isMastered else { return false }
            case 3: guard p.isMastered else { return false }
            default: break
            }
            if let c = selectedCourse, p.courseTitle != c { return false }
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            if q.isEmpty { return true }
            return p.english.lowercased().contains(q) || p.chinese.lowercased().contains(q) || p.courseTitle.lowercased().contains(q)
        }
    }

    private func startReview(with items: [PhraseEntry]) {
        guard !items.isEmpty else {
            app.showToast("当前筛选下没有可复习的短语")
            return
        }
        reviewQueue = items
        reviewIndex = 0
        revealMeaning = false
        reviewMode = true
    }

    var body: some View {
        let today = Dates.today()
        let dueToday = app.phraseBook.dueCount(today)
        let items = filtered(today)

        VStack(alignment: .leading, spacing: 14) {
            if reviewMode {
                reviewScreen
            } else {
                // 标题行 + ? 帮助 + 绿色「+ 新增短语」
                HStack(alignment: .center) {
                    Text("短语库").font(.system(size: 28, weight: .heavy)).foregroundStyle(Theme.heading)
                    Spacer()
                    Button { app.selection = .guide } label: {
                        Image(systemName: "questionmark.circle").font(.system(size: 21)).foregroundStyle(Theme.textSecondary)
                    }.buttonStyle(.plain).help("查看短语复习规则")

                    Button { showNewSheet = true } label: {
                        Label("新增短语", systemImage: "plus").font(.system(size: 14, weight: .heavy))
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.brandGreenDark)

                    Menu {
                        Button("导出 CSV (.csv)") {
                            ExportHelper.saveWithPanel(rows: app.exportRows(for: .phrases), format: .csv, defaultName: "ShadowingTalk_短语库", app: app)
                        }
                        Button("导出 TSV (.tsv)") {
                            ExportHelper.saveWithPanel(rows: app.exportRows(for: .phrases), format: .tsv, defaultName: "ShadowingTalk_短语库", app: app)
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 15)).foregroundStyle(Theme.textSecondary)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }

                // 浅绿渐变复习横幅卡（对齐 phrases.jpg）
                HStack(spacing: 16) {
                    ZStack {
                        Circle().fill(Theme.brandGreen).frame(width: 50, height: 50)
                        Image(systemName: "headphones").font(.system(size: 23, weight: .semibold)).foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(dueToday > 0 ? "今天有 \(dueToday) 条到期短语" : "今天没有到期短语")
                            .font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                        Text(dueToday > 0 ? "趁热打铁复习一遍，间隔记忆更牢固。" : "可以自由复习，或去播放器收藏新表达。")
                            .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button(dueToday > 0 ? "开始复习" : "自由复习") {
                        startReview(with: dueToday > 0 ? allSorted.filter { $0.isDue(today) } : allSorted)
                    }
                    .toyPrimary(fontSize: 13)
                    .disabled(allSorted.isEmpty)
                }
                .padding(20)
                .background(
                    LinearGradient(colors: [Color(hex: 0xE6F9DC), Color(hex: 0xF5FDF0)], startPoint: .leading, endPoint: .trailing)
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.brandGreen, lineWidth: 1.6))

                // 搜索框 + 全部课程下拉 + 右侧三分段
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                        TextField("搜索英文或中文", text: $query).textFieldStyle(.plain).font(.system(size: 14))
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.caption) }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.borderGray, lineWidth: 1.2))
                    .frame(maxWidth: 360)

                    Menu {
                        Button("全部课程") { selectedCourse = nil }
                        Divider()
                        ForEach(courseNames, id: \.self) { c in
                            Button(c) { selectedCourse = c }
                        }
                    } label: {
                        HStack {
                            Text(selectedCourse ?? "全部课程").font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 14).padding(.vertical, 11)
                        .frame(width: 200)
                        .background(RoundedRectangle(cornerRadius: 13).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.borderGray, lineWidth: 1.2))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()

                    Spacer(minLength: 8)

                    // 灰底圆角分段（选中白底浮起），对齐参考「待复习 0 / 全部 0 / 已掌握 0」
                    HStack(spacing: 2) {
                        segBtn(1, "待复习 \(dueToday)")
                        segBtn(0, "全部 \(allSorted.count)")
                        segBtn(3, "已掌握 \(allSorted.filter { $0.isMastered }.count)")
                    }
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Theme.softGray))

                    Spacer(minLength: 0)
                }

                HStack {
                    Text("短语").font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text("\(items.count) 条").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }

                if items.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "book.closed").font(.system(size: 38)).foregroundStyle(Color(hex: 0x9CA3AF))
                        Text(query.isEmpty ? "先在播放器里收藏一句值得练习的表达。" : "没有匹配的短语")
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                        Text("在字幕里点「选短语」框选多词，或按住 Shift 连点首尾两词即可加入")
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                        Button("去跟读工作台") { app.selection = app.activePractice != nil ? .practice : .shelf }
                            .toyPrimary(fontSize: 12).padding(.top, 4)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, minHeight: 260)
                    .background(RoundedRectangle(cornerRadius: 24).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.borderGray))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(items) { p in
                                PhraseRowCard(phrase: p, today: today, snippet: snippet,
                                              onEdit: { editTarget = PhraseEditTarget(entry: p) },
                                              onOpenSource: { Task { await jumpToSource(p) } },
                                              onSpeak: { speaker.speak(p.english) })
                            }
                        }
                        .padding(.bottom, 70)
                    }
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            if UISnapshotHints.pendingPhraseReview {
                UISnapshotHints.pendingPhraseReview = false
                startReview(with: allSorted)
            }
        }
        .onDisappear { snippet.stop(); speaker.synth.stopSpeaking() }
        .sheet(item: $editTarget) { t in PhraseEditSheet(entry: t.entry) }
        .sheet(isPresented: $showNewSheet) { NewPhraseSheet() }
    }

    private func segBtn(_ tag: Int, _ title: String) -> some View {
        let active = filter == tag
        return Button { filter = tag } label: {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(active ? Theme.primaryBlueDark : Theme.textSecondary)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(active ? Color.white : Color.clear))
                .shadow(color: active ? Color.black.opacity(0.07) : Color.clear, radius: 3, y: 1)
        }
        .buttonStyle(.plain)
    }

    // 专注闪卡复习（参考 phrase_review_panel.dart：中文大字浅蓝卡想英文 + 原句/朗读按钮 + 翻面后评分）
    private var reviewScreen: some View {
        let idx = min(max(0, reviewIndex), max(0, reviewQueue.count - 1))
        let p = reviewQueue.isEmpty ? nil : reviewQueue[idx]
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button {
                    reviewMode = false
                    revealMeaning = false
                } label: {
                    Label("返回短语库", systemImage: "arrow.left").font(.system(size: 13, weight: .bold))
                }.buttonStyle(.plain).foregroundStyle(Theme.primaryBlueDark)
                Spacer()
                if !reviewQueue.isEmpty {
                    Text("第 \(idx + 1) / \(reviewQueue.count) 张").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textSecondary)
                }
            }

            if let p, idx < reviewQueue.count {
                Spacer(minLength: 10)
                VStack(alignment: .leading, spacing: 18) {
                    Text("看中文，说出对应的英文表达")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)

                    VStack(alignment: .leading, spacing: 14) {
                        Text(p.chinese.isEmpty ? "（未填写中文释义，点击下方看英文）" : p.chinese)
                            .font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                            .lineSpacing(6).fixedSize(horizontal: false, vertical: true)
                        if revealMeaning {
                            Divider()
                            HStack(spacing: 10) {
                                Text(p.english).font(.system(size: 24, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                                Button { speaker.speak(p.english) } label: {
                                    Image(systemName: "speaker.wave.2.circle.fill").font(.system(size: 24)).foregroundStyle(Theme.primaryBlue)
                                }.buttonStyle(.plain)
                            }
                            if !p.note.isEmpty {
                                Text("笔记：" + p.note).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                            }
                        } else {
                            Text("先在心里默念英文，再点击「显示英文」核对")
                                .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .padding(34)
                    .frame(maxWidth: 880, minHeight: 220, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.skyLight.opacity(0.62)))
                    .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.primaryBlue, lineWidth: 2))
                    .shadow(color: Color.black.opacity(0.06), radius: 18, y: 8)
                    .frame(maxWidth: .infinity, alignment: .center)

                    HStack(spacing: 12) {
                        Button {
                            if !p.vid.isEmpty && p.vid != "manual" {
                                snippet.toggle(key: p.id, app: app, vid: p.vid, startMs: p.startMs, endMs: p.endMs)
                            } else {
                                speaker.speak(p.english)
                            }
                        } label: {
                            Label("播放原句", systemImage: "play.fill")
                        }.toyOutline(Theme.primaryBlueDark, fontSize: 14)

                        Button { speaker.speak(p.english) } label: {
                            Label("听英文示范", systemImage: "speaker.wave.2.fill")
                        }.toyOutline(Theme.brandGreenDark, fontSize: 14)

                        Spacer()

                        if revealMeaning {
                            Button("模糊 · 重练") {
                                app.markPhraseReview(id: p.id, remembered: false)
                                advanceCard()
                            }.toyPrimary(Theme.red, shadow: Color(hex: 0xC62828), fontSize: 14)

                            Button("认识 · 升档") {
                                app.markPhraseReview(id: p.id, remembered: true)
                                advanceCard()
                            }.toyPrimary(Theme.brandGreen, shadow: Theme.brandGreenDark, fontSize: 14)
                        } else {
                            Button("显示英文") { revealMeaning = true }
                                .toyPrimary(Theme.brandGreen, shadow: Theme.brandGreenDark, fontSize: 14)
                        }
                    }
                    .frame(maxWidth: 880)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 54)).foregroundStyle(Theme.brandGreen)
                    Text("本轮闪卡复习完成！").font(.system(size: 22, weight: .heavy)).foregroundStyle(Theme.heading)
                    Button("完成并返回") { reviewMode = false }.toyPrimary(fontSize: 14)
                }
                .frame(maxWidth: .infinity, minHeight: 320)
                .background(RoundedRectangle(cornerRadius: 24).fill(Color.white))
            }
        }
    }

    private func advanceCard() {
        revealMeaning = false
        if reviewIndex + 1 < reviewQueue.count {
            reviewIndex += 1
        } else {
            reviewIndex = reviewQueue.count // 进入完成页
        }
    }

    private func jumpToSource(_ p: PhraseEntry) async {
        guard !p.vid.isEmpty, p.vid != "manual" else { app.showToast("手动添加的短语没有来源课程"); return }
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
        app.startPractice(full: full, section: target, resumeS: si)
        snippet.stop()
    }
}

private struct PhraseRowCard: View {
    @EnvironmentObject var app: AppState
    let phrase: PhraseEntry
    let today: Int
    @ObservedObject var snippet: OriginalSnippetPlayer
    let onEdit: () -> Void
    let onOpenSource: () -> Void
    let onSpeak: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(phrase.english).font(.system(size: 17, weight: .heavy)).foregroundStyle(Theme.heading)
                    stars(phrase.rating)
                    Text(phrase.reviewLabel(today))
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(phrase.isMastered ? Theme.primaryBlueDark : Theme.brandGreenDark)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(phrase.isMastered ? Theme.skyLight : Theme.greenTint))
                }
                Text(phrase.chinese.isEmpty ? "（点「编辑」补充中文意思）" : phrase.chinese)
                    .font(.system(size: 13.5)).foregroundStyle(Theme.textSecondary).lineLimit(2)
                if !phrase.note.isEmpty {
                    Text("笔记：\(phrase.note)").font(.system(size: 11.5)).foregroundStyle(Theme.brandGreenDark)
                }
                Text("\(phrase.courseTitle) · 第 \(phrase.sec) 节 · 已复习 \(phrase.reviewCount) 次")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 6) {
                    iconBtn("speaker.wave.2.fill", action: onSpeak)
                    iconBtn(snippet.playingKey == phrase.id && snippet.player.isPlaying ? "stop.fill" : "waveform") {
                        snippet.toggle(key: phrase.id, app: app, vid: phrase.vid, startMs: phrase.startMs, endMs: phrase.endMs)
                    }
                    iconBtn("square.and.pencil", action: onEdit)
                    iconBtn("arrow.up.right.square", action: onOpenSource)
                    Button { app.removePhrase(id: phrase.id) } label: {
                        Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                            .frame(width: 28, height: 28)
                    }.buttonStyle(.plain)
                }
                HStack(spacing: 8) {
                    Button("模糊") { app.markPhraseReview(id: phrase.id, remembered: false) }
                        .toyOutline(Theme.textSecondary, fontSize: 11)
                    Button("认识") { app.markPhraseReview(id: phrase.id, remembered: true) }
                        .toyPrimary(fontSize: 11)
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.borderGray, lineWidth: 1))
    }

    private func iconBtn(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.primaryBlueDark)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.softGray.opacity(0.7)))
        }.buttonStyle(.plain)
    }

    private func stars(_ n: Int) -> some View {
        HStack(spacing: 1) {
            ForEach(0..<5, id: \.self) { i in
                Image(systemName: i < n ? "star.fill" : "star").font(.system(size: 9))
                    .foregroundStyle(i < n ? Theme.yellow : Color.secondary.opacity(0.3))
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
            Text("编辑短语释义与笔记").font(.title3.weight(.heavy)).foregroundStyle(Theme.heading)
            Text(entry.english).font(.body.weight(.semibold)).foregroundStyle(Theme.brandGreenDark).textSelection(.enabled)
            TextField("中文含义 / 使用场景…", text: $chinese).textFieldStyle(.roundedBorder)
            TextField("个人笔记（可选）…", text: $note).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.toyOutline()
                Button("保存") {
                    app.updatePhrase(id: entry.id, chinese: chinese, note: note)
                    dismiss()
                }.toyPrimary()
            }
        }
        .padding(24).frame(width: 480)
    }
}

private struct NewPhraseSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var english = ""
    @State private var chinese = ""
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新增短语").font(.title3.weight(.heavy)).foregroundStyle(Theme.heading)
            TextField("英文短语或句子…", text: $english).textFieldStyle(.roundedBorder)
            TextField("中文含义（留空则自动拼接本地词库参考义）…", text: $chinese).textFieldStyle(.roundedBorder)
            TextField("个人笔记（可选）…", text: $note).textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.toyOutline()
                Button("加入短语库") {
                    let clean = english.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty else { return }
                    if SrsCardKind.classify(front: clean) == .word {
                        if app.vocab.contains(clean) {
                            app.showToast("该单词已在生词本中")
                        } else {
                            _ = app.toggleVocab(wordKey: clean, atLabel: "今天")
                        }
                        dismiss()
                        return
                    }
                    let ts = Int(Date().timeIntervalSince1970 * 1000)
                    let zh = chinese.isEmpty ? LessonBuilder.phraseGloss(deck: app.deck, text: clean) : chinese
                    let (id, _) = app.phraseBook.add(english: clean, chinese: zh, note: note, vid: "manual",
                                                     courseTitle: "手动添加", sec: 0, si: 0, startMs: ts, endMs: ts + 1000)
                    _ = id
                    app.notifyStudyChange()
                    app.showToast("已添加短语")
                    dismiss()
                }.toyPrimary().disabled(english.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24).frame(width: 480)
    }
}
