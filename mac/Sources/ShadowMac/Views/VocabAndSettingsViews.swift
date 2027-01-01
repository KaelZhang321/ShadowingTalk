import SwiftUI
import AppKit
import AVFoundation
import ShadowCore

private struct LookupTarget: Identifiable {
    let id = UUID()
    let word: String
}

// MARK: - 单词本（对齐参考 words.jpg：绿色三格统计横幅 + 字母分组白卡词条列表）

struct VocabView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var speaker = SpeechSpeaker()
    @State private var mode = 0 // 0 我的生词本 / 1 内置词根词库
    @State private var query = ""
    @State private var onlyFav = false
    @State private var target: LookupTarget? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text("单词本").font(.system(size: 28, weight: .heavy)).foregroundStyle(Theme.heading)
                Spacer()
                StreakTimerPill()
            }

            // 绿色三格统计横幅
            HStack(spacing: 0) {
                greenStat("\(app.vocab.size)", "已收藏生词")
                Rectangle().fill(Color.white.opacity(0.25)).frame(width: 1, height: 40)
                greenStat("\(app.deck.entries)", "内置词库")
                Rectangle().fill(Color.white.opacity(0.25)).frame(width: 1, height: 40)
                greenStat("\(app.vocab.items.values.filter { $0.st >= 5 }.count)", "已掌握")
            }
            .padding(.vertical, 20)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.brandGreen))
            .shadow(color: Theme.brandGreenDark.opacity(0.25), radius: 12, y: 5)

            // 搜索 + 生词/词库切换 + 导出
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                    TextField(mode == 0 ? "搜索生词本里的单词或释义" : "搜索 721 内置词库（单词、音标、词根）", text: $query)
                        .textFieldStyle(.plain).font(.system(size: 14))
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.caption) }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 13).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.borderGray, lineWidth: 1.2))

                HStack(spacing: 2) {
                    modePill(0, "生词本 \(app.vocab.size)")
                    modePill(1, "词库 \(app.deck.entries)")
                }
                .padding(3).background(RoundedRectangle(cornerRadius: 12).fill(Theme.softGray))

                if mode == 1 {
                    Button(onlyFav ? "✓ 仅收藏" : "仅收藏") { onlyFav.toggle() }
                        .toyOutline(onlyFav ? Theme.brandGreenDark : Theme.textSecondary, fontSize: 12)
                }

                Menu {
                    Button("导出 CSV") {
                        ExportHelper.saveWithPanel(rows: app.exportRows(for: .vocab), format: .csv, defaultName: "ShadowingTalk_生词本", app: app)
                    }
                    Button("导出 TSV") {
                        ExportHelper.saveWithPanel(rows: app.exportRows(for: .vocab), format: .tsv, defaultName: "ShadowingTalk_生词本", app: app)
                    }
                } label: {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }

            if mode == 0 {
                vocabGroupedList
            } else {
                deckGroupedList
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $target) { t in
            WordCardSheet(raw: t.word)
                .environmentObject(app)
        }
        .onDisappear { speaker.synth.stopSpeaking() }
    }

    private func greenStat(_ v: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(v).font(.system(size: 30, weight: .heavy)).foregroundStyle(.white)
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white.opacity(0.88))
        }
        .frame(maxWidth: .infinity)
    }

    private func modePill(_ m: Int, _ title: String) -> some View {
        Button { mode = m } label: {
            Text(title).font(.system(size: 12, weight: .bold))
                .foregroundStyle(mode == m ? Theme.primaryBlueDark : Theme.textSecondary)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(mode == m ? Color.white : Color.clear))
        }.buttonStyle(.plain)
    }

    private func groupLetter(_ w: String) -> String {
        guard let first = w.uppercased().first, first.isLetter else { return "#" }
        return String(first)
    }

    @ViewBuilder private var vocabGroupedList: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let list = app.vocab.items.values.sorted { $0.word.lowercased() < $1.word.lowercased() }.filter { v in
            if q.isEmpty { return true }
            let zh = app.deck.words[v.word]?.zh ?? ""
            return v.word.lowercased().contains(q) || zh.lowercased().contains(q)
        }
        if list.isEmpty {
            EmptyStateView(icon: "text.book.closed", title: query.isEmpty ? "生词本还没有单词" : "没有匹配的生词",
                           subtitle: "在跟读句子中点击任意单词，打开词卡后点书签图标即可收藏",
                           primaryTitle: "去学习选课", primaryAction: { app.selection = .shelf })
        } else {
            let grouped = Dictionary(grouping: list) { groupLetter($0.word) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(grouped.keys.sorted(), id: \.self) { letter in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(letter).font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.brandGreenDark).padding(.leading, 4)
                            VStack(spacing: 0) {
                                ForEach(Array(grouped[letter]!.enumerated()), id: \.element.word) { idx, v in
                                    wordRow(key: v.word, sub: app.deck.words[v.word].map { WordResolver.zhShort($0) } ?? "词库未收录",
                                            meta: VocabBook.dueLabel(v.st) + " · \(v.at)", inVocab: true,
                                            onAdvance: v.st < 5 ? { app.vocab.advance(v.word); app.notifyStudyChange() } : nil)
                                    if idx < (grouped[letter]?.count ?? 1) - 1 {
                                        Divider().padding(.leading, 16)
                                    }
                                }
                            }
                            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
                            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.borderGray.opacity(0.8)))
                        }
                    }
                    .padding(.bottom, 70)
                }
            }
        }
    }

    @ViewBuilder private var deckGroupedList: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let allKeys = app.deck.words.keys.sorted().filter { k in
            if onlyFav && !app.vocab.contains(k) { return false }
            if q.isEmpty { return true }
            let e = app.deck.words[k]
            return k.contains(q) || (e?.zh.lowercased().contains(q) ?? false) || (e?.p.contains(q) ?? false)
        }
        let shown = Array(allKeys.prefix(180))
        let grouped = Dictionary(grouping: shown) { groupLetter($0) }
        VStack(alignment: .leading, spacing: 6) {
            if allKeys.count > shown.count {
                Text("共匹配 \(allKeys.count) 词，显示前 \(shown.count) 个；输入关键词可精确查找。")
                    .font(.system(size: 11)).foregroundStyle(Theme.textSecondary).padding(.horizontal, 4)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(grouped.keys.sorted(), id: \.self) { letter in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(letter).font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.brandGreenDark).padding(.leading, 4)
                            VStack(spacing: 0) {
                                ForEach(Array(grouped[letter]!.enumerated()), id: \.element) { idx, k in
                                    let e = app.deck.words[k]
                                    wordRow(key: k,
                                            sub: e.map { WordResolver.zhShort($0) } ?? "",
                                            meta: (e?.ps ?? "") + (e?.p.isEmpty == false ? " /\(e!.p)/" : ""),
                                            inVocab: app.vocab.contains(k), onAdvance: nil)
                                    if idx < (grouped[letter]?.count ?? 1) - 1 {
                                        Divider().padding(.leading, 16)
                                    }
                                }
                            }
                            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
                            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.borderGray.opacity(0.8)))
                        }
                    }
                    .padding(.bottom, 70)
                }
            }
        }
    }

    private func wordRow(key: String, sub: String, meta: String, inVocab: Bool, onAdvance: (() -> Void)?) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(key).font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.heading)
                Text(sub.isEmpty ? "词库未收录详细释义" : sub).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer()
            if !meta.isEmpty {
                Text(meta).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Button { speaker.speak(key) } label: {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 13)).foregroundStyle(Theme.primaryBlueDark)
                    .frame(width: 32, height: 32)
            }.buttonStyle(.plain)
            if let adv = onAdvance {
                Button("升档", action: adv).buttonStyle(.plain).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
            }
            Button {
                if mode == 0 { app.vocab.remove(key); app.notifyStudyChange() }
                else { _ = app.toggleVocab(wordKey: key, atLabel: "今天") }
            } label: {
                Image(systemName: inVocab ? "bookmark.fill" : "bookmark").font(.system(size: 14))
                    .foregroundStyle(inVocab ? Theme.brandGreenDark : Theme.textSecondary)
                    .frame(width: 30, height: 30)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .contentShape(Rectangle())
        .onTapGesture { target = LookupTarget(word: key) }
    }
}

// MARK: - 学习成长（对齐参考 growth.png：蓝色渐变 Hero + 双白卡路线/怎么学 + 徽章亮点）

