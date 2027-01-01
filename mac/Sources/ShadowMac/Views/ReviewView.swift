import SwiftUI
import ShadowCore

/// 复习中心 v2.0：统一 SrsDeck（合并旧 review / phrases / vocab 与精讲星标生词），FSRS-6 排程。
/// 保留原 review/vocab/phrases 数据文件不删除；提供当轮插回卡片流与出处预览/原句回放/去跟读。
struct ReviewView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var player = SegmentPlayer()

    @State private var kindFilter = "all" // all / word / phrase / sentence
    @State private var onlyDue = true
    @State private var keyword = ""
    @State private var showSyncSettings = false

    // 当轮卡片会话状态
    @State private var queue: [String] = []
    @State private var revealed = false
    @State private var answeredCount = 0
    @State private var initialCount = 0
    @State private var inSession = false
    @State private var sessionDone = false
    @State private var lastFeedback = ""

    // 出处预览展开与播放
    @State private var expandedCardId: String? = nil
    @State private var playingCardId: String? = nil

    private var filteredAll: [SrsCard] {
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return app.srsDeck.all.filter { c in
            if kindFilter != "all" && c.kind != kindFilter { return false }
            if onlyDue && c.dueDay > Dates.today() { return false }
            if !kw.isEmpty {
                let hay = "\(c.front) \(c.back) \(c.sourceSentence)".lowercased()
                if !hay.contains(kw) { return false }
            }
            return true
        }.sorted { $0.dueDay < $1.dueDay }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerBar
            if inSession {
                sessionView
            } else {
                browseView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { player.stop() }
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("复习中心").font(.system(size: 26, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("FSRS-6 记忆曲线 · 词卡星标/旧复习/短语/生词已自动合并 · 不认识隔 3 张、模糊隔 8 张当轮回队")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button {
                    app.showExampleSearchSheet = true
                } label: {
                    Label("全库例句搜索", systemImage: "magnifyingglass")
                }
                .toyOutline(Theme.primaryBlueDark, fontSize: 12)

                Button {
                    Task { await app.syncSrsWithServer() }
                } label: {
                    Label(app.srsSyncing ? "同步中…" : "同步 TV/Mac", systemImage: app.srsSyncing ? "arrow.triangle.2.circlepath.circle" : "arrow.triangle.2.circlepath")
                }
                .toyOutline(Theme.brandGreenDark, fontSize: 12)
                .disabled(app.srsSyncing)

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { showSyncSettings.toggle() }
                } label: {
                    Image(systemName: "gearshape")
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.white))
                        .overlay(Circle().strokeBorder(Theme.borderGray, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            if showSyncSettings {
                SurfaceCard(padding: 12, radius: 14) {
                    HStack(spacing: 10) {
                        Text("同步服务器").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.heading)
                        TextField("http://…:8765", text: Binding(get: { app.srsSyncBase }, set: { app.setSrsSyncBase($0) }))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 280)
                        Text(app.lastSrsSyncStatus.isEmpty ? "与电视端「复习 → Mac 同步」使用同一地址" : app.lastSrsSyncStatus)
                            .font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            }

            HStack(spacing: 8) {
                filterPill("all", "全部 \(app.srsDeck.size)")
                filterPill("word", "单词")
                filterPill("phrase", "短语/句块")
                filterPill("sentence", "句子")
                Spacer()
                if !inSession {
                    Button(onlyDue ? "只看今日到期" : "显示全部卡片") {
                        onlyDue.toggle()
                    }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                }
            }
        }
        .padding(.horizontal, 26).padding(.top, 22)
    }

    private func filterPill(_ tag: String, _ title: String) -> some View {
        let active = kindFilter == tag
        let countText: String = {
            guard tag != "all" else { return title }
            let n = app.srsDeck.all.filter { $0.kind == tag && (!onlyDue || $0.dueDay <= Dates.today()) }.count
            return "\(title) \(n)"
        }()
        return Button {
            kindFilter = tag
            if inSession { inSession = false }
        } label: {
            Text(countText)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(active ? Color.white : Theme.textPrimary)
                .padding(.horizontal, 13).padding(.vertical, 7)
                .background(Capsule().fill(active ? Theme.brandGreen : Color.white))
                .overlay(Capsule().strokeBorder(active ? Color.clear : Theme.borderGray, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 浏览模式

    private var browseView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.textSecondary)
                    TextField("筛选英文、释义或原句…", text: $keyword).textFieldStyle(.plain)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.borderGray, lineWidth: 1))
                .frame(maxWidth: 340)

                Spacer()
                let dueCount = app.srsDeck.dueCount(Dates.today())
                Button {
                    startSession(cardIDs: app.srsDeck.due(Dates.today()).map(\.id))
                } label: {
                    Label(dueCount > 0 ? "开始今日复习（\(dueCount)）" : "开始今日复习", systemImage: "play.fill")
                }
                .toyPrimary(Theme.brandGreen, fontSize: 13)
                .disabled(app.srsDeck.dueCount(Dates.today()) == 0)
                .opacity(dueCount == 0 ? 0.5 : 1)

                Button {
                    startSession(cardIDs: app.srsDeck.all.sorted { $0.dueDay < $1.dueDay }.prefix(40).map(\.id))
                } label: {
                    Label("自由复习 40 张", systemImage: "shuffle")
                }
                .toyOutline(Theme.brandGreenDark, fontSize: 13)
                .disabled(app.srsDeck.size == 0)
                .opacity(app.srsDeck.size == 0 ? 0.5 : 1)
            }
            .padding(.horizontal, 26)

            if filteredAll.isEmpty {
                EmptyStateView(icon: "checkmark.seal.fill",
                               title: app.srsDeck.size == 0 ? "复习牌组还是空的" : "当前筛选下没有卡片",
                               subtitle: app.srsDeck.size == 0 ? "在精讲词卡点星标 ★、收藏短语或添加生词，都会自动进入这里统一排程" : "可切换上方「显示全部卡片」或清空搜索词",
                               primaryTitle: "去课程精讲收词", primaryAction: { app.selection = .shelf })
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredAll) { card in
                            browseCard(card)
                        }
                    }.padding(.horizontal, 26).padding(.bottom, 26)
                }
            }
        }
    }

    private func browseCard(_ c: SrsCard) -> some View {
        let today = Dates.today()
        let due = c.dueDay <= today
        let isExpanded = expandedCardId == c.id
        return SurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    BrandBadge(text: c.cardKind.title, color: Theme.brandGreen)
                    BrandBadge(text: due ? (c.dueDay < today ? "逾期 \(today - c.dueDay) 天" : "今日到期") : "\(c.dueDay - today) 天后到期",
                               color: due ? Theme.orange : Theme.textSecondary)
                    if c.stability > 0 {
                        BrandBadge(text: String(format: "稳定度 %.1fd", c.stability), color: Theme.primaryBlue)
                    }
                    Spacer()
                    Button { toggleSourcePlayback(c) } label: {
                        Image(systemName: playingCardId == c.id ? "stop.circle.fill" : "play.circle.fill")
                            .font(.system(size: 20)).foregroundStyle(c.hasSourceAudio ? Theme.brandGreen : Theme.borderGray)
                    }
                    .buttonStyle(.plain).disabled(!c.hasSourceAudio)
                    .help(c.hasSourceAudio ? "播放出处原句音频" : "该卡没有绑定原句区间")

                    Button { expandedCardId = isExpanded ? nil : c.id } label: {
                        Label(isExpanded ? "收起出处" : "出处预览", systemImage: isExpanded ? "chevron.up" : "text.quote")
                            .font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                    }
                    .buttonStyle(.plain)

                    Button {
                        app.removeSrsCard(id: c.id)
                    } label: { Image(systemName: "trash").foregroundStyle(Theme.textSecondary) }
                    .buttonStyle(.plain).help("从复习中心移除（不删旧生词/短语库）")
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(c.front).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.heading).textSelection(.enabled)
                    if !c.ipa.isEmpty { Text(c.ipa).font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary) }
                    if !c.back.isEmpty { Text(c.back).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.brandGreenDark) }
                }
                if isExpanded {
                    SourcePreviewBlock(card: c, onJump: {
                        guard c.hasSourceAudio else { return }
                        Task { await app.jumpToCourseSentence(vid: c.vid, startMs: c.startMs, endMs: c.endMs) }
                    }, canJump: c.hasSourceAudio)
                }
            }
        }
    }

    private func startSession(cardIDs: [String]) {
        guard !cardIDs.isEmpty else { app.showToast("当前没有可复习的卡片"); return }
        var seen = Set<String>()
        queue = cardIDs.filter { seen.insert($0).inserted }
        initialCount = queue.count
        answeredCount = 0
        revealed = false
        sessionDone = false
        lastFeedback = ""
        inSession = true
        player.stop()
    }

    // MARK: - 当轮卡片流

    private var sessionView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button {
                        inSession = false
                        player.stop()
                    } label: { Label("返回列表", systemImage: "chevron.left") }
                        .toyOutline(Theme.textSecondary, fontSize: 12)
                    Spacer()
                    Text(sessionDone ? "本轮复习已完成" : "剩余 \(queue.count) 张 · 已认识 \(answeredCount) 次 · 起始 \(initialCount) 张")
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                }

                if !lastFeedback.isEmpty {
                    Text(lastFeedback).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.primaryBlueDark)
                }

                if sessionDone {
                    SurfaceCard(padding: 26, radius: 20) {
                        VStack(spacing: 14) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(Theme.brandGreen)
                            Text("太棒了，本轮 \(initialCount) 张全部过完！").font(.title2.weight(.heavy)).foregroundStyle(Theme.heading)
                            Text("FSRS 已按你的三档评分更新稳定度与到期日，下次到期会自动出现。")
                                .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                            HStack(spacing: 12) {
                                Button("再复习一轮到期卡") {
                                    startSession(cardIDs: app.srsDeck.due(Dates.today()).map(\.id))
                                }.toyPrimary(Theme.brandGreen, fontSize: 13)
                                Button("返回列表") { inSession = false }.toyOutline(Theme.brandGreenDark, fontSize: 13)
                            }
                        }.frame(maxWidth: .infinity)
                    }
                } else if let curID = queue.first, let card = app.srsDeck.get(id: curID) {
                    SurfaceCard(padding: 24, radius: 22) {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack(spacing: 8) {
                                BrandBadge(text: card.cardKind.title, color: Theme.brandGreen, filled: true)
                                Text("队列位置 \(queue.count)").font(.caption).foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Button { speakFront(card) } label: {
                                    Label("朗读", systemImage: "speaker.wave.2.fill")
                                }.toyOutline(Theme.brandGreenDark, fontSize: 12)
                                if card.hasSourceAudio {
                                    Button { toggleSourcePlayback(card) } label: {
                                        Label(playingCardId == card.id ? "停止原声" : "出处原声", systemImage: playingCardId == card.id ? "stop.fill" : "play.fill")
                                    }.toyOutline(Theme.primaryBlueDark, fontSize: 12)
                                }
                            }

                            Text(card.front)
                                .font(.system(size: 30, weight: .heavy)).foregroundStyle(Theme.heading)
                                .textSelection(.enabled)
                            if !card.ipa.isEmpty {
                                Text(card.ipa).font(.system(size: 16)).foregroundStyle(Theme.textSecondary)
                            }

                            if revealed {
                                Divider()
                                if !card.back.isEmpty {
                                    Text(card.back).font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                                }
                                if !card.note.isEmpty {
                                    Text(card.note).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                                }
                                SourcePreviewBlock(card: card, onJump: {
                                    Task { await app.jumpToCourseSentence(vid: card.vid, startMs: card.startMs, endMs: card.endMs) }
                                }, canJump: card.hasSourceAudio)
                            } else {
                                Button { withAnimation { revealed = true } } label: {
                                    Label("显示释义与出处（空格）", systemImage: "eye.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .toyOutline(Theme.brandGreenDark, fontSize: 15)
                                .keyboardShortcut(.space, modifiers: [])
                            }

                            HStack(spacing: 12) {
                                ratingButton(1, title: "不认识", sub: "隔 3 张回队", color: Theme.red, key: "1")
                                ratingButton(2, title: "模糊", sub: "隔 8 张回队", color: Theme.orange, key: "2")
                                ratingButton(3, title: "认识", sub: "进入长期间隔", color: Theme.brandGreen, key: "3")
                            }
                            .disabled(!revealed)
                            .opacity(revealed ? 1.0 : 0.45)
                        }
                    }
                    Text("小提示：按空格揭晓释义，按 1 / 2 / 3 直接评分。评分不会把卡片永久删掉。")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.horizontal, 26).padding(.bottom, 26)
        }
    }

    private func ratingButton(_ raw: Int, title: String, sub: String, color: Color, key: String) -> some View {
        Button { gradeCurrent(SrsRating(rawValue: raw) ?? .good) } label: {
            VStack(spacing: 4) {
                Text("\(raw) · \(title)").font(.system(size: 15, weight: .heavy))
                Text(sub).font(.system(size: 11)).opacity(0.9)
            }
            .frame(maxWidth: .infinity)
        }
        .toyPrimary(color, fontSize: 14)
        .keyboardShortcut(KeyEquivalent(Character(key)), modifiers: [])
    }

    private func gradeCurrent(_ rating: SrsRating) {
        guard let curID = queue.first, !revealed else { return }
        _ = app.srsDeck.grade(id: curID, rating: rating)
        queue.removeFirst()
        revealed = false
        if rating == .good {
            answeredCount += 1
            lastFeedback = "「认识」：已按 FSRS 间隔排入后续日程"
        } else {
            let gap = rating == .again ? 3 : 8
            let insertAt = min(queue.count, gap)
            queue.insert(curID, at: insertAt)
            lastFeedback = rating == .again ? "「不认识」：已插回 3 张之后再考一次" : "「模糊」：已插回 8 张之后再巩固一次"
        }
        app.notifyStudyChange()
        app.saveStudyDebounced()
        if queue.isEmpty {
            sessionDone = true
            Task { await app.syncSrsWithServer() }
        }
    }

    private func speakFront(_ c: SrsCard) {
        if playingCardId != nil { player.stop(); playingCardId = nil }
        LessonNarrator.shared.speak(key: "srs-\(c.id)", segments: [LessonSpeechSegment(language: "en-US", text: c.front)],
                                    rate: app.prefs.lessonSpeechRate)
    }

    private func toggleSourcePlayback(_ c: SrsCard) {
        if playingCardId == c.id {
            player.stop(); playingCardId = nil
            return
        }
        guard c.hasSourceAudio else { app.showToast("该卡片暂未绑定出处音频区间"); return }
        let base: String = c.vid.hasPrefix("imp_") && !app.localEngine.baseURL.isEmpty ? app.localEngine.baseURL : app.baseURL
        if LocalEngine.isNativeMode(base) {
            playingCardId = c.id
            Task {
                do {
                    let info = try await APIClient.shared.stream(base, c.vid)
                    guard let url = app.audioProxyURL(info.resolvedURLPath) else { return }
                    await MainActor.run {
                        player.prepareAndPlay(url: url, startMs: c.startMs, endMs: c.endMs, speed: 1.0) {
                            playingCardId = nil
                        }
                    }
                } catch {
                    await MainActor.run {
                        playingCardId = nil
                        app.showToast("试听失败：\(error.localizedDescription)")
                    }
                }
            }
            return
        }
        guard let url = URL(string: APIClient.shared.normalizeBase(base) + "/api/audio/\(c.vid)") else { return }
        playingCardId = c.id
        player.prepareAndPlay(url: url, startMs: c.startMs, endMs: c.endMs, speed: 1.0) { }
    }
}

