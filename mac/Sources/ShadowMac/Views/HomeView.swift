import SwiftUI
import ShadowCore

struct HomeView: View {
    @EnvironmentObject var app: AppState

    private let quickCols = Array(repeating: GridItem(.flexible(), spacing: 14), count: 4)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // 顶部品牌区
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("鹦鹉跟读").font(.system(size: 30, weight: .bold))
                        Text(app.engineMode == "local" ? "七步影子跟读法 · 本机独立引擎运行（无需外部服务器） · 内置 Anki 词根词库与节奏评分" : "七步影子跟读法 · 与云端语料实时同步 · 内置 Anki 词根词库与节奏评分")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 8) {
                        StreakTimerPill()
                        HStack(spacing: 6) {
                        BrandBadge(text: app.health != nil ? "\(app.engineMode == "local" ? "本机引擎" : "云端在线") · 语料 \(app.meta?.videoCount ?? app.health?.videosReady ?? 0) 门" : (app.engineMode == "local" ? "本机引擎启动中…" : "云端未连接"),
                                   color: app.health != nil ? Theme.teal : Theme.amber)
                        BrandBadge(text: (app.health?.llm.configured ?? false) ? "LLM 已配置" : "本地词根模板讲解",
                                   color: (app.health?.llm.configured ?? false) ? Theme.violet : .secondary)
                        }
                    }
                }

                // 三张主卡
                HStack(spacing: 16) {
                    heroContinueCard
                    heroTodayCard
                    heroShelfCard
                }

                // 数据指标
                LazyVGrid(columns: quickCols, spacing: 14) {
                    statTile("今日专注", "\(app.progress.todayMinutes())", "分钟", "clock.fill", Theme.orange)
                    statTile("连续学习", "\(app.progress.streak())", "天", "flame.fill", Theme.orangeDeep)
                    statTile("已完成小节", "\(app.progress.totalDoneSections)", "节", "checkmark.seal.fill", Theme.teal)
                    statTile("今日待复习", "\(app.review.dueCount(Dates.today()))", "条句块", "calendar.badge.clock", Theme.violet)
                }

                // 快捷入口
                LazyVGrid(columns: quickCols, spacing: 14) {
                    quickLink("明日复习", "calendar.badge.clock", Theme.violet) { app.selection = .review }
                    quickLink("生词与词库", "text.book.closed.fill", Theme.teal) { app.selection = .words }
                    quickLink("学习记录", "chart.bar.fill", Theme.orange) { app.selection = .stats }
                    quickLink("设置与诊断", "gearshape.fill", .secondary) { app.selection = .settings }
                }

                // 自定义链接学习入口横幅
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12).fill(Theme.skyLight)
                        Image(systemName: "link.badge.plus").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                    }
                    .frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("添加自定义链接学习").font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.heading)
                        Text("粘贴 YouTube 或 B站视频链接，本机直接解析字幕、切句与音频，离线可学且句尾干净")
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button { app.importModel.openSheet() } label: {
                        Label(app.importModel.isRunning ? "导入中…" : "添加链接", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.brandGreen)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.stroke))

                // 可播课程推荐
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("精选可播放课程").font(.title3.weight(.semibold))
                        Text("已映射哔哩哔哩音频源，点开即播").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("查看全部语料 →") { app.detailCourse = nil; app.selection = .shelf }
                            .buttonStyle(.link)
                    }
                    if app.catalogLoading && app.catalog.isEmpty {
                        HStack { ProgressView(); Text(app.engineMode == "local" ? "正在启动本机独立引擎并加载语料…" : "正在从云端加载语料目录…").foregroundStyle(.secondary) }
                            .padding(.vertical, 30)
                    } else if let err = app.catalogError, app.catalog.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("目录加载失败：\(err)").foregroundStyle(.red)
                            Button("重试加载") { Task { await app.refreshHealthAndCatalog() } }.buttonStyle(.bordered)
                        }.padding(.vertical, 20)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                            ForEach(playableRecommendations) { v in
                                CourseCardView(video: v) {
                                    Task { await app.openCourse(v, origin: .home) }
                                }
                            }
                        }
                    }
                }

                // 七步法与 Mac 说明
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("七步影子跟读法 & Mac 版操作说明").font(.headline)
                        Text("盲听（字幕关）→ 小声跟读 → 同步朗读 → 弄懂原文 → 不看原文跟读 → 单练难点 → 录音对比评分。每遍按「1 / 2 / 1 / 3」默认配方循环，点顶部步骤胶囊可直接跳步；快练 3 步模式适合时间紧时用。")
                            .font(.callout).foregroundStyle(.secondary)
                        Divider()
                        Text("· 双模式工作台：顶部可切「自由精听 / 七步跟读」；自由精听支持 AB 循环（A）、词下释义与全文阅读（G）、三卡精讲（P）与短语一键收藏。\n· 全键盘快捷键：空格＝主按钮，R＝重听，S＝跟读录音，←/→＝上下句，C＝字幕开关，G＝字幕模式，A＝AB 循环，P＝精讲，L＝遍数/单句循环。\n· 点句子里的任意单词即可查词、听单词发音（Mac 自带语音合成）、看 6 段词根词缀卡并加入生词本；「AI 讲整句」在未配置 LLM 时自动回退本地词根模板。\n· 每门课程前几个精编小节带逐句字幕可完整七步跟读，其余时间区间小节提供「原声区间循环泛听」（不虚标字幕、完成才计入记录）。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(26)
        }
    }

    private var playableRecommendations: [Video] {
        let p = app.catalog.filter { $0.audioPlayable }
        return Array(p.prefix(8))
    }

    private var heroContinueCard: some View {
        let last = app.progress.last
        let title = app.catalog.first(where: { $0.id == last.vid })?.title ?? last.vid
        return SurfaceCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Label("继续上次", systemImage: "play.circle.fill").font(.headline).foregroundStyle(Theme.orange)
                if !last.vid.isEmpty {
                    Text(title).font(.title3.weight(.semibold)).lineLimit(2)
                    Text("第 \(last.sec) 节 · 第 \(last.s + 1) 句 · \(last.quick ? "快练 3 步" : "第 \(last.step + 1) 步")")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("继续练习") { Task { await app.resumeLast() } }
                        .toyPrimary(fontSize: 13)
                } else {
                    Text("暂无历史练习").font(.title3.weight(.medium))
                    Text("完成任意小节跟读后会自动记住位置").font(.caption).foregroundStyle(.secondary)
                    Button("去选课") { app.selection = .shelf }.buttonStyle(.bordered)
                }
            }
        }
    }

    private var heroTodayCard: some View {
        let cand = app.todayPracticeCandidate()
        return SurfaceCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Label("今日开练", systemImage: "bolt.circle.fill").font(.headline).foregroundStyle(Theme.teal)
                Text(cand?.title ?? "在线语料加载中").font(.title3.weight(.semibold)).lineLimit(2)
                if let cand {
                    Text("\(cand.channel) · \(cand.level) · \(cand.wpm) wpm · 已完成 \(app.progress.doneCount(cand.id)) 节")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("开始跟读") { startCandidate(cand) }
                        .toyPrimary(Theme.brandGreen, shadow: Theme.brandGreenDark, fontSize: 13)
                } else {
                    ProgressView()
                }
            }
        }
    }

    private var heroShelfCard: some View {
        SurfaceCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Label("在线语料册", systemImage: "square.grid.2x2.fill").font(.headline).foregroundStyle(Theme.violet)
                Text("\(app.meta?.videoCount ?? app.catalog.count) 门课程").font(.title3.weight(.semibold))
                Text("可播放音频 \(app.meta?.audioPlayableCount ?? app.health?.audioPlayableCount ?? 0) 门 · 句子 \(app.meta?.totalSentences ?? 0)")
                    .font(.caption).foregroundStyle(.secondary)
                Button("浏览语料册") { app.detailCourse = nil; app.selection = .shelf }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func statTile(_ title: String, _ value: String, _ unit: String, _ icon: String, _ color: Color) -> some View {
        SurfaceCard(padding: 16) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2).foregroundStyle(color)
                    .frame(width: 36, height: 36).background(color.opacity(0.14)).clipShape(RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(value).font(.title.weight(.bold))
                        Text(unit).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func quickLink(_ title: String, _ icon: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title3).foregroundStyle(color)
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 11).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.stroke))
        }
        .buttonStyle(.plain)
    }

    private func startCandidate(_ v: Video) {
        Task {
            await app.openCourse(v, origin: .home)
            guard let full = app.detailCourse else { return }
            let nextSec = full.sections.first { !app.progress.isDone(full.id, $0.n) } ?? full.sections.first
            if let sec = nextSec { app.startPractice(full: full, section: sec) }
        }
    }
}