struct StatsView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("学习成长").font(.system(size: 28, weight: .heavy)).foregroundStyle(Theme.heading)
                        Text("你的英语旅程，每天都在稳步变好。").font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    }
                        Spacer()
                        Button {
                            app.showReportCardSheet = true
                        } label: {
                            Label("今日战报卡", systemImage: "rectangle.portrait.and.arrow.forward")
                        }
                        .toyOutline(Theme.brandGreenDark, fontSize: 12)
                        StreakTimerPill()
                    }

                growthHeroCard

                HStack(alignment: .top, spacing: 20) {
                    howToLearnCard
                    levelRoadmapCard
                }

                achievementSection

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("近 7 天专注时长").font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.heading)
                            Spacer()
                            Text("每日目标 \(ProgressStore.dayTargetMin) 分钟").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                        }
                        let mins = app.progress.weekMinutes()
                        GeometryReader { geo in
                            let maxV = max(Double(ProgressStore.dayTargetMin), Double(mins.max() ?? 1)) * 1.15
                            HStack(alignment: .bottom, spacing: 20) {
                                ForEach(0..<7, id: \.self) { i in
                                    VStack(spacing: 6) {
                                        Text(mins[i] > 0 ? "\(mins[i])m" : "").font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                                        RoundedRectangle(cornerRadius: 7)
                                            .fill(i == 6 ? Theme.brandGreen : Theme.brandGreen.opacity(0.45))
                                            .frame(height: max(5, CGFloat(mins[i]) / maxV * (geo.size.height - 34)))
                                        Text(dayLabel(i)).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                                    }.frame(maxWidth: .infinity)
                                }
                            }
                        }.frame(height: 150)
                    }
                }

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("最近跟读评分（本地节奏模型）").font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.heading)
                        if app.progress.scores.isEmpty {
                            Text("还没有跟读评分记录。在工作台点击麦克风按钮并朗读后会记录在这里。")
                                .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary).padding(.vertical, 8)
                        } else {
                            ForEach(Array(app.progress.scores.prefix(12).enumerated()), id: \.offset) { _, r in
                                HStack(spacing: 12) {
                                    BrandBadge(text: r.grade, color: Theme.scoreColor(r.total))
                                    Text(r.grade != "未检测到人声" ? "\(r.total)" : "—").font(.title3.weight(.heavy)).frame(width: 40, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.sentence).font(.system(size: 13)).foregroundStyle(Theme.heading).lineLimit(1)
                                        Text("\(r.date) · 节奏 \(r.rhythm) · 完整 \(r.complete) · 流利 \(r.fluency)").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer()
                                }.padding(.vertical, 3)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 8)
            .padding(.bottom, 30)
        }
    }

    private var growthHeroCard: some View {
        let g = app.growth
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(hex: 0x1D4F91), Color(hex: 0x2E80BE)], startPoint: .leading, endPoint: .trailing)
            // 背景装饰光圈
            Circle().fill(Color.white.opacity(0.06)).frame(width: 240, height: 240).offset(x: 480, y: -60)

            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("当前等级  YOUR CURRENT LEVEL")
                        .font(.system(size: 10, weight: .heavy)).foregroundStyle(Theme.yellow)
                    Text("Lv. \(g.level)").font(.system(size: 38, weight: .heavy)).foregroundStyle(.white)
                    Text(g.profile.title).font(.system(size: 20, weight: .heavy)).foregroundStyle(.white)
                    Text("\(g.profile.englishTitle) · \(g.profile.ability)")
                        .font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.85))

                    VStack(alignment: .leading, spacing: 5) {
                        Text(g.level == 10 ? "今日目标：保持语感，自由复习" : "今日目标：开口跟读几句，向下一级迈进")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        HStack(spacing: 10) {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.black.opacity(0.28)).frame(height: 8)
                                    Capsule().fill(Theme.yellow).frame(width: max(8, CGFloat(g.levelProgress) * geo.size.width), height: 8)
                                }
                            }
                            .frame(height: 8)
                            Text("\(g.currentLevelXP) / \(g.nextLevelXP) XP")
                                .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.yellow)
                        }
                    }
                    .padding(.top, 6)

                    HStack(spacing: 16) {
                        Text("总 XP \(g.totalXP)")
                        Text("专注 \(g.totalMinutes) 分钟")
                        Text("练过 \(g.practicedSentences) 句")
                        Text("连续 \(app.progress.streak()) 天")
                    }
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white.opacity(0.85))
                    .padding(.top, 2)
                }
                Spacer(minLength: 10)

                VStack(spacing: 6) {
                    ZStack {
                        Circle().fill(Color.white.opacity(0.12)).frame(width: 138, height: 138)
                        Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 2).frame(width: 138, height: 138)
                        MascotParrot(size: 122)
                    }
                    Text(g.todayCheckedIn ? "今日已打卡" : "今天学习即打卡")
                        .font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Theme.heading)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(Theme.yellow))
                }
            }
            .padding(26)
        }
        .background(Color(hex: 0x1D4F91))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Color.black.opacity(0.1), radius: 18, y: 8)
    }

    private var howToLearnCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 16) {
                Text("怎么学").font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.heading)
                Text("每天几句，量变引起质变。").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                tipRow("play.fill", Color(hex: 0x8B5CF6), "完成今日精听", "点句子即播，用 AB 循环吃透难点句") {
                    app.selection = app.activePractice != nil ? .practice : .shelf
                }
                tipRow("arrow.clockwise", Theme.primaryBlue, "复习你的收藏", "去短语库刷闪卡，用中文回忆英文") {
                    app.selection = .phrases
                }
                tipRow("lightbulb.fill", Theme.amber, "养成跟读习惯", "查看快捷键、XP 规则与七步说明") {
                    app.selection = .guide
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func tipRow(_ icon: String, _ color: Color, _ t: String, _ sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11).fill(color.opacity(0.14)).frame(width: 38, height: 38)
                    Image(systemName: icon).font(.system(size: 15, weight: .bold)).foregroundStyle(color)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(t).font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                    Text(sub).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                Spacer()
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var levelRoadmapCard: some View {
        let g = app.growth
        return SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("等级路线").font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.heading)
                Text("当前称号：Lv.\(g.level) \(g.profile.title)").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)

                ForEach(Array(["每天专注开口几分钟，XP 只涨不跌", "跟读去重句子累计 \(g.practicedSentences) 句（每日前 20 句计 XP）", "下一级还需 \(g.remainingXP) XP，满级 Lv.10"].enumerated()), id: \.offset) { idx, text in
                    HStack(spacing: 10) {
                        ZStack {
                            Circle().fill(Theme.primaryBlueDark).frame(width: 22, height: 22)
                            Text("\(idx + 1)").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
                        }
                        Text(text).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.textPrimary).lineLimit(2)
                    }
                }

                Divider().padding(.vertical, 2)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                    ForEach(GrowthSummary.profiles, id: \.level) { p in
                        let cur = p.level == g.level
                        let reached = p.level <= g.level
                        Text("Lv.\(p.level)")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(cur ? Color.white : (reached ? Theme.primaryBlueDark : Theme.textSecondary))
                            .frame(maxWidth: .infinity).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(cur ? Theme.primaryBlueDark : (reached ? Theme.skyLight.opacity(0.7) : Theme.softGray)))
                            .help("\(p.title) · \(p.englishTitle)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var achievementSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("成长亮点").font(.system(size: 19, weight: .heavy)).foregroundStyle(Theme.heading)
                Text("成就徽章 \(app.growth.achievements.filter { $0.unlocked }.count)/\(app.growth.achievements.count)")
                    .font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color(hex: 0x8C5A12))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Theme.yellow.opacity(0.35)))
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                ForEach(app.growth.achievements) { a in
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(a.unlocked ? Theme.greenTint : Theme.softGray).frame(width: 44, height: 44)
                            Image(systemName: a.icon).font(.system(size: 19)).foregroundStyle(a.unlocked ? Theme.brandGreenDark : Theme.textSecondary)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.title).font(.system(size: 13.5, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                            Text(a.detail).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                            ProgressView(value: Double(a.progress), total: Double(max(1, a.target))).tint(Theme.brandGreen)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 20).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.borderGray))
                }
            }
        }
    }

    private func dayLabel(_ i: Int) -> String {
        if i == 6 { return "今天" }
        let d = Calendar.current.date(byAdding: .day, value: -(6 - i), to: Date()) ?? Date()
        let f = DateFormatter(); f.dateFormat = "M/d"
        return f.string(from: d)
    }
}

