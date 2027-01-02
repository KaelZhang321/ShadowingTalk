import SwiftUI
import ShadowCore

struct CourseDetailView: View {
    @EnvironmentObject var app: AppState
    @State private var searchText = ""
    @State private var filterMode = 0 // 0 全部 / 1 未练 / 2 已完成
    @State private var aiLessons: [AILessonCard] = []
    @State private var showCourseMap = false
    @State private var showRenameSheet = false
    @State private var localAudioTracks: [LocalVideoAudioTrackInfo] = []
    @State private var settingsSheetTab: Int? = nil
    @State private var sendingToPhone = false

    private struct SettingsTabItem: Identifiable {
        var tab: Int
        var id: Int { tab }
    }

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
                compactLiveStatusStrip(course)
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
            if course.isLocalVideo && !course.localVideoPath.isEmpty && FileManager.default.fileExists(atPath: course.localVideoPath) {
                localAudioTracks = await LocalVideoManager.inspectAudioTracks(url: URL(fileURLWithPath: course.localVideoPath))
            } else {
                localAudioTracks = []
            }
            if course.isLocalVideo {
                await app.refreshCloudSyncStatus(for: course)
            }
        }
        .onChange(of: app.courseCache[course.id]?.totalSentences) { _ in
            Task { aiLessons = (try? await APIClient.shared.fetchAILessons(app.baseURL, videoId: course.id)) ?? [] }
        }
        .onChange(of: app.enrichmentStatuses[course.id]?.lessonsDone) { _ in
            Task { aiLessons = (try? await APIClient.shared.fetchAILessons(app.baseURL, videoId: course.id)) ?? [] }
        }
        .sheet(isPresented: $showCourseMap) {
            CourseMapView(course: course)
                .environmentObject(app)
        }
        .sheet(isPresented: $showRenameSheet) {
            RenameCourseSheet(course: course)
                .environmentObject(app)
        }
        .sheet(item: Binding<SettingsTabItem?>(
            get: { settingsSheetTab.map { SettingsTabItem(tab: $0) } },
            set: { settingsSheetTab = $0?.tab }
        )) { item in
            CourseSettingsSheet(
                course: course,
                aiLessons: $aiLessons,
                localAudioTracks: localAudioTracks,
                initialTab: item.tab
            )
            .environmentObject(app)
        }
    }

    /// 仅在后台分段补齐运行中或本地视频文件丢失时，展示一行极简状态条；其余管理功能全部收进「课程设置」二级弹窗。
    @ViewBuilder
    private func compactLiveStatusStrip(_ course: Video) -> some View {
        let missingFile = course.isLocalVideo && (course.localVideoPath.isEmpty || !FileManager.default.fileExists(atPath: course.localVideoPath))
        let enrich = course.isLocalVideo ? app.enrichmentStatus(for: course) : nil
        if missingFile {
            SurfaceCard(padding: 11) {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.red)
                    Text("原视频文件未找到，请打开课程设置重新定位本地视频路径。")
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.red)
                    Spacer()
                    Button("前往重新定位") { settingsSheetTab = 2 }
                        .buttonStyle(.borderedProminent).tint(Theme.orange).controlSize(.small)
                }
            }
        } else if let st = enrich, st.isEnriching {
            SurfaceCard(padding: 11) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(st.summaryLabel.isEmpty ? "后台分段补齐中…" : st.summaryLabel)
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.heading)
                    Spacer()
                    ProgressView(value: st.progressFraction).frame(width: 110)
                    Button("暂停") {
                        Task { await app.controlEnrichment(videoId: course.id, action: "pause") }
                    }.buttonStyle(.bordered).controlSize(.small)
                    Button("分段管理") { settingsSheetTab = 0 }
                        .buttonStyle(.bordered).tint(Theme.primaryBlue).controlSize(.small)
                }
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
                    HStack(alignment: .top, spacing: 8) {
                        Text(course.title).font(.system(size: 23, weight: .heavy)).foregroundStyle(Theme.heading)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if course.isCustomImport {
                            Button {
                                showRenameSheet = true
                            } label: {
                                Label("改名", systemImage: "pencil")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(Theme.brandGreenDark)
                            .help("修改本地导入课程名称")
                        }
                        Button {
                            guard !sendingToPhone else { return }
                            sendingToPhone = true
                            Task {
                                defer { sendingToPhone = false }
                                do {
                                    let msg = try await SendToPhoneService.shared.send(
                                        course: course,
                                        aiLessons: aiLessons,
                                        accountServerBase: app.accountServerBase,
                                        accountToken: app.accountToken
                                    )
                                    app.showToast(msg)
                                } catch {
                                    app.showToast("发送到手机失败：\(error.localizedDescription)")
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if sendingToPhone {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "iphone.and.arrow.forward")
                                }
                                Text(sendingToPhone ? "发送中…" : "发送到手机")
                            }
                            .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(Theme.brandGreenDark)
                        .disabled(sendingToPhone)
                        .help("一键将本课字幕、连读标注、预置精讲与媒体上传到你的云端学习库，供 iPhone 离线跟读")
                        Button {
                            settingsSheetTab = 0
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "gearshape.fill")
                                Text("课程设置")
                                if course.isLocalVideo && localAudioTracks.count > 1 {
                                    Text("· \(localAudioTracks.count)轨")
                                        .foregroundStyle(Theme.orangeDeep)
                                }
                            }
                            .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(Theme.primaryBlueDark)
                        .help("打开课程设置：分段后台补齐（每 20 节）、音轨切换、字幕时间轴、智能预取与 AI 精讲学习卡管理")
                    }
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
                        if course.isLocalVideo {
                            let syncSt = app.cloudSyncStatus(for: course)
                            let badgeColor: Color = {
                                switch syncSt?.state {
                                case "synced": return Theme.brandGreen
                                case "syncing": return Theme.primaryBlue
                                case "outdated": return Theme.orange
                                case "failed": return Theme.red
                                default: return Theme.textSecondary
                                }
                            }()
                            Button {
                                settingsSheetTab = 2
                            } label: {
                                HStack(spacing: 4) {
                                    if syncSt?.isSyncing == true {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: syncSt?.isSynced == true ? "checkmark.icloud.fill" : (syncSt?.isFailed == true ? "exclamationmark.icloud.fill" : "icloud.and.arrow.up"))
                                            .font(.system(size: 10.5, weight: .bold))
                                    }
                                    Text(syncSt?.shortBadgeLabel ?? "未同步到云端")
                                        .font(.system(size: 11, weight: .bold))
                                }
                                .foregroundStyle(badgeColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(badgeColor.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                            .help("点击查看云端同步详情（仅同步视频 MD5、字幕、提取音频、AI 精讲卡与思维导图，绝不上传原视频）")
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
                    if course.isLocalVideo, let st = app.enrichmentStatus(for: course), (st.isEnriching || st.isPaused) {
                        Button("优先精讲") {
                            Task { await app.controlEnrichment(videoId: course.id, action: "prioritize_section", sectionN: sec.n) }
                        }
                        .buttonStyle(.bordered).tint(Theme.violet).controlSize(.small)
                        .help("优先把第 \(sec.n) 节排到后台 AI 语法精讲队列最前")
                    }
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

    private func startSegmentOnly(_ course: Video, _ sec: CourseSection) {
        let fullSec = CourseSection(id: sec.id, n: sec.n, startMs: sec.startMs, endMs: sec.endMs,
                              startLabel: sec.startLabel, endLabel: sec.endLabel, durationSec: sec.durationSec,
                              sentenceCount: sec.sentenceCount, wpm: sec.wpm, level: sec.level,
                              levelBasis: sec.levelBasis, difficulty: sec.difficulty, changes: sec.changes,
                              sentences: sec.sentences)
        app.startPractice(full: course, section: fullSec, mode: .freeListen)
    }
}

/// 本地导入课程重命名弹窗（课程详情页 & 书架右键菜单共用）
struct RenameCourseSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let course: Video
    @State private var draftTitle: String
    @State private var saving = false
    @FocusState private var fieldFocused: Bool

    init(course: Video) {
        self.course = course
        _draftTitle = State(initialValue: course.title)
    }

    private var sanitized: String? {
        LocalVideoPolicy.sanitizeCourseTitle(draftTitle)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("修改课程名称", systemImage: "pencil.line")
                    .font(.system(size: 17, weight: .heavy)).foregroundStyle(Theme.heading)
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(.borderless)
            }
            Text("修改后将同步更新书架列表、课程详情、本地缓存与思维导图标题；原视频文件与已生成的字幕精讲不受影响。")
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("请输入新的课程名称（最多 120 字）", text: $draftTitle)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 14))
                .focused($fieldFocused)
                .onSubmit { submit() }

            HStack {
                Text("\(draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).count) / 120")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                Spacer()
                Button("取消") { dismiss() }.toyOutline(Theme.textSecondary, fontSize: 12.5)
                Button(saving ? "保存中…" : "保存名称") { submit() }
                    .toyPrimary(Theme.brandGreen, fontSize: 12.5)
                    .disabled(saving || sanitized == nil || sanitized == course.title)
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear { fieldFocused = true }
    }

    private func submit() {
        guard !saving, let clean = sanitized, clean != course.title else { return }
        saving = true
        Task {
            let ok = await app.renameCustomCourse(course: course, newTitle: clean)
            saving = false
            if ok { dismiss() }
        }
    }
}

