import SwiftUI
import ShadowCore

struct CourseDetailView: View {
    @EnvironmentObject var app: AppState
    @State private var repairingCaptions = false
    @State private var captionRepairText = ""
    @State private var zhGenerating = false
    @State private var zhStatusText = ""
    @State private var zhProgressModel = ""
    @State private var searchText = ""
    @State private var filterMode = 0 // 0 全部 / 1 未练 / 2 已完成
    @State private var regenSheetMode: Int? = nil // 0 普通重生成 / 1 仅 AI 精讲卡
    @State private var aiLessons: [AILessonCard] = []
    @State private var showLessonCards = false
    @State private var showCourseMap = false

    private let gridCols = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    app.detailCourse = nil
                    app.detailError = nil
                    app.selection = app.detailOrigin
                } label: { Label("返回", systemImage: "chevron.left") }
                .buttonStyle(.borderless)
                Spacer()
                Button("换一门可播放课程") {
                    if let rec = app.recommendedPlayable(excludeId: app.detailCourse?.id) {
                        Task { await app.openCourse(rec, origin: .shelf) }
                    }
                }.buttonStyle(.link)
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 10)

            if app.detailLoading {
                VStack(spacing: 14) {
                    ProgressView()
                    Text("正在拉取课程逐句时间轴与字幕…").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = app.detailError, app.detailCourse == nil {
                EmptyStateView(icon: "exclamationmark.triangle", title: "课程加载失败", subtitle: err,
                               primaryTitle: "重试", primaryAction: {
                                   if let c = app.catalog.first(where: { $0.id == app.progress.last.vid }) {
                                       Task { await app.openCourse(c) }
                                   }
                               },
                               secondaryTitle: "返回语料册", secondaryAction: { app.detailCourse = nil })
            } else if let course = app.detailCourse {
                content(course)
            }
        }
    }

    // MARK: - 统计计算

    private func totalSentenceCount(_ course: Video) -> Int {
        let s = CourseDirectory.sentenceCount(course.sections)
        return s > 0 ? s : course.totalSentences
    }

    private func zhReadyCount(_ course: Video) -> Int {
        CourseDirectory.zhReadyCount(course.sections)
    }

    private func doneSectionCount(_ course: Video) -> Int {
        course.sections.filter { app.progress.isDone(course.id, $0.n) }.count
    }

    private func nextSection(_ course: Video) -> CourseSection? {
        course.sections.first { !app.progress.isDone(course.id, $0.n) } ?? course.sections.first
    }

    /// 优先返回用户手动标记为「我在学」的小节，其次为下一未练小节。
    private func preferredSection(_ course: Video) -> CourseSection? {
        let ms = app.courseLibrary.markedSection(for: course.id) ?? 0
        if ms > 0, let found = course.sections.first(where: { $0.n == ms }) { return found }
        return nextSection(course)
    }

    private func filteredSections(_ course: Video) -> [CourseSection] {
        CourseDirectory.filterSections(course.sections, query: searchText, filterRaw: filterMode) {
            app.progress.isDone(course.id, $0)
        }
    }

    @ViewBuilder private func content(_ course: Video) -> some View {
        let totalSents = totalSentenceCount(course)
        let zhReady = zhReadyCount(course)
        let doneSec = doneSectionCount(course)
        let next = preferredSection(course)
        let shown = filteredSections(course)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                heroCard(course, totalSents: totalSents, zhReady: zhReady, doneSec: doneSec, next: next)
                captionCoverageCard(course, totalSents: totalSents, zhReady: zhReady)
                CoursePrefetchCardView(course: course, prefetch: app.prefetch)
                if !aiLessons.isEmpty {
                    aiLessonsCard(course)
                }
                directoryToolbar(course, shownCount: shown.count)

                if course.sections.isEmpty {
                    SurfaceCard(padding: 24) {
                        VStack(spacing: 10) {
                            Image(systemName: "text.badge.xmark").font(.system(size: 32)).foregroundStyle(Theme.textSecondary)
                            Text("本课暂未装配逐句字幕小节").font(.headline)
                            if !course.restSections.isEmpty {
                                Text("可在下方「区间泛听工具」直接循环播放音频区间，或尝试重新获取字幕。")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity)
                    }
                } else if shown.isEmpty {
                    SurfaceCard(padding: 26) {
                        VStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(Theme.textSecondary)
                            Text("没有符合当前筛选条件的小节").font(.headline)
                            Button("清除搜索与筛选") {
                                searchText = ""
                                filterMode = 0
                            }.buttonStyle(.bordered)
                        }.frame(maxWidth: .infinity)
                    }
                } else {
                    LazyVGrid(columns: gridCols, spacing: 14) {
                        ForEach(shown, id: \.id) { sec in
                            sectionCard(course, sec)
                        }
                    }
                }

                // 仅当数据源真的存在「无句子正文」的纯音频区间时才显示为泛听工具（历史预置截断已消除）
                if !course.restSections.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("区间泛听工具（无逐句字幕正文）").font(.title3.weight(.semibold))
                            BrandBadge(text: "\(course.restSections.count) 个音频区间", color: Theme.textSecondary)
                        }
                        Text("以下区间仅作原声循环磨耳朵工具，点「区间循环」按自由精听打开整段区间；上方小节均可正常逐句精学。")
                            .font(.caption).foregroundStyle(.secondary)
                        LazyVGrid(columns: gridCols, spacing: 10) {
                            ForEach(Array(course.restSections.enumerated()), id: \.offset) { _, sec in
                                restRow(course, sec)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
            .padding(.horizontal, 24).padding(.bottom, 30)
        }
        .task(id: course.id) {
            aiLessons = (try? await APIClient.shared.fetchAILessons(app.baseURL, videoId: course.id)) ?? []
            await app.prefetch.refreshServerStatus(vid: course.id)
        }
        .onChange(of: app.courseCache[course.id]?.totalSentences) { _ in
            Task { aiLessons = (try? await APIClient.shared.fetchAILessons(app.baseURL, videoId: course.id)) ?? [] }
        }
        .sheet(item: Binding<SheetModeItem?>(
            get: { regenSheetMode.map { SheetModeItem(mode: $0) } },
            set: { regenSheetMode = $0?.mode }
        )) { item in
            RegenerateMaterialSheet(course: course, initialLessonsOnly: item.mode == 1)
                .environmentObject(app)
        }
        .sheet(isPresented: $showLessonCards) {
            AILessonCardsSheet(cards: aiLessons, courseTitle: course.title)
        }
        .sheet(isPresented: $showCourseMap) {
            CourseMapView(course: course)
                .environmentObject(app)
        }
    }

    private struct SheetModeItem: Identifiable {
        var mode: Int
        var id: Int { mode }
    }

    private func aiLessonsCard(_ course: Video) -> some View {
        SurfaceCard(padding: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Theme.violet.opacity(0.15)).frame(width: 36, height: 36)
                    Image(systemName: "sparkles.rectangle.stack.fill").font(.system(size: 17)).foregroundStyle(Theme.violet)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("AI 精讲学习卡已就绪").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                        BrandBadge(text: "\(aiLessons.count) 张", color: Theme.violet)
                    }
                    Text("包含逐句释义、语法拆解、发音要点与跟读技巧，已随课程素材一起缓存。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button("生成更多 / 重生成") { regenSheetMode = 1 }.buttonStyle(.bordered)
                Button("查看全部精讲卡") { showLessonCards = true }.buttonStyle(.borderedProminent).tint(Theme.violet)
            }
        }
    }

    // MARK: - 顶部课程信息卡

    private func heroCard(_ course: Video, totalSents: Int, zhReady: Int, doneSec: Int, next: CourseSection?) -> some View {
        SurfaceCard(padding: 18) {
            HStack(alignment: .top, spacing: 20) {
                AsyncThumb(urlString: course.thumbnail, corner: 12, baseURL: app.baseURL)
                    .frame(width: 256)
                VStack(alignment: .leading, spacing: 10) {
                    Text(course.title).font(.system(size: 23, weight: .heavy)).foregroundStyle(Theme.heading)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text("\(course.channel) · \(course.level) · \(course.wpm) wpm · 时长 \(course.duration)")
                        .font(.callout).foregroundStyle(Theme.textSecondary)
                    HStack(spacing: 8) {
                        BrandBadge(text: course.level, color: Theme.levelColor(course.level))
                        BrandBadge(text: course.topic.isEmpty ? "英语" : course.topic, color: Theme.violet)
                        if !course.captionsKind.isEmpty {
                            BrandBadge(text: course.captionsKind, color: Theme.primaryBlue)
                        }
                        if course.audioPlayable {
                            BrandBadge(text: course.audioSource == "bilibili" ? "B站音源 · 可播" : "音频源可播", color: Theme.brandGreen)
                        } else {
                            BrandBadge(text: "当前服务器无该课音频源", color: Theme.red)
                        }
                    }

                    // 全文进度条
                    HStack(spacing: 12) {
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.softGray)
                            Capsule().fill(Theme.brandGreen)
                                .frame(width: doneSec <= 0 ? 0 : max(6, 200 * Double(doneSec) / Double(max(1, course.sections.count))))
                        }
                        .frame(width: 200, height: 6)
                        Text("已练 \(doneSec)/\(course.sections.count) 节")
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                        Text("共 \(totalSents) 句 · 中文已就绪 \(zhReady) 句")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }

                    HStack(spacing: 10) {
                        if let first = course.sections.first {
                            Button {
                                app.startPractice(full: course, section: next ?? first)
                            } label: {
                                Label(primaryHeroTitle(course, next: next), systemImage: "play.fill")
                            }
                            .toyPrimary(fontSize: 14)
                            .disabled(!course.audioPlayable && !nextSentencePracticeAllowed(course))
                            .help("按当前学习路线「\(app.learningTrack.fullTitle)」进入 \(next.map { "第 \($0.n) 节" } ?? "练习")")

                            Button {
                                app.startPractice(full: course, section: first)
                            } label: {
                                Label("从第 1 节开始", systemImage: "backward.end.fill")
                            }
                            .toyOutline(fontSize: 13)
                        }
                        Button {
                            app.startFullCoursePractice(full: course)
                        } label: {
                            Label("完整开始（全课）", systemImage: "play.rectangle.on.rectangle.fill")
                        }
                        .toyPrimary(Theme.violet, shadow: Color(hex: 0x553A99), fontSize: 14)
                        .disabled(!course.audioPlayable && !nextSentencePracticeAllowed(course))
                        .help("完整开始（全部模式）：整门课不分小节，合并成一条完整音频进度与一份完整字幕列表（共 \(totalSents) 句），从第 1 句连续学到全课最后一句")
                        .contextMenu {
                            Button("从首个未完成位置继续（整课模式）") { app.startFullCoursePractice(full: course, startFromUnfinished: true) }
                        }
                        Button {
                            showCourseMap = true
                        } label: {
                            Label("思维导图 / 大纲", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                        .toyOutline(Theme.brandGreenDark, fontSize: 13)
                        .help("生成整课可视化思维导图（节点点击跳时间码原句）与时间轴大纲，支持 AI 精编或本地秒出")
                        if !course.audioPlayable {
                            Button("换一门可播放课程") {
                                if let rec = app.recommendedPlayable(excludeId: course.id) {
                                    Task { await app.openCourse(rec, origin: .shelf) }
                                }
                            }.buttonStyle(.bordered).controlSize(.large)
                        }
                    }.padding(.top, 2)
                    HStack(spacing: 12) {
                        Text("当前模式：\(app.learningTrack.fullTitle)")
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                        Text("·")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                        Text("紫色「完整开始」= 不分小节 · 一个完整视频 · 一份完整字幕（共 \(totalSents) 句）")
                            .font(.caption).foregroundStyle(Theme.violet)
                        if app.progress.isDone(course.id, FullCoursePlanner.fullCourseSectionN) {
                            BrandBadge(text: "整课已学完", color: Theme.brandGreen)
                        }
                    }
                }
                Spacer(minLength: 10)
                heroLibraryActions(course, next: next)
            }
        }
    }

    private func heroLibraryActions(_ course: Video, next: CourseSection?) -> some View {
        let entry = app.courseLibrary.entry(for: course.id)
        let isFav = entry?.favorite ?? false
        let ms = entry?.markedSection ?? 0
        let lastAt = entry?.lastStudiedAt ?? 0
        let lastSec = entry?.lastStudiedSec ?? 0

        return VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    app.toggleFavoriteCourse(course.id)
                } label: {
                    Label(isFav ? "已收藏" : "收藏课程", systemImage: isFav ? "star.fill" : "star")
                }
                .buttonStyle(.bordered)
                .tint(isFav ? Theme.amber : Theme.brandGreen)
                .help(isFav ? "取消收藏本课" : "收藏本课（收藏后首页优先展示）")

                if ms > 0 {
                    Button {
                        app.clearStudyMark(course.id)
                    } label: {
                        Label("正在学 P\(ms)", systemImage: "bookmark.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brandGreen)
                    .help("本课已标记第 \(ms) 节为正在学习；点击取消此标记")
                } else {
                    Button {
                        app.markCourseStudying(course.id, section: lastSec > 0 ? lastSec : (next?.n ?? 1))
                    } label: {
                        Label("标记正在学", systemImage: "bookmark")
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.brandGreenDark)
                    .help("把本课第 \(lastSec > 0 ? lastSec : (next?.n ?? 1)) 节标记为「我现在在学」，也可在下方小节卡片上单独指定章节")
                }
            }
            Button {
                regenSheetMode = 0
            } label: {
                Label("重新生成学习素材", systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered).tint(Theme.primaryBlue)
            .help("选择本地模型（内置算法 / Whisper / Ollama）或远端大模型重新生成字幕、中文与精讲，并缓存到本地或服务器")
            if lastAt > 0 {
                HStack(spacing: 5) {
                    Image(systemName: "clock.fill").font(.caption2).foregroundStyle(Theme.orange)
                    Text("最近学习：\(CourseLibraryData.relativeTimeLabel(lastAt))" + (lastSec > 0 ? " · 学到第 \(lastSec) 节" : ""))
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .frame(minWidth: 210, alignment: .trailing)
    }

    private func nextSentencePracticeAllowed(_ course: Video) -> Bool {
        course.sections.contains { !$0.sentences.isEmpty }
    }

    private func primaryHeroTitle(_ course: Video, next: CourseSection?) -> String {
        guard let next else { return app.learningTrack == .sevenStep ? "开始七步跟读" : "开始 100LS 练习" }
        let doneAll = doneSectionCount(course) == course.sections.count && !course.sections.isEmpty
        let ms = app.courseLibrary.markedSection(for: course.id) ?? 0
        if ms > 0, next.n == ms { return "继续学「正在学」第 \(ms) 节" }
        if doneAll { return "全部练完 · 再练第 1 节" }
        if next.n == 1 && doneSectionCount(course) == 0 {
            return app.learningTrack == .sevenStep ? "开始第 1 节七步跟读" : "开始第 1 节 100LS"
        }
        return "继续第 \(next.n) 节（\(next.startLabel) 起）"
    }

    // MARK: - 字幕覆盖说明与中文字幕工具

    private func captionCoverageCard(_ course: Video, totalSents: Int, zhReady: Int) -> some View {
        SurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        Circle().fill(Theme.greenTint).frame(width: 36, height: 36)
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 18)).foregroundStyle(Theme.brandGreen)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("全文 \(course.sections.count) 节均有逐句英文字幕与词级时间轴（共 \(totalSents) 句）")
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                        Text(course.restSections.isEmpty
                             ? "所有小节统一支持点句即播、查词、连读标注与「\(app.learningTrack.fullTitle)」练习，不再区分预览小节与无字幕区间。"
                             : "上方小节均有完整逐句字幕；底部另有少量纯音频区间泛听工具。")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button {
                        startZhTranslation(course)
                    } label: {
                        Label(zhGenerating ? "正在生成中文字幕…" : (zhReady >= totalSents && totalSents > 0 ? "中文字幕已全课就绪" : "生成 / 补全全课中文字幕"),
                              systemImage: zhReady >= totalSents && totalSents > 0 ? "character.bubble.fill" : "globe")
                    }
                    .buttonStyle(.bordered)
                    .disabled(zhGenerating)
                }
                if course.isCustomImport {
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            BrandBadge(text: course.captionVersion >= 2 ? "已词级对齐 v\(course.captionVersion)" : (course.captionsKind.isEmpty ? "字幕源待确认" : course.captionsKind),
                                       color: course.captionVersion >= 2 ? Theme.brandGreen : Theme.amber)
                            Text("自定义导入课：优先 YouTube 人工 CC 词级对齐；无官方字幕时用本机 faster-whisper 识别。")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                startRepairCaptions(course)
                            } label: {
                                Label(repairingCaptions ? "正在重校字幕…" : "重新获取并重校字幕", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered).disabled(repairingCaptions)
                        }
                    }
                }
                if !captionRepairText.isEmpty {
                    Label(captionRepairText, systemImage: repairingCaptions ? "arrow.triangle.2.circlepath" : "info.circle")
                        .font(.caption).foregroundStyle(Theme.brandGreenDark)
                }
                if !zhStatusText.isEmpty {
                    HStack(spacing: 10) {
                        Label(zhStatusText, systemImage: "character.bubble.zh")
                            .font(.caption).foregroundStyle(Theme.primaryBlueDark)
                        if !zhProgressModel.isEmpty {
                            Text("模型：\(zhProgressModel)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 目录筛选与搜索工具栏

    private func filterPill(_ tag: Int, _ title: String, _ count: Int) -> some View {
        let active = filterMode == tag
        return Button {
            filterMode = tag
        } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 12.5, weight: .bold))
                Text("\(count)")
                    .font(.system(size: 10.5, weight: .heavy))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(active ? Color.white.opacity(0.22) : Theme.softGray))
            }
            .foregroundStyle(active ? Color.white : Theme.textPrimary)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(active ? Theme.brandGreen : Theme.surface2))
        }
        .buttonStyle(.plain)
    }

    private func directoryToolbar(_ course: Video, shownCount: Int) -> some View {
        let notDone = course.sections.filter { !app.progress.isDone(course.id, $0.n) }.count
        let done = course.sections.count - notDone
        return SurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 10) {
                    Text("逐句精听目录").font(.title3.weight(.heavy)).foregroundStyle(Theme.heading)
                    BrandBadge(text: shownCount == course.sections.count ? "共 \(course.sections.count) 节" : "显示 \(shownCount)/\(course.sections.count) 节",
                               color: Theme.primaryBlue)
                    Spacer()
                    Button {
                        regenSheetMode = 0
                    } label: {
                        Label("重新生成学习素材", systemImage: "arrow.triangle.2.circlepath").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered).tint(Theme.brandGreen)
                    HStack(spacing: 6) {
                        filterPill(0, "全部", course.sections.count)
                        filterPill(1, "未练", notDone)
                        filterPill(2, "已练", done)
                    }
                }
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                        TextField("搜索节号（如 12）、时间点（如 2:06）或英文/中文句子…", text: $searchText)
                            .textFieldStyle(.plain).font(.system(size: 13))
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textSecondary)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 11).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface2))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
                    if filterMode != 0 || !searchText.isEmpty {
                        Button("重置筛选") {
                            searchText = ""
                            filterMode = 0
                        }.buttonStyle(.borderless).font(.caption.weight(.semibold)).foregroundStyle(Theme.primaryBlueDark)
                    }
                }
            }
        }
    }

    // MARK: - 统一的小节卡片（前 3 节与后续所有节完全同一结构）

    private func sectionCard(_ course: Video, _ sec: CourseSection) -> some View {
        let done = app.progress.isDone(course.id, sec.n)
        let sents = sec.sentences
        let ls = app.loadLS100Progress(vid: course.id, sec: sec.n)
        let lsStarted = ls.stage > 0 || ls.blindPassCount > 0 || !ls.drillBySentence.isEmpty
        let first = sents.first
        let firstZh = first?.zh.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let secLevel = sec.level.isEmpty ? course.level : sec.level
        let markedSec = app.courseLibrary.markedSection(for: course.id) ?? 0
        let isMarkedSec = markedSec == sec.n
        let entry = app.courseLibrary.entry(for: course.id)
        let isLastStudiedSec = !isMarkedSec && (entry?.lastStudiedSec ?? 0) == sec.n && (entry?.lastStudiedAt ?? 0) > 0
        let diffColor: Color = sec.difficulty == "难" ? Theme.orangeAccent : (sec.difficulty == "易" ? Theme.brandGreen : Theme.primaryBlue)

        return SurfaceCard(padding: 14, radius: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(done ? Theme.brandGreen : Theme.orange.opacity(0.14))
                            .frame(width: 40, height: 40)
                        Text("P\(sec.n)").font(.system(size: 14, weight: .heavy))
                            .foregroundStyle(done ? Color.white : Theme.orangeDeep)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("第 \(sec.n) 节 · \(sec.startLabel)–\(sec.endLabel)")
                            .font(.system(size: 14.5, weight: .bold)).foregroundStyle(Theme.heading)
                        Text("\(sents.count) 句 · \(sec.wpm) wpm · \(Int(sec.durationSec.rounded()))s")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 4)
                    if isMarkedSec {
                        Label("正在学这节", systemImage: "bookmark.fill")
                            .font(.caption.weight(.bold)).foregroundStyle(Theme.brandGreen)
                    } else if isLastStudiedSec {
                        BrandBadge(text: "最近学到这节", color: Theme.orange)
                    } else if done {
                        Label("已完成", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.bold)).foregroundStyle(Theme.brandGreen)
                    } else if app.learningTrack == .ls100 && lsStarted {
                        BrandBadge(text: ls.lsStage == .blindHundred ? "累计 \(ls.overallHundredCount)/100" : ls.lsStage.shortTitle,
                                   color: Theme.primaryBlue)
                    } else if !sec.difficulty.isEmpty {
                        BrandBadge(text: "\(sec.difficulty) · \(secLevel)", color: diffColor)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(first?.text ?? "点击开始练习本节")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Text(firstZh.isEmpty ? "点「练本节」逐句精听；进练习页可切中文字幕" : firstZh)
                        .font(.system(size: 12)).foregroundStyle(firstZh.isEmpty ? Theme.textSecondary : Theme.brandGreenDark)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.vertical, 9)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface2))

                HStack(spacing: 10) {
                    if app.learningTrack == .ls100 {
                        Text(lsStarted ? "100LS 累计约 \(ls.overallHundredCount)/100 遍" : "100LS 五阶段：盲听→中文→英文→循环→百遍")
                            .font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    } else {
                        Text("\(sents.filter { !$0.changes.isEmpty }.count) 句含连读/音变提示")
                            .font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        app.toggleStudyMark(vid: course.id, section: sec.n)
                    } label: {
                        Label(isMarkedSec ? "取消在学" : "标记在学", systemImage: isMarkedSec ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.bordered).tint(isMarkedSec ? Theme.brandGreen : Theme.textSecondary)
                    .help(isMarkedSec ? "取消本节「正在学」标记" : "把本课第 \(sec.n) 节标记为「我现在在学」的章节")
                    Button("区间循环") { startSectionInterval(course, sec) }
                        .buttonStyle(.bordered).controlSize(.regular)
                        .help("以自由精听打开本节（保留全部句子字幕），配合区间循环工具磨耳朵")
                    Button {
                        app.startPractice(full: course, section: sec)
                    } label: {
                        Text(done ? "再练一遍" : (app.learningTrack == .sevenStep ? "七步跟读" : "练本节"))
                    }
                    .buttonStyle(.borderedProminent).tint(done ? Theme.primaryBlue : Theme.brandGreen)
                    .controlSize(.regular)
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(isMarkedSec ? Theme.brandGreen : (isLastStudiedSec ? Theme.orange.opacity(0.45) : Color.clear), lineWidth: isMarkedSec ? 2.2 : 1.2))
    }

    private func restRow(_ course: Video, _ sec: CourseSection) -> some View {
        let done = app.progress.isDone(course.id, sec.n)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("第 \(sec.n) 节 · \(sec.startLabel)–\(sec.endLabel)").font(.callout.weight(.medium))
                    if done { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Theme.teal) }
                }
                Text("\(sec.durationSec > 0 ? String(format: "%.0f", sec.durationSec) : "—")s · \(sec.wpm) wpm · 区间泛听")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("区间循环") { startSegmentOnly(course, sec) }.buttonStyle(.bordered)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 11).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.stroke))
    }

    private func startSectionInterval(_ course: Video, _ sec: CourseSection) {
        // 保留本节全部句子字幕进入自由精听，用户既可看字幕点句播放，也能用区间循环工具
        app.startPractice(full: course, section: sec, mode: .freeListen)
    }

    private func startRepairCaptions(_ course: Video) {
        repairingCaptions = true
        captionRepairText = "已提交字幕重校任务，正在优先拉取 YouTube 官方字幕并做词级对齐…"
        Task {
            do {
                let jobId = try await APIClient.shared.repairCaptions(app.baseURL, videoId: course.id)
                var done = false
                for _ in 0..<600 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if let j = try? await APIClient.shared.importJobStatus(app.baseURL, jobId: jobId) {
                        captionRepairText = j.message.isEmpty ? j.stage : j.message
                        if j.status == "done" {
                            done = true
                            captionRepairText = "字幕重校完成，正在刷新课程字幕…"
                            break
                        } else if j.status == "error" {
                            captionRepairText = "重校未完成：\(j.message)"
                            done = true
                            break
                        }
                    }
                }
                if done {
                    await app.refreshHealthAndCatalog()
                    app.courseCache.removeValue(forKey: course.id)
                    await app.openCourse(course, origin: app.detailOrigin)
                }
            } catch {
                captionRepairText = "重校字幕失败：\(error.localizedDescription)"
            }
            repairingCaptions = false
        }
    }

    private func startZhTranslation(_ course: Video) {
        zhGenerating = true
        zhStatusText = "正在调用本机模型离线翻译全课中文字幕（优先翻译当前未练小节）…"
        Task {
            do {
                let pri = nextSection(course)?.sentences.map { $0.text } ?? []
                var p = try await APIClient.shared.translateZh(app.baseURL, videoId: course.id, priorityTexts: pri)
                zhProgressModel = p.model
                zhStatusText = "全课中文字幕生成中：\(p.done)/\(max(1, p.total)) 句"
                while p.running {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if let q = try? await APIClient.shared.fetchZhProgress(app.baseURL, videoId: course.id) {
                        p = q
                        zhProgressModel = q.model.isEmpty ? zhProgressModel : q.model
                        zhStatusText = q.error.isEmpty ? "全课中文字幕生成中：\(q.done)/\(q.total) 句" : "翻译提示：\(q.error)"
                    } else { break }
                }
                zhStatusText = p.error.isEmpty
                    ? "全课中文字幕已更新（\(p.done)/\(p.total) 句），100LS 第2遍与字幕切换可直接查看。"
                    : "中文字幕部分完成（\(p.done)/\(p.total) 句）：\(p.error)"
                app.courseCache.removeValue(forKey: course.id)
                await app.openCourse(course, origin: app.detailOrigin)
            } catch {
                zhStatusText = "中文字幕生成失败（请确认 Ollama 已安装运行及翻译模型）：\(error.localizedDescription)"
            }
            zhGenerating = false
        }
    }

    private func startSegmentOnly(_ course: Video, _ sec: CourseSection) {
        let fullSec = CourseSection(id: sec.id, n: sec.n, startMs: sec.startMs, endMs: sec.endMs,
                              startLabel: sec.startLabel, endLabel: sec.endLabel, durationSec: sec.durationSec,
                              sentenceCount: sec.sentenceCount, wpm: sec.wpm, level: sec.level,
                              levelBasis: sec.levelBasis, difficulty: sec.difficulty, changes: sec.changes,
                              sentences: sec.sentences)
        app.startPractice(full: course, section: fullSec, mode: .freeListen)
    }
}