// MARK: - 设置（对齐 settings.jpg：绿色小标题分组 + 圆角白面板行 + 右侧下拉胶囊 / 绿 Switch）

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @State private var draftBase = ""
    @State private var saving = false
    @State private var msg = ""
    @State private var micStatusText = ""
    @State private var confirmReset = false
    @State private var draftProxy = ""
    @State private var proxyMsg = ""
    @State private var draftLLMBase = ""
    @State private var draftLLMKey = ""
    @State private var draftLLMModel = ""
    @State private var llmMsg = ""
    @State private var llmPreset = "ollama"
    @State private var ollamaModels: [String] = []
    @State private var llmTesting = false
    @State private var llmKeyMask = ""
    @State private var soeEnabled = true
    @State private var soeAppId = ""
    @State private var soeSecretId = ""
    @State private var soeSecretKey = ""
    @State private var soeSaving = false
    @State private var soeMsg = ""
    @State private var translationProvider: OnlineTranslationProvider = TranslationPreferences.provider
    @State private var deepLKeyDraft = ""
    @State private var deepLMsg = ""
    @State private var deepLHasKey = DeepLKeyStore.hasKey
    @State private var videoFolderStats: (count: Int, totalBytes: Int64) = (0, 0)
    @State private var videoDirMsg = ""
    @State private var pendingNewVideoDir: URL? = nil
    @State private var showDirChangeDialog = false
    @State private var migratingVideos = false
    @State private var migrationProgressText = ""
    @State private var migrationCurrent = 0
    @State private var migrationTotal = 0
    @State private var videoAutoSync = VideoCloudSyncService.autoSyncEnabled
    @StateObject private var speechModels = LocalSpeechModelManager.shared
    @State private var neuralVoice: NeuralSpeechVoice = NeuralVoicePreferences.preferred
    @State private var accessibilityTrusted = AccessibilityPermission.isTrusted
    @State private var screenRecordingGranted = ScreenCapturePermission.isGranted
    @State private var doubleClickLookup = SelectionPreferences.doubleClickLookupEnabled
    @State private var clipboardFallback = SelectionPreferences.clipboardFallbackEnabled
    @State private var languageToolEnabled = SelectionPreferences.languageToolEnabled
    @State private var confirmRemoveSpeechModel = false
    @State private var speechPreviewOwner = UUID()
    @State private var accountEmail = ""
    @State private var accountUsername = ""
    @State private var accountPassword = ""
    @State private var accountAuthMode = false // false=登录 true=注册
    @State private var accountBusy = false
    @State private var accountMsg = ""
    @State private var confirmAccountRestore = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("设置").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.primaryBlueDark)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.skyLight))
                        Text("设置").font(.system(size: 28, weight: .heavy)).foregroundStyle(Theme.heading)
                        Text("管理您的学习体验").font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    StreakTimerPill()
                }

                accountSyncGroup

                settingGroup(title: "播放", icon: "play.circle.fill") {
                    settingRow("默认字幕模式", sub: "七步跟读默认字幕（英文/词下/隐藏）；100LS 字幕由当前阶段理论自动决定。") {
                        pillMenu(value: prefSubModeTitle) {
                            ForEach([SubtitleDisplayMode.english, .gloss, .hidden]) { m in
                                Button(m.title) { app.prefs.defaultSubtitleMode = m; app.savePrefs() }
                            }
                        }
                    }
                    dividerLine()
                    settingRow("默认速度", sub: "设置新精听练习的默认播放速度。") {
                        pillMenu(value: String(format: "%.2gx", app.prefs.defaultSpeed)) {
                            ForEach([0.6, 0.7, 0.8, 0.9, 1.0, 1.15, 1.3, 1.5], id: \.self) { v in
                                Button(String(format: "%.2gx", v)) { app.prefs.defaultSpeed = Double(v); app.savePrefs() }
                            }
                        }
                    }
                    dividerLine()
                    settingRow("字幕时间偏移", sub: "字幕偏早用 +0.1s 推迟、偏晚用 -0.1s 提前（±3s，对齐 0.1s）。区间 A/B 同步平移。") {
                        HStack(spacing: 6) {
                            Button("-0.1s") { app.prefs.subtitleDelayMs = IntervalModel.clampSubtitleDelay(app.prefs.subtitleDelayMs - 100); app.savePrefs() }.toyOutline(fontSize: 11)
                            Text(String(format: "%+.1fs", Double(app.prefs.subtitleDelayMs) / 1000.0))
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced)).frame(width: 46, alignment: .center)
                            Button("+0.1s") { app.prefs.subtitleDelayMs = IntervalModel.clampSubtitleDelay(app.prefs.subtitleDelayMs + 100); app.savePrefs() }.toyOutline(fontSize: 11)
                        }
                    }
                    dividerLine()
                    settingRow("字幕字体大小", sub: "调整舞台字幕的字号。") {
                        HStack(spacing: 6) {
                            Button("A-") { app.prefs.fontSize = max(20, app.prefs.fontSize - 2); app.savePrefs() }.toyOutline(fontSize: 12)
                            Text("\(Int(app.prefs.fontSize))").font(.system(size: 13, weight: .bold)).frame(width: 26)
                            Button("A+") { app.prefs.fontSize = min(40, app.prefs.fontSize + 2); app.savePrefs() }.toyOutline(fontSize: 12)
                        }
                    }
                    dividerLine()
                    settingRow("查词自动暂停原声", sub: "点击单词查看词卡时自动暂停播放，避免错过原句。") {
                        Toggle("", isOn: prefPauseWord).labelsHidden().toggleStyle(.switch).tint(Theme.brandGreen)
                    }
                    dividerLine()
                    settingRow("全文阅读默认显示释义", sub: "在「完整」页签中默认在每个英文单词下方显示词库短释义。") {
                        Toggle("", isOn: prefReaderGloss).labelsHidden().toggleStyle(.switch).tint(Theme.brandGreen)
                    }
                }

                settingGroup(title: "词典与翻译", icon: "character.book.closed.fill") {
                    settingRow("内置词库与系统词典", sub: "查词依次使用 Anki 内置词库（\(app.deck.entries) 词）→ 扩展内置词条（\(SupplementalLexicon.glossaryCount) 条）→ macOS 系统词典 → 词根词缀与同根关联词引擎；本机即可出结果，不联网。") {
                        BrandBadge(text: "本机即时可查", color: Theme.brandGreen)
                    }
                    dividerLine()
                    settingRow("在线翻译提供方", sub: "本机词库与系统词典未覆盖时，可在词卡上一键翻译当前单词。Google 免费无需 Key；DeepL 需自备 API Key。") {
                        pillMenu(value: translationProvider.displayName) {
                            ForEach(OnlineTranslationProvider.allCases, id: \.rawValue) { p in
                                Button(p.displayName) {
                                    translationProvider = p
                                    TranslationPreferences.provider = p
                                }
                            }
                        }
                    }
                    dividerLine()
                    settingRow("DeepL API Key", sub: deepLHasKey ? "已保存到 macOS 钥匙串（免费版 Key 以 :fx 结尾，自动选择 api-free 端点）；Key 不写日志、不进入 AI 提示词。" : "仅在选择 DeepL 时需要。Key 只存 macOS 钥匙串，不写日志、不进入 AI 提示词。") {
                        HStack(spacing: 8) {
                            SecureField("粘贴 DeepL Key", text: $deepLKeyDraft)
                                .textFieldStyle(.roundedBorder).frame(width: 170)
                            Button("保存") {
                                do {
                                    try DeepLKeyStore.save(deepLKeyDraft)
                                    deepLHasKey = DeepLKeyStore.hasKey
                                    deepLMsg = deepLHasKey ? "已存入钥匙串" : "Key 为空"
                                    deepLKeyDraft = ""
                                } catch {
                                    deepLMsg = error.localizedDescription
                                }
                            }.toyPrimary(Theme.brandGreen, fontSize: 12).disabled(deepLKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                            if deepLHasKey {
                                Button("清除") {
                                    DeepLKeyStore.delete()
                                    deepLHasKey = false
                                    deepLMsg = "已清除钥匙串中的 DeepL Key"
                                }.toyOutline(Theme.red, fontSize: 12)
                            }
                        }
                    }
                    if !deepLMsg.isEmpty {
                        Text(deepLMsg).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).padding(.horizontal, 14)
                    }
                }

                settingGroup(title: "本地语音模型", icon: "waveform.badge.mic") {
                    settingRow("Kokoro 本地神经语音", sub: speechModels.statusDetail) {
                        BrandBadge(
                            text: speechModels.phase.isReady ? "已就绪" : (speechModels.phase.isBusy ? "下载中" : "系统语音回退"),
                            color: speechModels.phase.isReady ? Theme.brandGreen : (speechModels.phase.isBusy ? Theme.primaryBlue : Theme.amber)
                        )
                    }
                    if case .downloading(let progress) = speechModels.phase {
                        dividerLine()
                        HStack(spacing: 10) {
                            ProgressView(value: Double(progress), total: 100).tint(Theme.brandGreen)
                            Text("\(progress)%").font(.system(size: 11.5, weight: .bold).monospacedDigit()).foregroundStyle(Theme.textSecondary).frame(width: 38, alignment: .trailing)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 12)
                    }
                    dividerLine()
                    settingRow("英文神经声线", sub: "Heart / Michael 为 Kokoro 离线英文声线；中文、日韩文或模型缺失时自动回退 macOS 系统语音。") {
                        Picker("", selection: Binding(get: { neuralVoice }, set: { newValue in
                            neuralVoice = newValue
                            NeuralVoicePreferences.preferred = newValue
                        })) {
                            ForEach(NeuralSpeechVoice.allCases) { voice in
                                Text(voice.shortName).tag(voice)
                            }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                    }
                    dividerLine()
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            if speechModels.phase.isReady {
                                Button("试听神经语音") {
                                    NaturalSpeechService.shared.speak(
                                        "Hello! This is your local neural voice. Keep shadowing every day.",
                                        language: "en-US", owner: speechPreviewOwner
                                    )
                                }
                                .toyPrimary(Theme.brandGreen, fontSize: 12)
                                if speechModels.isUsingLegacyDirectory {
                                    Button("迁移到新目录") { speechModels.startDownload() }
                                        .toyOutline(Theme.brandGreenDark, fontSize: 12)
                                }
                            } else {
                                Button("下载神经语音包") { speechModels.startDownload() }
                                    .toyPrimary(Theme.brandGreen, fontSize: 12)
                                    .disabled(speechModels.phase.isBusy)
                            }
                            if speechModels.phase.isBusy {
                                Button("取消下载") { speechModels.cancelDownload() }.toyOutline(Theme.red, fontSize: 12)
                            }
                            Button("重新检测") { speechModels.refresh() }.toyOutline(fontSize: 12)
                            Button("打开模型文件夹") { speechModels.openModelFolder() }.toyOutline(fontSize: 12)
                            Spacer()
                            if speechModels.phase.isReady && speechModels.usesManagedDirectory {
                                Button("移除模型") { confirmRemoveSpeechModel = true }.toyOutline(Theme.red, fontSize: 12)
                            }
                        }
                        Text("模型保存在 \(speechModels.directory.path)，下载后由 CoreML 离线推理，无需联网；下载中断会保留分片以便续传。")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if speechModels.isUsingLegacyDirectory {
                            Text("当前检测到旧版本地模型目录（只读复用）：\(speechModels.activeDirectory?.path ?? "")。重新下载会安装到上方新目录。")
                                .font(.system(size: 11)).foregroundStyle(Theme.amber)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 14)
                }

                settingGroup(title: "划词翻译与语法纠错", icon: "cursorarrow.rays") {
                    settingRow("辅助功能权限", sub: accessibilityTrusted ? "已授权：可在其他应用读取选中文本，支持全局快捷键与双击/拖选划词。" : "未授权：无法读取其他应用选区；仍可手动输入或使用剪贴板翻译。授权后无需重启。") {
                        HStack(spacing: 8) {
                            BrandBadge(text: accessibilityTrusted ? "已授权" : "未授权", color: accessibilityTrusted ? Theme.brandGreen : Theme.amber)
                            if !accessibilityTrusted {
                                Button("申请权限") {
                                    AccessibilityPermission.requestPrompt()
                                    accessibilityTrusted = AccessibilityPermission.isTrusted
                                }
                                .toyPrimary(Theme.brandGreen, fontSize: 11.5)
                                Button("打开系统设置") { AccessibilityPermission.openSystemSettings() }
                                    .toyOutline(Theme.textPrimary, fontSize: 11.5)
                            }
                            Button("重新检查") {
                                accessibilityTrusted = AccessibilityPermission.isTrusted
                                SelectionPanelCoordinator.shared.refreshPreferences()
                            }
                            .toyOutline(fontSize: 11.5)
                        }
                    }
                    dividerLine()
                    settingRow("屏幕录制权限", sub: screenRecordingGranted ? "已授权：⌥S 可框选任意屏幕区域（视频字幕/图片/不可选中文本）进行本地 Vision OCR 取词。" : "截图取词（⌥S）需要屏幕录制权限，用于识别视频字幕、图片或无法选中的文字；截图仅在本机内存处理，不上传。") {
                        HStack(spacing: 8) {
                            BrandBadge(text: screenRecordingGranted ? "已授权" : "未授权", color: screenRecordingGranted ? Theme.brandGreen : Theme.amber)
                            if !screenRecordingGranted {
                                Button("申请权限") {
                                    _ = ScreenCapturePermission.request()
                                    screenRecordingGranted = ScreenCapturePermission.isGranted
                                }
                                .toyPrimary(Theme.brandGreen, fontSize: 11.5)
                                Button("打开系统设置") { ScreenCapturePermission.openSystemSettings() }
                                    .toyOutline(Theme.textPrimary, fontSize: 11.5)
                            }
                            Button("重新检查") {
                                screenRecordingGranted = ScreenCapturePermission.isGranted
                            }
                            .toyOutline(fontSize: 11.5)
                        }
                    }
                    dividerLine()
                    settingRow("双击 / 拖选自动划词", sub: "开启后双击单个单词或拖拽选中文字（≥12pt）自动弹出浮窗；需要辅助功能权限。") {
                        Toggle("", isOn: Binding(get: { doubleClickLookup }, set: { newValue in
                            doubleClickLookup = newValue
                            SelectionPreferences.doubleClickLookupEnabled = newValue
                            SelectionPanelCoordinator.shared.refreshPreferences()
                        }))
                        .labelsHidden().toggleStyle(.switch).tint(Theme.brandGreen)
                    }
                    dividerLine()
                    settingRow("剪贴板回退（⌘C）", sub: "辅助功能读不到选区时临时模拟 ⌘C 并恢复原剪贴板；密码管理器与安全输入框始终排除。") {
                        Toggle("", isOn: Binding(get: { clipboardFallback }, set: { newValue in
                            clipboardFallback = newValue
                            SelectionPreferences.clipboardFallbackEnabled = newValue
                        }))
                        .labelsHidden().toggleStyle(.switch).tint(Theme.brandGreen)
                    }
                    dividerLine()
                    settingRow("LanguageTool 云端增强", sub: "本地 Harper 始终离线检查语法与拼写；开启后联网调用 LanguageTool 合并更多建议，失败时保留本地结果。") {
                        Toggle("", isOn: Binding(get: { languageToolEnabled }, set: { newValue in
                            languageToolEnabled = newValue
                            SelectionPreferences.languageToolEnabled = newValue
                        }))
                        .labelsHidden().toggleStyle(.switch).tint(Theme.brandGreen)
                    }
                    dividerLine()
                    settingRow("全局快捷键", sub: "⌥D 划词翻译 · ⌥G 划词语法纠错并替换原文 · ⌥V 翻译剪贴板 · ⌥S 截图取词（视频字幕/图片/任意屏幕文字）；也可从菜单「学习工具」触发。") {
                        BrandBadge(text: "全局生效", color: Theme.brandGreen)
                    }
                }

                settingGroup(title: "数据来源与本机独立引擎", icon: "desktopcomputer") {
                    settingRow("当前数据来源", sub: "默认使用 App 内置的本机引擎（Python/yt-dlp/语料/切句全部随包内置，无需连接外部服务器）；也可切换成与 Android 电视共用远端服务端。") {
                        pillMenu(value: app.engineMode == "local" ? "本机独立引擎" : "远程服务端") {
                            Button("本机独立引擎（默认）") { Task { await app.setEngineMode("local") } }
                            Button("远程服务端（与电视共用）") { Task { await app.setEngineMode("remote", remoteBase: draftBase) } }
                        }
                    }
                    dividerLine()
                    settingRow("本机引擎状态", sub: app.localEngine.statusText) {
                        HStack(spacing: 8) {
                            BrandBadge(text: app.localEngine.isReady ? "运行中" : (app.health != nil ? "已就绪" : "未连接"),
                                       color: app.localEngine.isReady ? Theme.brandGreen : Theme.amber)
                            if let h = app.health {
                                BrandBadge(text: h.youtubeReachable ? "YouTube 可达" : "YouTube 直连不可达",
                                           color: h.youtubeReachable ? Theme.brandGreen : Theme.amber)
                            }
                        }
                    }
                    if app.engineMode == "local" {
                        dividerLine()
                        VStack(alignment: .leading, spacing: 10) {
                            Text("YouTube 网络代理（可选）").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textPrimary)
                            Text("B站链接国内直连无需代理；YouTube 链接需要本机可访问 YouTube。不填时自动读取 macOS 系统代理；也可手动填如 http://127.0.0.1:7890，或填 none 强制直连。")
                                .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 10) {
                                TextField("自动（系统代理） / http://127.0.0.1:7890 / none", text: $draftProxy)
                                    .textFieldStyle(.plain).font(.system(size: 12.5, design: .monospaced))
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.borderGray))
                                Button("应用并重启引擎") {
                                    proxyMsg = "正在重启本机引擎…"
                                    Task {
                                        let ok = await app.restartLocalEngineWithProxy(draftProxy)
                                        proxyMsg = ok ? "已应用并重启成功！当前 YouTube 状态：\(app.health?.youtubeReachable == true ? "可达" : "不可达（B站链接不受影响）")。" : "重启后未就绪：\(app.localEngine.errorMessage)"
                                    }
                                }.toyPrimary(fontSize: 12)
                                Button("使用系统代理") { draftProxy = ""; proxyMsg = "已切回自动系统代理"; Task { _ = await app.restartLocalEngineWithProxy("") } }
                                    .toyOutline(fontSize: 12)
                            }
                            if !proxyMsg.isEmpty {
                                Text(proxyMsg).font(.system(size: 12)).foregroundStyle(Theme.brandGreenDark)
                            }
                            Text("提示：内置了 yt-dlp 与单文件 deno 用于解 YouTube JS 挑战，其他 Mac 无需安装 Homebrew、Node 或 ffmpeg。常用本地代理端口如 Clash 默认 7890。")
                                .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                        }
                        .padding(16)
                        dividerLine()
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("AI 大模型配置（支持 Ollama 本机 / DeepSeek / OpenAI 兼容）").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                BrandBadge(text: app.health?.llm.configured == true ? "已启用：\(app.health?.llm.model ?? "")" : "未启用（回退本地规则）",
                                           color: app.health?.llm.configured == true ? Theme.brandGreen : .secondary)
                            }
                            Text("未配置大模型时「AI 深解」使用本地离线语法与音变规则秒出三板块；配置后升级为 LLM 深度解析（Ollama 本机免 Key，DeepSeek 使用 API Key）。Key 仅存本机私有配置（0600），不打印日志。")
                                .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                ForEach([("ollama", "Ollama 本机"), ("deepseek", "DeepSeek"), ("custom", "自定义")], id: \.0) { key, label in
                                    Button {
                                        llmPreset = key
                                        if key == "ollama" {
                                            draftLLMBase = "http://127.0.0.1:11434/v1"
                                            let chatModels = ollamaModels.filter { !$0.localizedCaseInsensitiveContains("mt") && !$0.localizedCaseInsensitiveContains("embed") }
                                            if draftLLMModel.isEmpty || !chatModels.contains(draftLLMModel) {
                                                draftLLMModel = chatModels.first ?? "qwen2.5:14b"
                                            }
                                        } else if key == "deepseek" {
                                            draftLLMBase = "https://api.deepseek.com/v1"
                                            if draftLLMModel.isEmpty || draftLLMModel.contains("qwen") { draftLLMModel = "deepseek-chat" }
                                        }
                                    } label: {
                                        Text(label).font(.system(size: 12, weight: .bold))
                                            .padding(.horizontal, 12).padding(.vertical, 6)
                                            .background(Capsule().fill(llmPreset == key ? Theme.brandGreen : Theme.raised))
                                            .foregroundStyle(llmPreset == key ? Color.white : Theme.textPrimary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                Spacer()
                            }
                            TextField("Base URL（Ollama: http://127.0.0.1:11434/v1，DeepSeek: https://api.deepseek.com/v1）", text: $draftLLMBase)
                                .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                            HStack(spacing: 10) {
                                SecureField(llmKeyMask.isEmpty ? "API Key（Ollama 可留空）" : "API Key 已保存 \(llmKeyMask)（留空不修改）", text: $draftLLMKey)
                                    .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                                if llmPreset == "ollama" && !ollamaModels.isEmpty {
                                    Menu {
                                        ForEach(ollamaModels, id: \.self) { m in
                                            Button(m) { draftLLMModel = m }
                                        }
                                    } label: {
                                        Label(draftLLMModel.isEmpty ? "选择模型" : draftLLMModel, systemImage: "chevron.down")
                                            .font(.system(size: 11.5, weight: .semibold))
                                    }
                                    .frame(width: 210)
                                } else {
                                    TextField("模型（如 deepseek-chat / qwen2.5:14b）", text: $draftLLMModel)
                                        .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced)).frame(width: 210)
                                }
                            }
                            if llmPreset == "ollama" && ollamaModels.isEmpty {
                                Text("尚未探测到 Ollama 已拉取的模型。请先在本机安装并启动 Ollama，执行 ollama pull qwen2.5:14b（以及中文字幕翻译模型）。")
                                    .font(.system(size: 11)).foregroundStyle(Theme.amber)
                            }
                            HStack(spacing: 10) {
                                Button("保存并应用") {
                                    Task {
                                        let keyToSend = draftLLMKey.contains("*") ? "" : draftLLMKey
                                        let ok = await app.applyLocalLLMConfig(llmBase: draftLLMBase, key: keyToSend, model: draftLLMModel)
                                        await refreshLLMState()
                                        llmMsg = ok ? "已保存并推送给本机引擎（当前：\(app.health?.llm.configured == true ? app.health?.llm.model ?? "已启用" : "未启用，回退本地规则")）" : "保存失败：本机引擎未运行"
                                    }
                                }.toyPrimary(fontSize: 12)
                                Button(llmTesting ? "测试中…" : "测试连接") {
                                    llmTesting = true
                                    llmMsg = "正在连接 \(draftLLMBase) 发送测试提示（本地模型冷启动可能需要 10–25 秒）…"
                                    Task {
                                        do {
                                            let keyToSend = draftLLMKey.contains("*") ? "" : draftLLMKey
                                            let r = try await APIClient.shared.testLLM(app.baseURL, llmBase: draftLLMBase, key: keyToSend, model: draftLLMModel)
                                            let snippet = r.text.replacingOccurrences(of: "\n", with: " ").prefix(90)
                                            llmMsg = r.ok ? "连接成功（\(r.ms) ms · \(r.model)）：\(snippet)" : "连接返回异常：\(snippet)"
                                        } catch {
                                            llmMsg = "连接失败：\(error.localizedDescription)"
                                        }
                                        llmTesting = false
                                    }
                                }.toyOutline(fontSize: 12).disabled(llmTesting || draftLLMBase.trimmingCharacters(in: .whitespaces).isEmpty)
                                Button("清空（用本地规则）") {
                                    draftLLMBase = ""; draftLLMKey = ""; draftLLMModel = "deepseek-chat"; llmKeyMask = ""
                                    Task { _ = await app.applyLocalLLMConfig(llmBase: "", key: "", model: "deepseek-chat"); await refreshLLMState(); llmMsg = "已清空，AI 解析使用本地离线规则" }
                                }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                                Spacer()
                            }
                            if !llmMsg.isEmpty { Text(llmMsg).font(.system(size: 11.5)).foregroundStyle(Theme.brandGreenDark).fixedSize(horizontal: false, vertical: true) }
                        }
                        .padding(16)
                        dividerLine()
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("腾讯云口语评测（SOE）跟读评分").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                BrandBadge(text: app.soeConfig.configured ? (app.soeUsable ? "服务器已配置 · 启动即用" : "服务器已配置 · 当前停用") : "服务器未配置",
                                           color: app.soeUsable ? Theme.brandGreen : Theme.amber)
                                Toggle("", isOn: Binding(
                                    get: { soeEnabled },
                                    set: { v in
                                        soeEnabled = v
                                        AppSettings.set(v, forKey: "shadow.soeEnabled")
                                        app.objectWillChange.send()
                                    }
                                )).labelsHidden().toggleStyle(.switch).tint(Theme.brandGreen)
                            }
                            Text("开启后，练习页每次跟读录音结束会自动上传本句 16kHz 录音到服务器代理的腾讯云 SOE-N 评测，返回总分与准确度/流利度/完整度、逐词红黄绿标记与漏读/错读诊断。密钥只保存在服务器端（0600 权限），客户端不再保存或填写 SecretId / SecretKey；启动软件即可直接使用。")
                                .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                BrandBadge(text: "服务端：\(APIClient.soeServiceBase)", color: Theme.primaryBlue)
                                if !app.soeConfig.appIdTail.isEmpty {
                                    BrandBadge(text: "AppID 尾号 \(app.soeConfig.appIdTail)", color: Theme.textSecondary)
                                }
                                if !app.soeConfig.engineType.isEmpty {
                                    BrandBadge(text: "引擎 \(app.soeConfig.engineType)", color: Theme.textSecondary)
                                }
                                Spacer()
                                Button("重新检测服务器配置") {
                                    Task {
                                        await app.refreshSOEConfig()
                                        soeMsg = app.soeConfig.configured ? "服务器端已配置，启动即可直接评分。" : "服务器端尚未配置 SOE 密钥，请联系管理员在服务器端保存。"
                                    }
                                }.toyOutline(fontSize: 12)
                            }
                            if !soeMsg.isEmpty { Text(soeMsg).font(.system(size: 11.5)).foregroundStyle(Theme.brandGreenDark).fixedSize(horizontal: false, vertical: true) }
                        }
                        .padding(16)
                        dividerLine()
                        settingRow("本机引擎诊断与日志", sub: "自定义导入的课程音频、字幕缓存与引擎日志都保存在这里（App 退出或崩溃时引擎进程会自动退出）。") {
                            HStack(spacing: 8) {
                                Button("打开数据目录") {
                                    NSWorkspace.shared.activateFileViewerSelecting([app.localEngine.dataDir])
                                }.toyOutline(fontSize: 12)
                                Button("查看日志") {
                                    let log = app.localEngine.dataDir.appendingPathComponent("engine.log")
                                    NSWorkspace.shared.open(log)
                                }.toyOutline(fontSize: 12)
                            }
                        }
                    }
                }

                settingGroup(title: "精讲与远程服务端（可选）", icon: "network") {
                    settingRow("精讲朗读语速", sub: "三卡精讲中英分段 TTS 的每分钟词数（130–205）。") {
                        HStack(spacing: 6) {
                            Button("慢") { app.prefs.lessonSpeechRate = max(130, app.prefs.lessonSpeechRate - 10); app.savePrefs() }.toyOutline(fontSize: 12)
                            Text("\(Int(app.prefs.lessonSpeechRate))").font(.system(size: 13, weight: .bold)).frame(width: 28)
                            Button("快") { app.prefs.lessonSpeechRate = min(205, app.prefs.lessonSpeechRate + 10); app.savePrefs() }.toyOutline(fontSize: 12)
                        }
                    }
                    dividerLine()
                    settingRow("AI 精讲状态", sub: "未配置 LLM 时使用本地词库模板生成三卡，绝不伪造整句译文。") {
                        BrandBadge(text: app.health?.llm.configured == true ? "LLM 已配置" : "本地模板模式", color: app.health?.llm.configured == true ? Theme.violet : Theme.brandGreen)
                    }
                    dividerLine()
                    VStack(alignment: .leading, spacing: 10) {
                        Text("远程服务端地址（仅「远程服务端」模式使用，主要供 Android 电视）").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textPrimary)
                        Text("Mac 本机独立模式下无需填写此项；若要使用远端服务器（如 152.136.109.23:8765），填好后点击下方「保存并切到远程」。").font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                        HStack(spacing: 10) {
                            TextField("http://152.136.109.23:8765", text: $draftBase)
                                .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
                                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.borderGray))
                            Button(saving ? "测试中…" : "保存并切到远程") { Task { await saveAndTest() } }.toyPrimary(fontSize: 12).disabled(saving)
                            Button("默认地址") { draftBase = AppDefaults.defaultBase; Task { await saveAndTest() } }.toyOutline(fontSize: 12)
                            Button("仅测试") { Task { await testOnly() } }.buttonStyle(.plain).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                        }
                        if !msg.isEmpty {
                            Text(msg).font(.system(size: 12)).foregroundStyle(app.health != nil ? Theme.brandGreenDark : Theme.red)
                        }
                        if let h = app.health {
                            HStack(spacing: 8) {
                                BrandBadge(text: "v\(h.version)", color: Theme.brandGreen)
                                BrandBadge(text: "语料 \(h.videosReady)/\(h.videosTotal)", color: Theme.brandGreen)
                                BrandBadge(text: "B站可播 \(h.audioPlayableCount)", color: Theme.primaryBlue)
                            }
                        }
                    }
                    .padding(16)
                }

                settingGroup(title: "跨端复习与本地视频云端同步（Mac ↔ 服务器 ↔ 电视端）", icon: "arrow.triangle.2.circlepath") {
                    settingRow("同步服务器地址", sub: "Mac 与电视需填写同一个服务端地址（默认公网云服）。同时用于 FSRS 复习同步和本地视频 MD5 讲解同步。") {
                        TextField("http://…:8765", text: Binding(get: { app.srsSyncBase }, set: { app.setSrsSyncBase($0) }))
                            .textFieldStyle(.roundedBorder).frame(width: 250)
                    }
                    dividerLine()
                    settingRow("本地视频生成完成后自动同步至服务器", sub: "视频字幕、中文字幕、逐句语法精讲与思维导图全部生成完成后，按文件 MD5 自动上传课程包到上方同步服务器；后续上传同 MD5 视频可直接秒拉讲解。") {
                        Toggle("", isOn: Binding(
                            get: { videoAutoSync },
                            set: { v in
                                videoAutoSync = v
                                VideoCloudSyncService.autoSyncEnabled = v
                            }
                        )).labelsHidden().toggleStyle(.switch).tint(Theme.brandGreen)
                    }
                    dividerLine()
                    settingRow("立即同步复习牌组", sub: app.lastSrsSyncStatus.isEmpty ? "当前牌组 \(app.srsDeck.size) 张卡片，已合并旧复习/短语/生词" : app.lastSrsSyncStatus) {
                        Button(app.srsSyncing ? "同步中…" : "立即同步") {
                            Task { await app.syncSrsWithServer() }
                        }.toyPrimary(fontSize: 12).disabled(app.srsSyncing)
                    }
                }

                settingGroup(title: "效率与创作工具", icon: "sparkles") {
                    settingRow("Prompt 自定义卡片库", sub: "把常用 AI 追问做成一键卡片，支持增删改、排序与试跑") {
                        Button("打开卡片库") { app.showPromptLibrarySheet = true }.toyOutline(fontSize: 12)
                    }
                    dividerLine()
                    settingRow("全库例句搜索", sub: "跨全部课程与导入材料检索英文例句，直接试听与跳原句跟读") {
                        Button("搜索例句") { app.showExampleSearchSheet = true }.toyOutline(fontSize: 12)
                    }
                    dividerLine()
                    settingRow("导入文件学习材料", sub: "TXT / MD / EPUB / SRT / 本地音视频 → 自动转跟读课") {
                        Button("导入材料") { app.showMaterialImportSheet = true }.toyOutline(fontSize: 12)
                    }
                    dividerLine()
                    settingRow("悬浮迷你播放器", sub: "跨桌面/全屏悬浮跟读小窗，也可在菜单栏「学习工具」随时开关") {
                        Button("开关悬浮小窗") { FloatingMiniPlayerController.shared.toggle(app: app) }.toyOutline(fontSize: 12)
                    }
                }

                settingGroup(title: "AI 故障排查（脱敏诊断报告）", icon: "stethoscope") {
                    settingRow("一键复制脱敏诊断报告", sub: "实测当前 LLM 连通性并生成诊断（只含是否携带 Key 的布尔值，绝不包含 Key 本身），方便发给我排障") {
                        Button("测试并复制") { Task { await copyDiagnosticsReport() } }.toyOutline(fontSize: 12)
                    }
                }

                settingGroup(title: "数据导出（UTF-8 BOM · Excel / Anki 直接导入）", icon: "square.and.arrow.up.fill") {
                    ForEach(Array(ExportDataKind.allCases.enumerated()), id: \.element.id) { idx, kind in
                        let count: Int = {
                            switch kind {
                            case .vocab: return app.vocab.size
                            case .phrases: return app.phraseBook.size
                            case .lessons: return app.lessonStore.count
                            }
                        }()
                        settingRow("\(kind.title)（\(count) 条）", sub: "8 列中文表头：英文、音标、释义、原句语境、补充说明、来源、时间点、类型。") {
                            HStack(spacing: 8) {
                                Button("CSV") {
                                    ExportHelper.saveWithPanel(rows: app.exportRows(for: kind), format: .csv, defaultName: "ShadowingTalk_\(kind.title)", app: app)
                                }.toyOutline(fontSize: 12).disabled(count == 0)
                                Button("TSV") {
                                    ExportHelper.saveWithPanel(rows: app.exportRows(for: kind), format: .tsv, defaultName: "ShadowingTalk_\(kind.title)", app: app)
                                }.toyOutline(fontSize: 12).disabled(count == 0)
                            }
                        }
                        if idx < ExportDataKind.allCases.count - 1 { dividerLine() }
                    }
                }

                settingGroup(title: "本地视频存储", icon: "film.stack") {
                    settingRow(
                        "上传视频存放目录",
                        sub: "默认存放在「图片 / ShadowingTalkVideo」（\(LocalVideoManager.defaultDirectoryURL.path)）。上传时复制副本到此目录，不删除原文件。"
                    ) {
                        HStack(spacing: 8) {
                            Button("更改目录…") { pickNewLocalVideoDirectory() }
                                .toyOutline(Theme.primaryBlueDark, fontSize: 12)
                                .disabled(migratingVideos)
                            Button("在 Finder 中显示") { openLocalVideoDirectoryInFinder() }
                                .toyOutline(fontSize: 12)
                            if !LocalVideoManager.isUsingDefaultDirectory {
                                Button("恢复默认") { requestSwitchLocalVideoDirectory(to: LocalVideoManager.defaultDirectoryURL) }
                                    .toyOutline(Theme.orangeDeep, fontSize: 12)
                                    .disabled(migratingVideos)
                            }
                        }
                    }
                    dividerLine()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "folder.fill").foregroundStyle(Theme.brandGreenDark)
                            Text(app.localVideoDirPath)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Theme.textPrimary)
                                .textSelection(.enabled)
                                .lineLimit(2)
                            Spacer()
                            BrandBadge(
                                text: "\(videoFolderStats.count) 个视频 · \(LocalVideoPolicy.formatByteSize(videoFolderStats.totalBytes))",
                                color: Theme.violet
                            )
                        }
                        if migratingVideos {
                            HStack(spacing: 10) {
                                ProgressView(value: migrationTotal > 0 ? Double(migrationCurrent) / Double(migrationTotal) : 0)
                                    .frame(maxWidth: 260)
                                Text(migrationProgressText)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Theme.primaryBlueDark)
                            }
                        }
                        if !videoDirMsg.isEmpty {
                            Text(videoDirMsg)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.brandGreenDark)
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    dividerLine()
                    settingRow("快速上传本地视频", sub: "支持拖拽 MP4 / MOV / M4V，自动生成字幕、中文字幕、逐句语法精讲与思维导图") {
                        Button("上传本地视频") { app.showLocalVideoUploadSheet = true }
                            .toyPrimary(Theme.brandGreen, fontSize: 12)
                    }
                }

                settingGroup(title: "麦克风与本地数据", icon: "mic.fill") {
                    settingRow("麦克风权限（跟读评分）", sub: micStatusText.isEmpty ? currentMicText() : micStatusText) {
                        HStack(spacing: 8) {
                            Button("请求权限") {
                                Task {
                                    let ok = await MicRecorder.requestMicPermission()
                                    micStatusText = ok ? "麦克风已授权 ✓ 可以开始跟读录音了。" : currentMicText()
                                }
                            }.toyOutline(Theme.brandGreenDark, fontSize: 12)
                            Button("系统设置") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                                    NSWorkspace.shared.open(url)
                                }
                            }.toyOutline(fontSize: 12)
                        }
                    }
                    dividerLine()
                    settingRow("本机学习数据与缓存", sub: "数据保存在 ~/Library/Application Support/ParrotShadowing（品牌升级兼容沿用原目录，进度/收藏/SOE 配置完整保留）；卸载 App 不会自动删除。") {
                        HStack(spacing: 8) {
                            Button("清音频缓存") {
                                Task { _ = await AudioCacheManager.shared.clearCache(); app.showToast("已清理音频缓存") }
                            }.toyOutline(fontSize: 12)
                            Button("重置数据…", role: .destructive) { confirmReset = true }
                                .toyOutline(Theme.red, fontSize: 12)
                        }
                    }
                }

                settingGroup(title: "键盘快捷键（练习页生效）", icon: "keyboard") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                        shortcutRow("空格 Space", "播放暂停 / 主控下一步")
                        shortcutRow("S", "跟读录音并评分")
                        shortcutRow("R", "重听当前句 / 区间")
                        shortcutRow("← / →", "上一句 / 下一句")
                        shortcutRow("C / G", "开关字幕 / 循环词下释义")
                        shortcutRow("A", "开启或退出 AB 循环")
                        shortcutRow("[ / ]", "以播放头设 A / B 点")
                        shortcutRow("P", "生成当前句三卡精讲")
                        shortcutRow("L", "单句循环 / 遍数设置")
                        shortcutRow(", / .", "自由精听 ±3 秒微调")
                    }
                    .padding(16)
                }

                HStack(spacing: 12) {
                    BrandLogoView(size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("ShadowingTalk v1.7.0").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.heading)
                        Text("本机独立引擎 · 100LS 原书五阶段 / 七步跟读互斥双模式 · AI 深解 · 腾讯云 SOE 评分")
                            .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.stroke, lineWidth: 1))
                .padding(.top, 6)
            }
            .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 30)
        }
        .onAppear {
            draftBase = AppSettings.string("shadow.serverBase", default: AppDefaults.defaultBase)
            if app.engineMode != "local" { draftBase = app.baseURL }
            draftProxy = AppSettings.string("shadow.localProxy")
            draftLLMBase = AppSettings.string("shadow.llmBase")
            draftLLMKey = AppSettings.string("shadow.llmKey")
            draftLLMModel = AppSettings.string("shadow.llmModel")
            soeAppId = app.soeConfig.appId
            soeEnabled = AppSettings.bool("shadow.soeEnabled", default: true)
            micStatusText = currentMicText()
            refreshVideoFolderStats()
            speechModels.refresh()
            neuralVoice = NeuralVoicePreferences.preferred
            accessibilityTrusted = AccessibilityPermission.isTrusted
            screenRecordingGranted = ScreenCapturePermission.isGranted
            doubleClickLookup = SelectionPreferences.doubleClickLookupEnabled
            clipboardFallback = SelectionPreferences.clipboardFallbackEnabled
            languageToolEnabled = SelectionPreferences.languageToolEnabled
            Task { await refreshLLMState() }
            Task { await app.refreshAccountSession() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityTrusted = AccessibilityPermission.isTrusted
            screenRecordingGranted = ScreenCapturePermission.isGranted
        }
        .confirmationDialog(
            "更改本地视频存储目录",
            isPresented: $showDirChangeDialog,
            titleVisibility: .visible
        ) {
            if let target = pendingNewVideoDir {
                let existingLocal = existingLocalVideoCourses()
                let totalBytes = existingLocal.reduce(Int64(0)) { acc, c in
                    let sz = ((try? FileManager.default.attributesOfItem(atPath: c.localVideoPath)[.size]) as? NSNumber)?.int64Value ?? c.fileSizeBytes
                    return acc + sz
                }
                Button("迁移已有 \(existingLocal.count) 个视频到新目录（共 \(LocalVideoPolicy.formatByteSize(totalBytes))）") {
                    Task { await switchVideoDirectory(to: target, migrateExisting: true) }
                }
                Button("仅对新上传视频生效（保留旧位置）") {
                    Task { await switchVideoDirectory(to: target, migrateExisting: false) }
                }
            }
            Button("取消", role: .cancel) { pendingNewVideoDir = nil }
        } message: {
            if let target = pendingNewVideoDir {
                Text("目标目录：\(target.path)\n\n选择「迁移」会先原子复制到新目录并校验大小，更新课程路径后再清理旧副本；单文件失败会自动保留原文件。")
            }
        }
        .confirmationDialog("从云端恢复学习进度？", isPresented: $confirmAccountRestore, titleVisibility: .visible) {
            Button("覆盖本机并恢复", role: .destructive) {
                Task {
                    if let err = await app.accountRestoreFromCloud() {
                        accountMsg = err
                        app.showToast(err)
                    } else {
                        accountMsg = ""
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将用云端最新快照覆盖本机进度、生词、短语、复习卡、100LS、精讲与评分记录。建议先点「立即同步」备份本机。")
        }
        .confirmationDialog("移除本地语音模型？", isPresented: $confirmRemoveSpeechModel, titleVisibility: .visible) {
            Button("移除模型", role: .destructive) { speechModels.uninstall() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅删除已下载的 Kokoro 语音模型（\(speechModels.directory.path)），学习记录与其他设置不受影响；移除后英文朗读将回退系统语音。")
        }
        .confirmationDialog("确定重置全部学习进度、短语、精讲与词库？此操作不可撤销。", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("确认重置", role: .destructive) {
                app.progress = ProgressStore()
                app.vocab.restore(from: Data("{}".utf8))
                app.review.clear()
                app.phraseBook.restore(from: Data("{\"order\":[],\"items\":{}}".utf8))
                app.lessonStore.restore(from: Data("[]".utf8))
                app.attemptLog.restore(from: Data("[]".utf8))
                app.growthLedger = GrowthLedger()
                app.saveStudyNow()
                app.objectWillChange.send()
                app.showToast("已重置全部本地学习数据")
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var prefSubModeTitle: String { app.prefs.defaultSubtitleMode.title }

    private var prefPauseWord: Binding<Bool> {
        Binding<Bool>(get: { self.app.prefs.pauseOnWordLookup },
                      set: { self.app.prefs.pauseOnWordLookup = $0; self.app.savePrefs() })
    }

    private var prefReaderGloss: Binding<Bool> {
        Binding<Bool>(get: { self.app.prefs.readerShowGloss },
                      set: { self.app.prefs.readerShowGloss = $0; self.app.savePrefs() })
    }

    @ViewBuilder
    private var accountSyncGroup: some View {
        settingGroup(title: "账号与云同步", icon: "person.crop.circle.fill") {
            if let user = app.accountUser {
                settingRow("当前账号", sub: "\(user.username) · \(user.email)\n学习进度会自动同步到云端；后续 iOS 使用同一账号登录即可继续学习。") {
                    BrandBadge(text: "已登录", color: Theme.brandGreen)
                }
                dividerLine()
                settingRow("云同步状态", sub: app.accountLastSyncStatus.isEmpty ? "尚未同步" : app.accountLastSyncStatus) {
                    Button(app.accountSyncing ? "同步中…" : "立即同步") {
                        Task { await app.accountSyncNow(showToast: true) }
                    }
                    .toyPrimary(Theme.brandGreen, fontSize: 12)
                    .disabled(app.accountSyncing)
                }
                dividerLine()
                settingRow("从云端恢复", sub: "用云端最新进度覆盖本机（换机 / 重装后恢复）；建议先点「立即同步」备份本机。") {
                    Button("从云端恢复") { confirmAccountRestore = true }
                        .toyOutline(Theme.primaryBlueDark, fontSize: 12)
                }
                dividerLine()
                settingRow("退出登录", sub: "退出后本机学习进度保留，但不再自动同步到云端。") {
                    Button("退出登录") {
                        Task {
                            await app.accountLogout()
                            accountMsg = ""
                        }
                    }
                    .toyOutline(Theme.red, fontSize: 12)
                }
            } else {
                settingRow("登录 / 注册", sub: "登录后自动把 Mac 学习进度（学习进度、生词、短语、复习卡、100LS、精讲、评分记录）同步到云端；后续 iOS 登录同一账号即可同步。") {
                    Picker("", selection: $accountAuthMode) {
                        Text("登录").tag(false)
                        Text("注册").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 130)
                }
                dividerLine()
                VStack(alignment: .leading, spacing: 10) {
                    TextField("邮箱", text: $accountEmail)
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                    if accountAuthMode {
                        TextField("用户名（可选）", text: $accountUsername)
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                    }
                    SecureField("密码（至少 6 位）", text: $accountPassword)
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                    HStack(spacing: 10) {
                        Button(accountBusy ? "处理中…" : (accountAuthMode ? "注册并登录" : "登录")) {
                            submitAccountForm()
                        }
                        .toyPrimary(Theme.brandGreen, fontSize: 12)
                        .disabled(accountBusy || accountEmail.trimmingCharacters(in: .whitespaces).isEmpty || accountPassword.isEmpty)
                        if !accountMsg.isEmpty {
                            Text(accountMsg).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
            }
        }
    }

    private func submitAccountForm() {
        guard !accountBusy else { return }
        let email = accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        if email.isEmpty || accountPassword.isEmpty { accountMsg = "请输入邮箱和密码"; return }
        if accountAuthMode && accountPassword.count < 6 { accountMsg = "密码至少 6 位"; return }
        accountBusy = true
        accountMsg = ""
        let register = accountAuthMode
        let name = accountUsername
        let password = accountPassword
        Task {
            let err: String?
            if register {
                err = await app.accountRegister(email: email, password: password, username: name)
            } else {
                err = await app.accountLogin(email: email, password: password)
            }
            accountBusy = false
            if let err {
                accountMsg = err
            } else {
                accountMsg = ""
                accountPassword = ""
                app.showToast(register ? "注册成功，已登录并开始云同步" : "登录成功，已开始云同步")
            }
        }
    }

    private func settingGroup<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                .padding(.leading, 4)
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.borderGray, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.04), radius: 12, y: 5)
        }
    }

    private func settingRow<T: View>(_ title: String, sub: String, @ViewBuilder trailing: () -> T) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.textPrimary)
                Text(sub).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private func dividerLine() -> some View {
        Divider().padding(.leading, 20)
    }

    private func pillMenu<Content: View>(value: String, @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 8) {
                Text(value).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.textPrimary)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 11).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.borderGray, lineWidth: 1.2))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private func currentMicText() -> String {
        switch MicRecorder.micPermissionStatus {
        case .authorized: return "当前状态：已授权，可以直接录音跟读评分。"
        case .denied, .restricted: return "当前状态：已被拒绝或受限，请点击右侧打开系统设置开启。"
        default: return "当前状态：尚未询问权限，第一次点「跟读评分」时系统会弹授权框。"
        }
    }

    private func shortcutRow(_ key: String, _ desc: String) -> some View {
        HStack(spacing: 8) {
            Text(key).font(.system(size: 11, design: .rounded).weight(.heavy)).foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.softGray))
            Text(desc).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
        }
    }

    private func saveAndTest() async {
        saving = true
        msg = ""
        let b = APIClient.shared.normalizeBase(draftBase)
        draftBase = b
        if app.engineMode != "remote" {
            await app.setEngineMode("remote", remoteBase: b)
        } else {
            app.baseURL = b
            AppSettings.set(b, forKey: "shadow.serverBase")
            app.catalog = []
            app.courseCache = [:]
            await app.refreshHealthAndCatalog(base: b)
        }
        msg = app.health != nil
            ? "连接成功！服务地址已保存为 \(b)。"
            : (app.catalogError.map { "已保存地址，但连接失败：\($0)" } ?? "连接失败，请检查服务器地址或网络。")
        saving = false
    }

    private func refreshLLMState() async {
        // SOE 配置来自云服务器，独立于本机/远程引擎模式，启动即可直接使用
        if let soe = try? await APIClient.shared.fetchSOEConfig(app.baseURL) {
            app.soeConfig = soe
            if !soe.appId.isEmpty { soeAppId = soe.appId }
        }
        guard app.engineMode == "local", !app.baseURL.isEmpty else { return }
        if let caps = try? await APIClient.shared.fetchCapabilities(app.baseURL) {
            ollamaModels = caps.ollamaModels
            if let st = caps.llm {
                applyServerLLMStatus(st)
                return
            }
        }
        if let st = try? await APIClient.shared.fetchLLMStatus(app.baseURL) {
            applyServerLLMStatus(st)
        }
    }

    private func applyServerLLMStatus(_ st: LLMStatusInfo) {
        llmKeyMask = st.keyMask
        let savedBase = AppSettings.string("shadow.llmBase")
        if !st.base.isEmpty && (savedBase.isEmpty || st.base == draftLLMBase || draftLLMBase.isEmpty) {
            draftLLMBase = st.base
            if !st.model.isEmpty { draftLLMModel = st.model }
        }
        if draftLLMBase.contains("deepseek.com") { llmPreset = "deepseek" }
        else if draftLLMBase.contains("11434") || st.isLocal { llmPreset = "ollama" }
        else if !draftLLMBase.isEmpty { llmPreset = "custom" }
        if draftLLMModel.isEmpty { draftLLMModel = llmPreset == "deepseek" ? "deepseek-chat" : "qwen2.5:14b" }
    }

    private func testOnly() async {
        do {
            let h = try await APIClient.shared.health(draftBase)
            msg = "连接成功：v\(h.version)，语料 \(h.videosReady) 门，可播 \(h.audioPlayableCount) 门。（尚未修改当前生效地址）"
        } catch {
            msg = "测试失败：\(error.localizedDescription)"
        }
    }
}