/// 出处预览：前后句 + 原句（星标词高亮）+ 中文 + 跳原句跟读
struct SourcePreviewBlock: View {
    let card: SrsCard
    var onJump: (() -> Void)? = nil
    var canJump: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "location.fill").font(.system(size: 10)).foregroundStyle(Theme.brandGreen)
                Text(card.courseTitle.isEmpty ? "出处上下文" : card.courseTitle)
                    .font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.brandGreenDark).lineLimit(1)
                if !card.vid.isEmpty {
                    Text(Fmt.fmtMs(card.startMs)).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if canJump, let onJump {
                    Button(action: onJump) {
                        Label("跳原句跟读", systemImage: "arrow.right.circle.fill")
                            .font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                    }.buttonStyle(.plain)
                }
            }
            if !card.contextBefore.isEmpty {
                Text(card.contextBefore).font(.system(size: 12)).foregroundStyle(Theme.textSecondary.opacity(0.8))
            }
            if !card.sourceSentence.isEmpty {
                Text(highlighted(card.sourceSentence, needle: card.front))
                    .font(.system(size: 13.5, weight: .semibold))
            } else if card.sourceSentence.isEmpty && !card.back.isEmpty {
                EmptyView()
            }
            if !card.sourceZh.isEmpty {
                Text(card.sourceZh).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            if !card.contextAfter.isEmpty {
                Text(card.contextAfter).font(.system(size: 12)).foregroundStyle(Theme.textSecondary.opacity(0.8))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.warmCardBg))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.warmCardStroke, lineWidth: 1))
    }

    private func highlighted(_ full: String, needle: String) -> AttributedString {
        var attr = AttributedString(full)
        let ns = full as NSString
        let range = ns.range(of: needle, options: .caseInsensitive)
        if range.location != NSNotFound, let r = Range(range, in: full), let ar = Range(r, in: attr) {
            attr[ar].backgroundColor = Color(hex: 0xFFF3C4)
            attr[ar].foregroundColor = Theme.brandGreenDark
        }
        return attr
    }
}
