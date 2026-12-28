import SwiftUI
import AppKit
import AVFoundation
import ShadowCore

private struct LookupTarget: Identifiable {
    let id = UUID()
    let word: String
}

struct VocabView: View {
    @EnvironmentObject var app: AppState
    @StateObject private var speaker = SpeechSpeaker()
    @State private var mode = 0
    @State private var query = ""
    @State private var target: LookupTarget? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Text("生词与内置词库").font(.system(size: 26, weight: .bold))
                HStack(spacing: 14) {
                    Picker("模式", selection: $mode) {
                        Text("我的生词本（\(app.vocab.size)）").tag(0)
                        Text("内置词根词库（\(app.deck.entries)）").tag(1)
                    }.pickerStyle(.segmented).frame(width: 340)
                        HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索单词、音标或中文释义…", text: $query).textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))
                    Menu {
                        Button("导出 CSV") {
                            ExportHelper.saveWithPanel(rows: app.exportRows(for: .vocab), format: .csv, defaultName: "鹦鹉跟读_生词本", app: app)
                        }
                        Button("导出 TSV") {
                            ExportHelper.saveWithPanel(rows: app.exportRows(for: .vocab), format: .tsv, defaultName: "鹦鹉跟读_生词本", app: app)
                        }
                    } label: { Label("导出", systemImage: "square.and.arrow.up") }.menuStyle(.borderedButton).fixedSize()
                }
            }.padding(.horizontal, 26).padding(.top, 22)

            if mode == 0 {
                myVocabList
            } else {
                deckList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $target) { t in
            WordCardSheet(raw: t.word)
        }
    }

    @ViewBuilder private var myVocabList: some View {
        let entries = app.vocab.items.values.sorted { $0.addedTs > $1.addedTs }.filter { v in
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            if q.isEmpty { return true }
            let zh = app.deck.words[v.word]?.zh ?? ""
            return v.word.lowercased().contains(q) || zh.lowercased().contains(q)
        }
        if entries.isEmpty {
            EmptyStateView(icon: "text.book.closed", title: query.isEmpty ? "生词本还没有单词" : "没有匹配的生词",
                           subtitle: "在跟读句子中点击任意单词，打开词卡后点「加入生词本」即可收藏",
                           primaryTitle: "去跟读练一句", primaryAction: { app.selection = .practice })
        } else {
            List(entries, id: \.word) { v in
                let e = app.deck.words[v.word]
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(v.word).font(.title3.weight(.semibold))
                            if let p = e?.p, !p.isEmpty { Text("/\(p)/").font(.callout).foregroundStyle(.secondary) }
                            BrandBadge(text: VocabBook.dueLabel(v.st), color: Theme.orange)
                        }
                        Text(e.flatMap { $0.zh.isEmpty ? nil : WordResolver.zhShort($0) } ?? "词库未收录详细释义").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        Text("加入标签：\(v.at)").font(.caption2).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button("发音") { speaker.speak(v.word) }.buttonStyle(.bordered).controlSize(.small)
                    if v.st < 5 {
                        Button("熟记升档") { app.vocab.advance(v.word); app.notifyStudyChange() }.buttonStyle(.bordered).controlSize(.small)
                    }
                    Button("词卡详情") { target = LookupTarget(word: v.word) }.buttonStyle(.bordered).controlSize(.small)
                    Button { app.vocab.remove(v.word); app.notifyStudyChange() } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }.listStyle(.inset)
        }
    }

    @ViewBuilder private var deckList: some View {
        let allKeys = app.deck.words.keys.sorted()
        let filtered = allKeys.filter { k in
            let q = query.trimmingCharacters(in: .whitespaces).lowercased()
            if q.isEmpty { return true }
            let e = app.deck.words[k]
            return k.contains(q) || (e?.zh.lowercased().contains(q) ?? false) || (e?.p.contains(q) ?? false)
        }
        let shown = Array(filtered.prefix(160))
        VStack(alignment: .leading, spacing: 8) {
            if filtered.count > 160 {
                Text("共匹配 \(filtered.count) 条，仅显示前 160 条；请输入关键词精确查找。").font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 28)
            }
            List(shown, id: \.self) { k in
                let e = app.deck.words[k]
                let inV = app.vocab.contains(k)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(k).font(.body.weight(.semibold))
                            if let p = e?.p, !p.isEmpty { Text("/\(p)/").font(.callout).foregroundStyle(.secondary) }
                            if let ps = e?.ps, !ps.isEmpty { BrandBadge(text: ps, color: Theme.teal) }
                            if let r = e?.r, !r.isEmpty { BrandBadge(text: "词根 ×\(r.count)", color: Theme.violet) }
                            if e?.fx == true { BrandBadge(text: "功能词·注意弱读", color: Theme.amber) }
                        }
                        Text(e.flatMap { $0.zh.isEmpty ? nil : WordResolver.zhShort($0) } ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button("发音") { speaker.speak(k) }.buttonStyle(.bordered).controlSize(.small)
                    Button(inV ? "移出生词本" : "收藏生词") {
                        _ = app.toggleVocab(wordKey: k, atLabel: "今天")
                    }.buttonStyle(.bordered).tint(inV ? Theme.teal : nil).controlSize(.small)
                    Button("详情") { target = LookupTarget(word: k) }.buttonStyle(.bordered).controlSize(.small)
                }.padding(.vertical, 4)
            }.listStyle(.inset)
        }
    }
}