extension SettingsView {
    func copyDiagnosticsReport() async {
        let base = app.engineMode == "local" && !app.localEngine.baseURL.isEmpty ? app.localEngine.baseURL : app.baseURL
        let status = try? await APIClient.shared.fetchLLMStatus(base)
        let ver = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.0.0"
        var httpStatus: Int? = 200
        var latencyMs: Int? = nil
        var errMsg = ""
        do {
            let r = try await APIClient.shared.testLLM(base, llmBase: "", key: "", model: "")
            latencyMs = r.ms
            httpStatus = r.ok ? 200 : 502
        } catch {
            httpStatus = (error as? APIError).map { e -> Int? in
                if case .http(let c, _) = e { return c }
                return nil
            } ?? nil
            errMsg = error.localizedDescription
        }
        let report = AIDiagnosticsReport.build(
            appVersion: ver,
            osDescription: ProcessInfo.processInfo.operatingSystemVersionString,
            endpoint: status?.base ?? "（未读取到 endpoint）",
            model: status?.model ?? "（未读取到 model）",
            hasKey: status?.hasKey ?? false,
            httpStatus: httpStatus,
            latencyMs: latencyMs,
            requestID: nil,
            errorMessage: errMsg,
            networkReachable: nil,
            engineMode: app.engineMode,
            redactSecrets: [soeSecretId, soeSecretKey].filter { !$0.isEmpty })
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        app.showToast("脱敏诊断报告已复制到剪贴板（不含任何 Key），可直接粘贴发送")
    }