/// 本地视频切换单音轨并重新识别字幕弹窗（解决多语种 MP4 默认抓错中文轨或旧版混音导致字幕全错位）
struct LocalVideoAudioTrackSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let course: Video
    @State private var tracks: [LocalVideoAudioTrackInfo]
    @State private var selectedTrackID: Int32 = 0
    @State private var autoReEnrich = true
    @State private var running = false
    @State private var progress: Double = 0
    @State private var stageText = ""
    @State private var detailText = ""
    @State private var errorMessage = ""
    @StateObject private var preview = LocalVideoTrackPreviewPlayer()

    init(course: Video, initialTracks: [LocalVideoAudioTrackInfo]) {
        self.course = course
        _tracks = State(initialValue: initialTracks)
        let saved = course.audioTrackID > 0 ? Int32(course.audioTrackID) : nil
        let rec = initialTracks.first(where: \.isLikelyEnglish)?.id
            ?? saved
            ?? initialTracks.first?.id
            ?? 0
        _selectedTrackID = State(initialValue: rec)
    }

    private var videoURL: URL { URL(fileURLWithPath: course.localVideoPath) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tracks.count > 1 ? "切换英语音轨并重新识别字幕" : "重新识别本地视频字幕")
                        .font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("无需重新复制原视频：系统将仅导出选定的单一音轨为跟读音频，并重新执行 Parakeet ANE 离线识别与精准对齐。")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if !running {
                    Button("关闭") { dismiss() }.toyOutline(Theme.textSecondary, fontSize: 12)
                }
            }

            if tracks.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在读取视频音轨列表…").font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                }
                .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if tracks.count > 1 {
                        Text("检测到 \(tracks.count) 条音轨（如国语/粤语/英语）。请先点右侧「试听 8 秒」听辨哪一条是英语原声，再选中该音轨开始重建：")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.orangeDeep)
                    }
                    ForEach(tracks) { track in
                        let isSelected = (selectedTrackID == track.id)
                        let isPlaying = (preview.playingTrackID == track.id)
                        let isLoading = (preview.loadingTrackID == track.id)
                        HStack(spacing: 10) {
                            Button {
                                selectedTrackID = track.id
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                                        .font(.system(size: 15))
                                        .foregroundStyle(isSelected ? Theme.brandGreen : Theme.textSecondary)
                                    Text(track.displayLabel)
                                        .font(.system(size: 12.5, weight: isSelected ? .bold : .medium))
                                        .foregroundStyle(Theme.heading)
                                    if course.audioTrackID > 0 && Int32(course.audioTrackID) == track.id {
                                        BrandBadge(text: "当前课程音轨", color: Theme.primaryBlue)
                                    } else if track.isLikelyEnglish {
                                        BrandBadge(text: "推荐英语", color: Theme.brandGreen)
                                    } else if track.isDefaultEnabled {
                                        BrandBadge(text: "视频默认轨", color: Theme.textSecondary)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(running)

                            Button {
                                preview.togglePreview(videoURL: videoURL, trackID: track.id)
                            } label: {
                                HStack(spacing: 4) {
                                    if isLoading {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: isPlaying ? "stop.fill" : "speaker.wave.2.fill")
                                            .font(.system(size: 11))
                                    }
                                    Text(isLoading ? "读取中…" : (isPlaying ? "停止试听" : "试听 8 秒"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(isPlaying ? Theme.red : Theme.primaryBlue)
                            .controlSize(.small)
                            .disabled(running)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(isSelected ? Theme.greenTint : Theme.softGray.opacity(0.45))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(isSelected ? Theme.brandGreen : Color.clear, lineWidth: 1.5)
                        )
                    }
                }
            }

            if !preview.errorMessage.isEmpty {
                Text(preview.errorMessage).font(.system(size: 12)).foregroundStyle(Theme.red)
            }

            Toggle("字幕重建完成后自动在后台重新生成中文字幕与逐句语法精讲", isOn: $autoReEnrich)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .disabled(running)

            if running {
                SurfaceCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(stageText.isEmpty ? "正在重建…" : stageText)
                                .font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.heading)
                            Spacer()
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                        }
                        ProgressView(value: progress)
                        if !detailText.isEmpty {
                            Text(detailText).font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).lineLimit(2)
                        }
                    }
                }
            }

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.red.opacity(0.08)))
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .toyOutline(Theme.textSecondary, fontSize: 12.5)
                    .disabled(running)
                Button(running ? "正在切换并识别…" : "应用选中音轨并重新识别字幕") {
                    startRebuild()
                }
                .toyPrimary(Theme.brandGreen, fontSize: 13)
                .disabled(running || selectedTrackID <= 0)
            }
        }
        .padding(22)
        .frame(width: 580)
        .task {
            if tracks.isEmpty {
                let loaded = await LocalVideoManager.inspectAudioTracks(url: videoURL)
                tracks = loaded
                if selectedTrackID <= 0 {
                    selectedTrackID = loaded.first(where: \.isLikelyEnglish)?.id
                        ?? (course.audioTrackID > 0 ? Int32(course.audioTrackID) : nil)
                        ?? loaded.first?.id
                        ?? 0
                }
            }
        }
        .onDisappear { preview.stop() }
    }

    private func startRebuild() {
        guard !running, selectedTrackID > 0 else { return }
        preview.stop()
        running = true
        errorMessage = ""
        progress = 0.04
        stageText = "准备切换单音轨…"
        detailText = "正在暂停旧的后台补齐任务并准备重新提取音轨…"

        let vid = course.id
        let chosenTrack = Int(selectedTrackID)
        let shouldEnrich = autoReEnrich

        Task {
            // 先停止旧的后台补齐，避免与新字幕重建并发写盘
            await app.controlEnrichment(videoId: vid, action: "pause")
            let payload: [String: Any] = [
                "videoId": vid,
                "engine": "whisper",
                "tasks": ["subtitles"],
                "audioTrackID": chosenTrack,
                "restartEnrichment": shouldEnrich,
            ]
            let jid = await NativeMaterialStudio.shared.startRegenerate(payload: payload)

            while true {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard let job = await NativeMaterialStudio.shared.getJob(id: jid) else { break }
                await MainActor.run {
                    progress = max(progress, job.progress)
                    stageText = job.stage
                    detailText = job.message
                }
                if job.status == "done" {
                    await MainActor.run {
                        app.courseCache.removeValue(forKey: vid)
                    }
                    await app.refreshHealthAndCatalog()
                    if let refreshed = await NativeCorpusStore.shared.fullVideo(id: vid, youtubeReachable: false) {
                        await MainActor.run {
                            app.courseCache[vid] = refreshed
                            app.detailCourse = refreshed
                            app.showToast("已切换单音轨并重建 \(refreshed.totalSentences) 句精准字幕")
                        }
                    }
                    await app.refreshEnrichmentStatuses()
                    await MainActor.run {
                        running = false
                        dismiss()
                    }
                    return
                } else if job.status == "error" {
                    await MainActor.run {
                        running = false
                        errorMessage = job.message.isEmpty ? "重新识别字幕失败" : job.message
                    }
                    return
                }
            }
            await MainActor.run {
                running = false
                errorMessage = "任务状态丢失，请重试"
            }
        }
    }
}
