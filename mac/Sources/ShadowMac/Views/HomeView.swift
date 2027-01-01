import SwiftUI
import ShadowCore

struct HomeView: View {
    @EnvironmentObject var app: AppState
    @State private var shelfTab = 0 // 0 在学 & 收藏 / 1 正在学 / 2 我的收藏 / 3 最近学习

    private let quickCols = Array(repeating: GridItem(.flexible(), spacing: 14), count: 4)

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Color.clear.frame(height: 0).id("homeBrandTop")
                // 顶部品牌区（右上角为全站唯一学习模式选择器）
                HStack(alignment: .top, spacing: 20) {
                    HStack(spacing: 15) {
                        BrandLogoView(size: 62)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("ShadowingTalk").font(.system(size: 30, weight: .bold))
                                Text("鹦鹉跟读")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Theme.brandGreenDark)
                                    .padding(.horizontal, 9).padding(.vertical, 3)
                                    .background(Capsule().fill(Theme.greenTint))
                            }
                            Text("\(app.learningTrack.fullTitle) · \(app.engineMode == "local" ? "本机独立引擎运行（无需外部服务器）" : "与云端语料实时同步") · 内置 Anki 词根词库与发音评分")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 10) {
                        HStack(spacing: 12) {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("学习模式").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                                Text(app.learningTrack.badge).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                            }
                            Picker("学习模式", selection: Binding(
                                get: { app.learningTrack },
                                set: { app.setLearningTrack($0) }
                            )) {
                                ForEach(LearningTrack.allCases) { t in
                                    Label(t.title, systemImage: t == .sevenStep ? "list.number" : "repeat.1.circle").tag(t)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 216)
                            .help("全站学习模式唯一入口：选定后首页、课程详情、练习页与怎么学均围绕该模式展开")
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.brandGreen.opacity(0.45), lineWidth: 1.2))
                        .shadow(color: Color.black.opacity(0.04), radius: 8, x: 0, y: 3)
                        StreakTimerPill()
                        HStack(spacing: 6) {
                            BrandBadge(text: app.health != nil ? "\(app.engineMode == "local" ? "本机引擎" : "云端在线") · 语料 \(app.meta?.videoCount ?? app.health?.videosReady ?? 0) 门" : (app.engineMode == "local" ? "本机引擎启动中…" : "云端未连接"),
                                       color: app.health != nil ? Theme.teal : Theme.amber)
                            BrandBadge(text: (app.health?.llm.configured ?? false) ? "LLM 已配置" : "本地词根模板讲解",
                                       color: (app.health?.llm.configured ?? false) ? Theme.violet : .secondary)
                            if app.soeUsable {
                                BrandBadge(text: "SOE 口语评测已开启", color: Theme.brandGreen)
                            }
                        }
                    }
                }

                // 当前学习路线说明横幅
                HStack(spacing: 12) {
                    Image(systemName: app.learningTrack == .sevenStep ? "list.number" : "repeat.1.circle")
                        .font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.brandGreen)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("当前模式：\(app.learningTrack.fullTitle)").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                        Text(app.learningTrack.tagline).font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button("查看方法详解") { app.selection = .guide }
                        .font(.system(size: 12, weight: .semibold)).buttonStyle(.link)
                }
                .padding(.horizontal, 16).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.greenTint.opacity(0.55)))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.brandGreen.opacity(0.22)))

                // 三张主卡
                HStack(spacing: 16) {
                    heroContinueCard
                    heroTodayCard
                    heroShelfCard
                }

                // 我的学习书架：正在学（含章节标记）、我的收藏、最近学习课程
                myLearningShelf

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

                // 本地视频与自定义链接学习入口横幅
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12).fill(Theme.skyLight)
                        Image(systemName: "film.stack.fill").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                    }
                    .frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("上传本地视频 / 添加在线链接学习").font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.heading)
                        Text("支持拖入本地 MP4 / MOV / M4V 视频（自动生成字幕、中文、逐句语法精讲与导图），或粘贴 YouTube / B站链接离线跟读")
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button { app.showLocalVideoUploadSheet = true } label: {
                        Label("上传本地视频", systemImage: "video.badge.plus")
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.brandGreen)
                    Button { app.importModel.openSheet() } label: {
                        Label(app.importModel.isRunning ? "导入中…" : "添加链接", systemImage: "link.badge.plus")
                    }
                    .buttonStyle(.bordered).tint(Theme.primaryBlueDark)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.stroke))

                // 可播课程推荐（严格按 我在学 → 我收藏 → 其他 排序）
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("精选可播放课程").font(.title3.weight(.semibold))
                        Text("已按「我在学 → 我收藏 → 其他」优先排序 · 其余可播放课程在语料册").font(.caption).foregroundStyle(.secondary)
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

                // 当前学习路线与 Mac 操作说明（严格随全局模式切换，不出现另一种方法）
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(app.learningTrack.fullTitle) · 学习要点与操作说明").font(.headline)
                        if app.learningTrack == .sevenStep {
                            Text("盲听（字幕关）→ 小声跟读 → 同步朗读 → 弄懂原文 → 不看原文跟读 → 单练难点 → 录音对比评分。字幕默认只给英文原文、词下释义或隐藏（不给中文字幕，避免依赖母语）；每遍按「1 / 2 / 1 / 3」默认配方循环，点顶部步骤胶囊可直接跳步。")
                                .font(.callout).foregroundStyle(.secondary)
                            Divider()
                            Text("· 练习页只呈现七步流程控件；AB 循环（A）、词下释义与全文阅读（G）、三卡精讲（P）、AI 深解与短语收藏作为学习工具随取随用。\n· 全键盘快捷键：空格＝主按钮，R＝重听，S＝跟读录音，←/→＝上下句，C＝字幕开关，G＝字幕模式，A＝AB 循环，P＝精讲，L＝遍数/单句循环。\n· 点句中任意单词即可查词、听发音、看词根词缀卡并加入生词本；跟读录音本地即时评分，开启腾讯云口语评测后自动给出音素/词级发音评分。")
                                .font(.callout).foregroundStyle(.secondary)
                        } else {
                            Text("张同完原书五阶段：第1遍关所有字幕完整看/听 → 第2遍只开中文字幕核对意思 → 第3遍开英文字幕精学查词与 AI 深解 → 第4步对照英文逐句/片段循环听说至不卡词 → 第5步关字幕复诵剩余 97 遍凑满 100LS。")
                                .font(.callout).foregroundStyle(.secondary)
                            Divider()
                            Text("· 练习页只呈现 100LS 五阶段面板与对应字幕规则，不混排七步步骤胶囊；字幕菜单严格按当前阶段提供（第2遍仅中文、盲听/盲跟默认无字幕）。\n· 中文字幕缺失时，本机 Ollama 翻译模型会自动离线生成并实时补齐；自定义链接优先取 YouTube 官方字幕，缺失时用本机 faster-whisper 识别。\n· 第4步支持单句目标遍数（1/3/5/10/30）与留白朗读窗，第5步支持「自动连播刷遍」统计累计听说次数。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(26)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { proxy.scrollTo("homeBrandTop", anchor: .top) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { proxy.scrollTo("homeBrandTop", anchor: .top) }
        }
        }
    }

    private var playableRecommendations: [Video] {
        let p = app.catalog.filter { $0.audioPlayable }
        return Array(CourseLibraryData.sortedVideos(p, using: app.courseLibrary).prefix(12))
    }

    // MARK: - 我的学习书架（在学 / 收藏 / 最近学习）

    private var shelfVideos: [Video] {
        let ids: [String]
        switch shelfTab {
        case 1: ids = app.courseLibrary.markedIDsSorted()
        case 2: ids = app.courseLibrary.favoriteIDsSorted()
        case 3: ids = app.courseLibrary.recentStudiedIDs(limit: 12)
        default: ids = app.courseLibrary.focusShelfIDs()
        }
        let map = Dictionary(app.catalog.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { map[$0] }
    }

    private var myLearningShelf: some View {
        let lib = app.courseLibrary
        let list = shelfVideos
        return SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Label("我的学习书架", systemImage: "bookmark.fill")
                        .font(.title3.weight(.semibold)).foregroundStyle(Theme.heading)
                    Picker("书架分类", selection: $shelfTab) {
                        Text("在学 & 收藏 (\(lib.focusShelfIDs().count))").tag(0)
                        Text("正在学 (\(lib.markedIDsSorted().count))").tag(1)
                        Text("我的收藏 (\(lib.favoriteIDsSorted().count))").tag(2)
                        Text("最近学习 (\(lib.recentStudiedIDs(limit: 99).count))").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 510)
                    Spacer()
                    Text("点卡片右上角 ☆ 收藏 · 点卡片看章节详情").font(.caption2).foregroundStyle(Theme.textSecondary)
                }

                if list.isEmpty {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().fill(Theme.greenTint).frame(width: 42, height: 42)
                            Image(systemName: shelfTab == 3 ? "clock" : (shelfTab == 2 ? "star" : "bookmark"))
                                .font(.title3).foregroundStyle(Theme.brandGreenDark)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(shelfEmptyTitle).font(.callout.weight(.bold)).foregroundStyle(Theme.heading)
                            Text(shelfEmptySubtitle).font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        if shelfTab != 3 {
                            Button("去选课收藏") { app.detailCourse = nil; app.selection = .shelf }
                                .buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface2))
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                        ForEach(Array(list.prefix(8))) { v in
                            CourseCardView(video: v) {
                                Task { await app.openCourse(v, origin: .home) }
                            }
                        }
                    }
                    if list.count > 8 {
                        HStack {
                            Spacer()
                            Button("查看全部 \(list.count) 门 →") { app.detailCourse = nil; app.selection = .shelf }
                                .font(.caption.weight(.semibold)).buttonStyle(.link)
                        }
                    }
                }
            }
        }
    }

    private var shelfEmptyTitle: String {
        switch shelfTab {
        case 1: return "还没有手动标记「正在学」的课程章节"
        case 2: return "还没有收藏课程"
        case 3: return "还没有最近学习记录"
        default: return "书架还是空的，收藏或标记一门正在学的课吧"
        }
    }

    private var shelfEmptySubtitle: String {
        switch shelfTab {
        case 1: return "在课程详情页或练习页点「标记在学」，就能指定哪门课的哪一节是你当前正在学习的。"
        case 2: return "点任意课程卡片右上角的 ☆，或进入课程详情点「收藏课程」即可加入书架并在首页优先显示。"
        case 3: return "开始学习任意课程后，这里会自动记录最近学过的课程、学到第几节以及学习时间。"
        default: return "支持给课程加 ☆ 收藏、标记某门课的某一节为「我在学」，学过的课会自动带上最近学习时间与学到的小节标识。"
        }
    }

    private var heroContinueCard: some View {
        let last = app.progress.last
        let title = app.catalog.first(where: { $0.id == last.vid })?.title ?? last.vid
        return SurfaceCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Label("继续上次", systemImage: "play.circle.fill").font(.headline).foregroundStyle(Theme.orange)
                if !last.vid.isEmpty {
                    Text(title).font(.title3.weight(.semibold)).lineLimit(2)
                    Text("第 \(last.sec) 节 · 第 \(last.s + 1) 句 · \(app.learningTrack == .ls100 ? "100LS" : (last.quick ? "快练 3 步" : "第 \(last.step + 1) 步"))")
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
                    Button(app.learningTrack == .sevenStep ? "开始七步跟读" : "开始 100LS") { startCandidate(cand) }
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