    func refreshVideoFolderStats() {
        let dir = LocalVideoManager.currentDirectoryURL
        app.localVideoDirPath = dir.path
        videoFolderStats = LocalVideoManager.folderStats(at: dir)
    }

    func existingLocalVideoCourses() -> [Video] {
        let fm = FileManager.default
        return app.catalog.filter { $0.isLocalVideo && !$0.localVideoPath.isEmpty && fm.fileExists(atPath: $0.localVideoPath) }
    }

    func openLocalVideoDirectoryInFinder() {
        let dir = LocalVideoManager.currentDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func pickNewLocalVideoDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = LocalVideoManager.currentDirectoryURL.deletingLastPathComponent()
        panel.message = "选择新的本地视频存放目录"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        requestSwitchLocalVideoDirectory(to: url)
    }

    func requestSwitchLocalVideoDirectory(to target: URL) {
        let stdTarget = target.standardizedFileURL
        let stdCurrent = LocalVideoManager.currentDirectoryURL.standardizedFileURL
        guard stdTarget.path != stdCurrent.path else {
            videoDirMsg = "目标目录与当前目录一致，无需更改。"
            return
        }
        do {
            try LocalVideoManager.ensureDirectoryWritable(stdTarget)
        } catch {
            videoDirMsg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return
        }
        let existing = existingLocalVideoCourses().filter {
            URL(fileURLWithPath: $0.localVideoPath).deletingLastPathComponent().standardizedFileURL.path != stdTarget.path
        }
        if existing.isEmpty {
            Task { await switchVideoDirectory(to: stdTarget, migrateExisting: false) }
        } else {
            pendingNewVideoDir = stdTarget
            showDirChangeDialog = true
        }
    }

