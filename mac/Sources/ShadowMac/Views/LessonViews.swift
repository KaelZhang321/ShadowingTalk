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
                warmCard(currentCard)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("这句，讲明白").font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text(session.lessonLoading ? "正在解析三卡精讲…" : "已自动保存 · 复看不请求 AI")
                        .font(.system(size: 11)).foregroundStyle(Theme.brandGreenDark)
                }
                Spacer()
                if session.lessonLoading { ProgressView().controlSize(.small) }
                if session.activeLesson != nil {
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
        .onAppear {
            if session.activeLesson == nil && session.curSentence != nil { session.openLessonForCurrent() }
        }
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
                        ExportHelper.saveWithPanel(rows: app.exportRows(for: .lessons), format: .csv, defaultName: "鹦鹉跟读_精讲库", app: app)
                    }
                    Button("导出 TSV (.tsv)") {
                        ExportHelper.saveWithPanel(rows: app.exportRows(for: .lessons), format: .tsv, defaultName: "鹦鹉跟读_精讲库", app: app)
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
        app.startPractice(full: full, section: sec, resumeS: si, mode: .freeListen)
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