struct StatsView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("学习成长").font(.system(size: 26, weight: .bold))

                growthHeroCard
                levelLadderCard
                achievementCard

                let mins = app.progress.weekMinutes()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                    kpi("今日专注", "\(app.progress.todayMinutes()) 分钟", Theme.orange)
                    kpi("近 7 天专注", "\(mins.reduce(0, +)) 分钟", Theme.teal)
                    kpi("连续学习", "\(app.progress.streak()) 天", Theme.violet)
                    kpi("累计专注", String(format: "%.1f 小时", Double(app.progress.totalFocusSec) / 3600.0), Theme.amber)
                }

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Text("近 7 天专注时长（分钟）").font(.headline)
                            Spacer()
                            Text("每日目标 \(ProgressStore.dayTargetMin) 分钟").font(.caption).foregroundStyle(.secondary)
                        }
                        GeometryReader { geo in
                            let maxV = max(Double(ProgressStore.dayTargetMin), Double(mins.max() ?? 1)) * 1.15
                            HStack(alignment: .bottom, spacing: 22) {
                                ForEach(0..<7, id: \.self) { i in
                                    VStack(spacing: 6) {
                                        Text(mins[i] > 0 ? "\(mins[i])" : "")
                                            .font(.caption).foregroundStyle(.secondary)
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(i == 6 ? Theme.orange : Theme.teal.opacity(0.8))
                                            .frame(height: max(4, CGFloat(mins[i]) / maxV * (geo.size.height - 32)))
                                        Text(dayLabel(i)).font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity)
                                }
                            }
                        }.frame(height: 170)
                    }
                }

                HStack(spacing: 14) {
                    kpi("已完成小节", "\(app.progress.totalDoneSections) 节", Theme.teal)
                    kpi("累计录音评分", "\(app.progress.scores.count) 次", Theme.orange)
                    kpi("平均评分", avgScoreText, Theme.violet)
                    kpi("生词本 / 复习队列", "\(app.vocab.size) / \(app.review.size)", Theme.amber)
                }

                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("最近跟读评分（本地节奏模型）").font(.headline)
                        if app.progress.scores.isEmpty {
                            Text("还没有跟读评分记录。在第 7 步点击「跟读评分」并朗读后会记录在这里。")
                                .font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
                        } else {
                            ForEach(Array(app.progress.scores.prefix(20).enumerated()), id: \.offset) { _, r in
                                HStack(spacing: 12) {
                                    BrandBadge(text: r.grade, color: Theme.scoreColor(r.total))
                                    Text(r.grade != "未检测到人声" ? "\(r.total)" : "未计分").font(.title3.weight(.bold)).frame(width: 52, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.sentence).font(.callout).lineLimit(1)
                                        Text("\(r.date) · 节奏 \(r.rhythm) · 完整 \(r.complete) · 流利 \(r.fluency) · 音量 \(r.volume) · 起音 \(r.onset)")
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }.padding(.vertical, 3)
                            }
                        }
                    }
                }
            }
            .padding(26)
        }
    }

    @ViewBuilder private var growthHeroCard: some View {
        let g = app.growth
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: g.profile.hexA), Color(hex: g.profile.hexB)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 16) {
                    ZStack {
                        Circle().fill(Color.white.opacity(0.18)).frame(width: 72, height: 72)
                        Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 2).frame(width: 72, height: 72)
                        Text("Lv.\(g.level)").font(.title2.weight(.heavy)).foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(g.profile.title).font(.title.weight(.bold)).foregroundStyle(.white)
                        Text("\(g.profile.englishTitle) · \(g.profile.ability)").font(.callout).foregroundStyle(Color.white.opacity(0.85))
                        HStack(spacing: 10) {
                            BrandBadge(text: "累计 \(g.totalXP) XP", color: Theme.amber, onDark: true)
                            BrandBadge(text: "今日 +\(g.todayXP) XP", color: Theme.orange, onDark: true)
                            BrandBadge(text: g.todayCheckedIn ? "今日已打卡（学习即打卡）" : "今日学习即可打卡 +5 XP", color: Theme.teal, onDark: true)
                        }
                    }
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(g.level == 10 ? "已达到最高等级" : "Lv.\(g.level) 升级进度：\(g.currentLevelXP) / \(g.nextLevelXP) XP")
                            .font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.92))
                        Spacer()
                        Text(g.level == 10 ? "MAX" : "还差 \(g.remainingXP) XP 升级")
                            .font(.caption).foregroundStyle(.white.opacity(0.85))
                    }
                    ProgressView(value: g.levelProgress).tint(Theme.orange)
                }

                HStack(spacing: 18) {
                    miniStat("累计专注", "\(g.totalMinutes) 分钟")
                    miniStat("练过句子", "\(g.practicedSentences) 句")
                    miniStat("收藏短语", "\(g.phraseCount) 条")
                    miniStat("完成小节", "\(g.doneSections) 节")
                    miniStat("缓存精讲", "\(g.lessonCount) 组")
                }
            }
            .padding(22)
        }
    }

    private func miniStat(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.caption2).foregroundStyle(.white.opacity(0.78))
            Text(v).font(.callout.weight(.semibold)).foregroundStyle(.white)
        }
    }

    @ViewBuilder private var levelLadderCard: some View {
        let g = app.growth
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("十级成长路线", systemImage: "map.fill").font(.headline)
                    Spacer()
                    Text("升级所需经验：120 XP 起，每级递增 60 XP").font(.caption).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                    ForEach(GrowthSummary.profiles, id: \.level) { p in
                        let reached = p.level <= g.level
                        let current = p.level == g.level
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Lv.\(p.level)").font(.caption.weight(.bold))
                                Spacer()
                                if reached {
                                    Image(systemName: current ? "person.crop.circle.fill.badge.checkmark" : "checkmark.seal.fill")
                                        .font(.caption).foregroundStyle(current ? Theme.orangeDeep : Color(hex: 0x0E8576))
                                }
                            }
                            Text(p.title).font(.callout.weight(.semibold))
                            Text(p.englishTitle).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(reached ? Color.primary : Color.secondary)
                        .background(RoundedRectangle(cornerRadius: 9).fill(current ? Theme.orange.opacity(0.14) : (reached ? Theme.teal.opacity(0.08) : Color.primary.opacity(0.04))))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(current ? Theme.orange : Color.clear, lineWidth: 1.2))
                    }
                }
            }
        }
    }

    @ViewBuilder private var achievementCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 12) {
                Label("成就徽章（\(app.growth.achievements.filter { $0.unlocked }.count) / \(app.growth.achievements.count) 已解锁）", systemImage: "rosette")
                    .font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    ForEach(app.growth.achievements) { a in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: a.icon).font(.title3)
                                    .foregroundStyle(a.unlocked ? Theme.orange : Color.secondary)
                                Text(a.title).font(.callout.weight(.semibold))
                                Spacer()
                                if a.unlocked { BrandBadge(text: "已达成", color: Theme.teal) }
                            }
                            Text(a.detail).font(.caption).foregroundStyle(.secondary)
                            HStack {
                                ProgressView(value: Double(a.progress), total: Double(max(1, a.target))).tint(a.unlocked ? Theme.teal : Theme.orange)
                                Text("\(a.progress)/\(a.target)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(a.unlocked ? Theme.orange.opacity(0.06) : Color.primary.opacity(0.03)))
                    }
                }
            }
        }
    }

    private var avgScoreText: String {
        let valid = app.progress.scores.filter { $0.grade != "未检测到人声" }
        guard !valid.isEmpty else { return "—" }
        return String(format: "%.1f 分", Double(valid.map(\.total).reduce(0, +)) / Double(valid.count))
    }

    private func dayLabel(_ i: Int) -> String {
        let cal = Calendar.current
        let d = cal.date(byAdding: .day, value: -(6 - i), to: Date()) ?? Date()
        if i == 6 { return "今天" }
        let f = DateFormatter(); f.dateFormat = "M/d"
        return f.string(from: d)
    }

    private func kpi(_ title: String, _ value: String, _ color: Color) -> some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.title2.weight(.bold)).foregroundStyle(color)
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var app: AppState
    @State private var draftBase = ""
    @State private var saving = false
    @State private var msg = ""
    @State private var micStatusText = ""
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("设置与诊断").font(.system(size: 26, weight: .bold))

                // 服务地址
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("在线数据与音频服务地址", systemImage: "network").font(.headline)
                        Text("Mac 版无需局域网配对或数据线：默认直接连接已部署在云端的 shadowing-online 服务；也可改成你自己的服务器 IP/域名。")
                            .font(.callout).foregroundStyle(.secondary)
                        TextField("http://152.136.109.23:8765", text: $draftBase)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                        HStack(spacing: 12) {
                            Button(saving ? "正在保存并测试…" : "保存并校验连接") {
                                Task { await saveAndTest() }
                            }.buttonStyle(.borderedProminent).tint(Theme.orange).disabled(saving)

                            Button("恢复默认云端地址") {
                                draftBase = AppDefaults.defaultBase
                                Task { await saveAndTest() }
                            }.buttonStyle(.bordered)

                            Button("仅测试连接") {
                                Task { await testOnly() }
                            }.buttonStyle(.link)
                        }
                        if !msg.isEmpty {
                            Text(msg).font(.callout).foregroundStyle(app.health != nil ? Theme.teal : Theme.red).textSelection(.enabled)
                        }
                        if let h = app.health {
                            Divider()
                            HStack(spacing: 12) {
                                BrandBadge(text: "服务版本 v\(h.version)", color: Theme.teal)
                                BrandBadge(text: "语料就绪 \(h.videosReady)/\(h.videosTotal)", color: Theme.teal)
                                BrandBadge(text: "B站映射 \(h.biliMapped) 门 · 可播 \(h.audioPlayableCount) 门", color: Theme.orange)
                                BrandBadge(text: h.youtubeReachable ? "服务器可连 YouTube" : "服务器 YouTube 不可达（B站源优先）", color: .secondary)
                                BrandBadge(text: h.llm.configured ? "LLM 已配置：\(h.llm.model)" : "LLM 未配置（本地模板）", color: Theme.violet)
                            }
                        }
                    }
                }

                // 麦克风权限
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("麦克风权限（第 7 步跟读评分）", systemImage: "mic.fill").font(.headline)
                        Text(micStatusText.isEmpty ? currentMicText() : micStatusText).font(.callout).foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Button("请求麦克风权限") {
                                Task {
                                    let ok = await MicRecorder.requestMicPermission()
                                    micStatusText = ok ? "麦克风权限已授权 ✓ 现在可以在跟读第 7 步开始录音评分了。" : currentMicText()
                                }
                            }.buttonStyle(.bordered)
                            Button("打开 macOS 麦克风隐私设置") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                                    NSWorkspace.shared.open(url)
                                }
                            }.buttonStyle(.bordered)
                        }
                    }
                }

                // 学习偏好（参考 settings 的播放器/字幕/查词配置）
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("学习偏好（自动保存，新练习默认生效）", systemImage: "slider.horizontal.3").font(.headline)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                            HStack {
                                Text("默认字幕模式").font(.callout)
                                Spacer()
                                Picker("", selection: prefSubMode) {
                                    ForEach(SubtitleDisplayMode.allCases) { Text($0.title).tag($0) }
                                }.labelsHidden().frame(width: 120)
                            }
                            HStack {
                                Text("默认语速").font(.callout)
                                Spacer()
                                Picker("", selection: prefSpeed) {
                                    ForEach([0.6, 0.7, 0.8, 0.9, 1.0, 1.15, 1.3, 1.5], id: \.self) {
                                        Text(String(format: "%.2gx", $0)).tag(Double($0))
                                    }
                                }.labelsHidden().frame(width: 100)
                            }
                            HStack {
                                Text("正文字号 \(Int(app.prefs.fontSize))").font(.callout)
                                Spacer()
                                Stepper("", value: prefFontSize, in: 20...40, step: 2).labelsHidden()
                            }
                            HStack {
                                Text("查词自动暂停原声").font(.callout)
                                Spacer()
                                Toggle("", isOn: prefPauseWord).labelsHidden()
                            }
                        }
                    }
                }

                // 数据导出中心（参考 anki_export CSV / TSV）
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("数据导出（CSV / TSV · UTF-8 BOM · Excel 与 Anki 可直接导入）", systemImage: "square.and.arrow.up.on.square").font(.headline)
                        Text("中文表头：英文、音标、释义、原句语境、补充说明、来源、时间点、类型。").font(.caption).foregroundStyle(.secondary)
                        ForEach(ExportDataKind.allCases) { kind in
                            let count: Int = {
                                switch kind {
                                case .vocab: return app.vocab.size
                                case .phrases: return app.phraseBook.size
                                case .lessons: return app.lessonStore.count
                                }
                            }()
                            HStack {
                                Text(kind.title).font(.callout.weight(.medium)).frame(width: 90, alignment: .leading)
                                Text("\(count) 条").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("导出 CSV") {
                                    ExportHelper.saveWithPanel(rows: app.exportRows(for: kind), format: .csv, defaultName: "鹦鹉跟读_\(kind.title)", app: app)
                                }.buttonStyle(.bordered).controlSize(.small).disabled(count == 0)
                                Button("导出 TSV") {
                                    ExportHelper.saveWithPanel(rows: app.exportRows(for: kind), format: .tsv, defaultName: "鹦鹉跟读_\(kind.title)", app: app)
                                }.buttonStyle(.bordered).controlSize(.small).disabled(count == 0)
                            }
                        }
                    }
                }

                // 快捷键说明
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Mac 键盘快捷键（跟读练习页生效，输入文字时不拦截）", systemImage: "keyboard").font(.headline)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                            shortcutRow("空格 Space", "主按钮：播放 / 暂停 / 确认下一步 / 结束录音")
                            shortcutRow("S", "跟读评分：先听原声后自动录音（再按停止）")
                            shortcutRow("R", "重听当前句 / 重开当前 AB 区间")
                            shortcutRow("← / →", "上一句 / 下一句")
                            shortcutRow("C / G", "开关字幕 / 循环英文→词下释义→隐藏")
                            shortcutRow("A", "开启当前句 AB 循环 / 退出 AB 循环")
                            shortcutRow("[ / ]", "以当前播放头设置 A 点 / B 点")
                            shortcutRow("P", "精讲当前句（生成并缓存三卡精讲）")
                            shortcutRow("L", "七步：遍数设置；自由精听：单句循环")
                            shortcutRow(", / .", "自由精听位置微调 -3 秒 / +3 秒")
                        }
                    }
                }

                // 本地数据管理
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("本机学习数据（仅保存在本应用沙盒外的专属 Application Support/ParrotShadowing 目录）", systemImage: "internaldrive").font(.headline)
                        Text("生词本、复习队列、学习进度与评分历史互不丢失；卸载 App 不会自动删除它们。").font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Button("清理音频缓存") {
                                Task {
                                    _ = await AudioCacheManager.shared.clearCache()
                                    app.showToast("已清理已下载的课程音频缓存")
                                }
                            }.buttonStyle(.bordered)
                            Button("清空评分历史") {
                                app.progress.scores.removeAll()
                                app.notifyStudyChange()
                                app.showToast("已清空评分历史，其余进度保留")
                            }.buttonStyle(.bordered)
                            Button("重置学习进度与词库…", role: .destructive) { confirmReset = true }.buttonStyle(.bordered)
                        }
                    }
                }

                Text("鹦鹉跟读 Mac v1.1.0 · 纯 Swift / SwiftUI 原生开发（AppKit 生命周期 + AVFoundation 音频），非网页套壳。")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            .padding(26)
        }
        .onAppear {
            draftBase = app.baseURL
            micStatusText = currentMicText()
        }
        .confirmationDialog("确定重置全部学习进度、生词本与复习队列？此操作不可撤销。", isPresented: $confirmReset, titleVisibility: .visible) {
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

    private var prefSubMode: Binding<SubtitleDisplayMode> {
        Binding<SubtitleDisplayMode>(get: { self.app.prefs.defaultSubtitleMode },
                                     set: { self.app.prefs.defaultSubtitleMode = $0; self.app.savePrefs() })
    }
    private var prefSpeed: Binding<Double> {
        Binding<Double>(get: { self.app.prefs.defaultSpeed },
                        set: { self.app.prefs.defaultSpeed = $0; self.app.savePrefs() })
    }
    private var prefFontSize: Binding<Double> {
        Binding<Double>(get: { self.app.prefs.fontSize },
                        set: { self.app.prefs.fontSize = $0; self.app.savePrefs() })
    }
    private var prefPauseWord: Binding<Bool> {
        Binding<Bool>(get: { self.app.prefs.pauseOnWordLookup },
                      set: { self.app.prefs.pauseOnWordLookup = $0; self.app.savePrefs() })
    }

    private func currentMicText() -> String {
        switch MicRecorder.micPermissionStatus {
        case .authorized: return "当前状态：已授权，可以直接录音跟读评分。"
        case .denied, .restricted: return "当前状态：已被拒绝或受限。请点击下方按钮打开系统设置手动开启。"
        default: return "当前状态：尚未询问权限。第一次点「跟读评分」时系统也会弹出授权框。"
        }
    }

    private func shortcutRow(_ key: String, _ desc: String) -> some View {
        HStack(spacing: 8) {
            Text(key).font(.system(.caption, design: .rounded).weight(.bold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.1)))
            Text(desc).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func saveAndTest() async {
        saving = true
        msg = ""
        let b = APIClient.shared.normalizeBase(draftBase)
        draftBase = b
        app.baseURL = b
        UserDefaults.standard.set(b, forKey: "shadow.serverBase")
        app.catalog = []
        app.courseCache = [:]
        await app.refreshHealthAndCatalog(base: b)
        msg = app.health != nil
            ? "连接成功！服务地址已保存为 \(b)。"
            : (app.catalogError.map { "已保存地址，但连接失败：\($0)" } ?? "连接失败，请检查服务器地址或网络。")
        saving = false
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