    func switchVideoDirectory(to target: URL, migrateExisting: Bool) async {
        pendingNewVideoDir = nil
        videoDirMsg = ""
        if !migrateExisting {
            LocalVideoManager.saveDirectoryPath(target)
            await app.syncLocalVideoDirToEngine()
            refreshVideoFolderStats()
            videoDirMsg = "已切换存储目录至 \(target.path)（仅对新上传视频生效，已有视频保留原路径）"
            app.showToast("本地视频目录已更新")
            return
        }

        migratingVideos = true
        migrationCurrent = 0
        migrationTotal = 0
        migrationProgressText = "正在校验磁盘空间并准备迁移…"
        defer { migratingVideos = false }

        do {
            let report = try await LocalVideoManager.migrateVideos(courses: app.catalog, to: target) { cur, total, text in
                Task { @MainActor in
                    self.migrationCurrent = cur
                    self.migrationTotal = total
                    self.migrationProgressText = text
                }
            }
            let base = app.localEngine.baseURL.isEmpty ? app.baseURL : app.localEngine.baseURL
            var updatedCount = 0
            var updateFailures: [(String, String)] = report.failures
            for item in report.migrated {
                do {
                    try await APIClient.shared.updateLocalVideoPath(base, videoId: item.vid, videoPath: item.newPath)
                    // 仅在引擎元数据确认更新成功后才删除旧副本，确保零数据丢失
                    if FileManager.default.fileExists(atPath: item.newPath) && item.oldPath != item.newPath {
                        try? FileManager.default.removeItem(atPath: item.oldPath)
                    }
                    updatedCount += 1
                } catch {
                    // 回滚新副本，保留旧文件
                    try? FileManager.default.removeItem(atPath: item.newPath)
                    updateFailures.append((item.title, "更新路径失败：\(error.localizedDescription)"))
                }
            }

            LocalVideoManager.saveDirectoryPath(target)
            await app.syncLocalVideoDirToEngine()
            app.courseCache = [:]
            await app.refreshHealthAndCatalog()
            refreshVideoFolderStats()

            if updateFailures.isEmpty {
                videoDirMsg = "已切换目录并成功迁移 \(updatedCount) 个视频至 \(target.path)"
                app.showToast("已迁移 \(updatedCount) 个视频到新目录 ✓")
            } else {
                let failNames = updateFailures.prefix(3).map { "\($0.0)（\($0.1)）" }.joined(separator: "；")
                videoDirMsg = "已迁移 \(updatedCount) 个视频，\(updateFailures.count) 个保留原位置：\(failNames)"
                app.showToast("部分视频迁移未完成，原文件已安全保留")
            }
        } catch {
            videoDirMsg = "迁移中止（原文件未受影响）：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            app.showToast("目录迁移失败，原文件完好")
        }
    }
}
