import SwiftUI
import AppKit
import ShadowCore

/// 课程设置二级弹窗：统一收纳「分段后台补齐 / 智能预取（已合并）」「音轨切换与字幕时间轴」「AI 精讲学习卡与本地文件管理」，
/// 让课程详情页聚焦学习目录本身，不再被 4 张管理卡片占据首屏。
struct CourseSettingsSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let courseID: String
    let fallbackCourse: Video
    @Binding var aiLessons: [AILessonCard]
    let localAudioTracks: [LocalVideoAudioTrackInfo]

    @State private var selectedTab: Int
    @State private var showAudioTrackSheet = false
    @State private var showLessonCards = false
    @State private var regenSheetMode: Int? = nil // 0 常规重生成 / 1 仅 AI 精讲卡
    @State private var confirmDeleteLocal = false
    @State private var syncingToServer = false
    @State private var checkingCloudSync = false
    @State private var repairingCaptions = false
    @State private var captionRepairText = ""
    @State private var zhGenerating = false
    @State private var zhStatusText = ""
    @State private var zhProgressModel = ""

    private struct RegenModeItem: Identifiable {
        var mode: Int
        var id: Int { mode }
    }

    init(course: Video, aiLessons: Binding<[AILessonCard]>, localAudioTracks: [LocalVideoAudioTrackInfo], initialTab: Int = 0) {
        self.courseID = course.id
        self.fallbackCourse = course
        self._aiLessons = aiLessons
        self.localAudioTracks = localAudioTracks
        self._selectedTab = State(initialValue: initialTab)
    }

    /// 始终读取最新课程对象，确保分段补齐/换轨/改名进度实时刷新。
    private var course: Video {
        if let d = app.detailCourse, d.id == courseID { return d }
        if let c = app.courseCache[courseID] { return c }
        return fallbackCourse
    }

    private var totalSents: Int {
        let s = CourseDirectory.sentenceCount(course.sections)
        return s > 0 ? s : course.totalSentences
    }

    private var zhReady: Int {
        CourseDirectory.zhReadyCount(course.sections)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Theme.borderGray)
            tabBar
            Divider().overlay(Theme.borderGray)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case 0:
                        enrichmentAndPrefetchTab
                    case 1:
                        audioTrackAndTimelineTab
                    default:
                        lessonsAndFilesTab
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 760, height: 640)
        .background(Theme.warmCardBg.opacity(0.4))
        .onChange(of: app.enrichmentStatuses[courseID]?.lessonsDone) { _ in
            Task {
                aiLessons = (try? await APIClient.shared.fetchAILessons(app.baseURL, videoId: courseID)) ?? aiLessons
            }
        }
        .sheet(isPresented: $showAudioTrackSheet) {
            LocalVideoAudioTrackSheet(course: course, initialTracks: localAudioTracks)
                .environmentObject(app)
        }
        .sheet(isPresented: $showLessonCards) {
            AILessonCardsSheet(cards: aiLessons, courseTitle: course.title)
        }
        .sheet(item: Binding<RegenModeItem?>(
            get: { regenSheetMode.map { RegenModeItem(mode: $0) } },
            set: { regenSheetMode = $0?.mode }
        )) { item in
            RegenerateMaterialSheet(course: course, initialLessonsOnly: item.mode == 1)
                .environmentObject(app)
        }
        .confirmationDialog("删除本地视频课程「\(course.title)」", isPresented: $confirmDeleteLocal, titleVisibility: .visible) {
            Button("仅移除课程记录（保留视频文件）") {
                Task {
                    let ok = await app.deleteLocalCourse(course: course, deleteVideoFile: false)
                    if ok { dismiss() }
                }
            }
            if !course.localVideoPath.isEmpty && FileManager.default.fileExists(atPath: course.localVideoPath) {
                Button("同时删除视频副本（释放 \(LocalVideoPolicy.formatByteSize(course.fileSizeBytes))）", role: .destructive) {
                    Task {
                        let ok = await app.deleteLocalCourse(course: course, deleteVideoFile: true)
                        if ok { dismiss() }
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅移除课程记录会保留文件夹中的原视频文件；删除视频副本不会影响你上传前原始位置的源文件。")
        }
    }

    // MARK: - 顶栏与标签栏

    private var headerBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.brandGreen.opacity(0.14))
                    .frame(width: 38, height: 38)
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.brandGreenDark)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("课程设置").font(.system(size: 19, weight: .heavy)).foregroundStyle(Theme.heading)
                Text("\(course.title) · 共 \(course.sections.count) 节 / \(totalSents) 句")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer()
            Button("完成") { dismiss() }
                .toyPrimary(Theme.brandGreen, fontSize: 12.5)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color.white)
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            tabPill(0, title: course.isLocalVideo ? "分段补齐（每 20 节）" : "学习素材与智能预取", icon: "bolt.horizontal.circle.fill")
            tabPill(1, title: course.isLocalVideo ? "音轨与字幕时间轴" : "字幕时间轴与重生成", icon: "waveform.and.magnifyingglass")
            tabPill(2, title: course.isLocalVideo ? "AI 精讲卡与云端同步" : "AI 精讲学习卡", icon: "sparkles.rectangle.stack.fill")
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.9))
    }

    private func tabPill(_ idx: Int, title: String, icon: String) -> some View {
        let active = selectedTab == idx
        return Button {
            selectedTab = idx
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 12.5, weight: active ? .bold : .semibold))
                .foregroundStyle(active ? Color.white : Theme.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(active ? Theme.brandGreen : Theme.softGray.opacity(0.65))
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 0：分段后台补齐 / 智能预取（已合并）

    @ViewBuilder
    private var enrichmentAndPrefetchTab: some View {
        if course.isLocalVideo {
            localSegmentedEnrichmentCard
            SurfaceCard(padding: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill").foregroundStyle(Theme.primaryBlue)
                    Text("本地视频的音轨已离线保存在本机，原「智能预取」已合并进上方「分段后台补齐」统一管理，不再重复拉取网络音频或私自触发全课翻译。")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            CoursePrefetchCardView(course: course, prefetch: app.prefetch)
                .environmentObject(app)
        }
    }

    private var localSegmentedEnrichmentCard: some View {
        let st = app.enrichmentStatus(for: course)
        let batches = LocalVideoPolicy.enrichmentBatches(totalSections: course.sections.count, batchSize: LocalVideoPolicy.defaultEnrichmentBatchSize)
        let isRunning = st?.isEnriching ?? false
        let isComplete = st?.isComplete ?? false
        let zhDoneCount = st?.zhDone ?? zhReady
        let zhTotalCount = max(st?.zhTotal ?? 0, totalSents)
        let lsDoneCount = st?.lessonsDone ?? aiLessons.count
        let lsTotalCount = max(st?.lessonsTotal ?? 0, totalSents)

        return SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    if isRunning {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: isComplete ? "checkmark.seal.fill" : (st?.needsAI == true ? "sparkles" : "square.stack.3d.up.fill"))
                            .font(.system(size: 20))
                            .foregroundStyle(isComplete ? Theme.brandGreen : (st?.needsAI == true ? Theme.amber : Theme.violet))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(st?.summaryLabel.isEmpty == false ? st!.summaryLabel : "按每 20 节分段补齐中文字幕与 AI 精讲")
                                .font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.heading)
                            if isComplete {
                                BrandBadge(text: "全课已就绪", color: Theme.brandGreen)
                            } else if isRunning, let st, st.hasActiveRange {
                                BrandBadge(text: "运行中 \(st.rangeLabel)", color: Theme.primaryBlue)
                            }
                        }
                        Text("中文字幕 \(zhDoneCount)/\(zhTotalCount) 句 · 逐句语法精讲卡 \(lsDoneCount)/\(lsTotalCount) 张 · 思维导图已就绪")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                        if let err = st?.lastError, !err.isEmpty, !isComplete {
                            Text(err).font(.caption2).foregroundStyle(Theme.orangeDeep)
                        }
                    }
                    Spacer()

                    if isRunning {
                        Button("暂停补齐") {
                            Task { await app.controlEnrichment(videoId: course.id, action: "pause") }
                        }
                        .buttonStyle(.bordered).tint(Theme.red).controlSize(.small)
                    } else if st?.needsAI == true {
                        Button("去配置 AI") {
                            dismiss()
                            app.selection = .settings
                        }
                        .buttonStyle(.borderedProminent).tint(Theme.amber).controlSize(.small)
                    } else if !isComplete {
                        Button("全部补齐") {
                            Task { await app.controlEnrichment(videoId: course.id, action: "enrich_all") }
                        }
                        .buttonStyle(.bordered).tint(Theme.violet).controlSize(.small)
                        .help("一次性顺序补齐全课剩余所有小节（耗时较长，建议按下方每 20 节分段按需补齐）")
                    }
                }

                if let st, !isComplete {
                    ProgressView(value: st.progressFraction)
                }

                Divider().overlay(Theme.borderGray)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("分段批量补齐（点击任意区间，仅补齐该 20 节的中文与逐句精讲）")
                            .font(.system(size: 12.5, weight: .bold)).foregroundStyle(Theme.heading)
                        Spacer()
                        Text("共 \(batches.count) 批 · 每批最多 20 节")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }

                    let readyLessonStarts = Set(aiLessons.filter {
                        !$0.grammar.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || !$0.sound.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || !$0.tip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }.map(\.startMs))

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 10)], spacing: 10) {
                        ForEach(batches) { batch in
                            batchTile(batch, status: st, readyLessonStarts: readyLessonStarts)
                        }
                    }
                }
            }
        }
    }

    private func batchTile(_ batch: LocalVideoPolicy.EnrichmentSectionBatch, status st: EnrichmentStatus?, readyLessonStarts: Set<Int>) -> some View {
        let prog = LocalVideoPolicy.batchProgress(
            for: course.sections, readyLessonStartMs: readyLessonStarts,
            startSection: batch.startSection, endSection: batch.endSection
        )
        let isBatchDone = prog.sectionsTotal > 0 && prog.sectionsDone >= prog.sectionsTotal
        let isThisRunning = (st?.isEnriching == true)
            && ((st?.rangeStartSection == batch.startSection && st?.rangeEndSection == batch.endSection)
                || (st?.hasActiveRange == false && (st?.currentSection ?? 0) >= batch.startSection && (st?.currentSection ?? 0) <= batch.endSection))

        let borderColor: Color = isThisRunning ? Theme.primaryBlue : (isBatchDone ? Theme.brandGreen.opacity(0.6) : Theme.borderGray)
        let bgColor: Color = isThisRunning ? Theme.primaryBlue.opacity(0.08) : (isBatchDone ? Theme.greenTint : Color.white)

        return Button {
            if isThisRunning {
                Task { await app.controlEnrichment(videoId: course.id, action: "pause") }
            } else if !isBatchDone {
                Task {
                    await app.controlEnrichment(
                        videoId: course.id,
                        action: "enrich_range",
                        sectionN: batch.startSection,
                        startSection: batch.startSection,
                        endSection: batch.endSection
                    )
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(batch.label)
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(Theme.heading)
                    Spacer()
                    if isThisRunning {
                        ProgressView().controlSize(.mini)
                    } else if isBatchDone {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.brandGreen)
                    } else {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.violet)
                    }
                }
                HStack {
                    Text(isThisRunning ? "补齐中（点此暂停）" : (isBatchDone ? "已全部就绪" : "点击补齐本段"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isThisRunning ? Theme.primaryBlueDark : (isBatchDone ? Theme.brandGreenDark : Theme.textSecondary))
                    Spacer()
                    Text("\(prog.sectionsDone)/\(prog.sectionsTotal) 节")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(bgColor))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(borderColor, lineWidth: isThisRunning ? 1.8 : 1.1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 1：音轨切换与字幕时间轴

    @ViewBuilder
    private var audioTrackAndTimelineTab: some View {
        if course.isLocalVideo {
            localAudioTrackCard
        }
        subtitleTimelineCard
    }

    private var localAudioTrackCard: some View {
        let pathExists = !course.localVideoPath.isEmpty && FileManager.default.fileExists(atPath: course.localVideoPath)
        return SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(Theme.orange.opacity(0.14)).frame(width: 36, height: 36)
                        Image(systemName: "waveform.badge.magnifyingglass")
                            .font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.orangeDeep)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("视频音轨与离线重新识别").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                            if localAudioTracks.count > 1 {
                                BrandBadge(text: "多音轨 (\(localAudioTracks.count))", color: Theme.orange)
                            }
                            if course.audioTrackID > 0 {
                                BrandBadge(text: "当前轨 ID \(course.audioTrackID)", color: Theme.primaryBlue)
                            }
                        }
                        Text(localAudioTracks.count > 1
                             ? "检测到多语种音轨，可试听 8 秒辨别英语原声并一键重导播放音频与精准对齐字幕。"
                             : "可从原视频重新执行 Parakeet CoreML ANE 离线语音识别与精准时间轴切句。")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button(localAudioTracks.count > 1 ? "试听并切换音轨" : "重新识别字幕") {
                        showAudioTrackSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(localAudioTracks.count > 1 ? Theme.orange : Theme.primaryBlue)
                    .disabled(!pathExists)
                }
                if !pathExists {
                    Text("原视频文件未找到，请先在「AI 精讲卡与文件」标签页中重新定位视频文件。")
                        .font(.caption).foregroundStyle(Theme.red)
                }
            }
        }
    }

    private var subtitleTimelineCard: some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        Circle().fill(Theme.greenTint).frame(width: 36, height: 36)
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 18)).foregroundStyle(Theme.brandGreen)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("全文 \(course.sections.count) 节均有逐句英文字幕与词级时间轴（共 \(totalSents) 句）")
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                        Text(course.restSections.isEmpty
                             ? "所有小节统一支持点句即播、查词、连读标注与「\(app.learningTrack.fullTitle)」练习。"
                             : "上方小节均有完整逐句字幕；底部另有 \(course.restSections.count) 个纯音频泛听区间。")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    Button {
                        regenSheetMode = 0
                    } label: {
                        Label("重新生成学习素材", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.primaryBlue)

                    Button {
                        startZhTranslation()
                    } label: {
                        Label(zhGenerating ? "正在生成中文字幕…" : (zhReady >= totalSents && totalSents > 0 ? "中文字幕已全课就绪" : "补全全课中文字幕"),
                              systemImage: zhReady >= totalSents && totalSents > 0 ? "character.bubble.fill" : "globe")
                    }
                    .buttonStyle(.bordered)
                    .disabled(zhGenerating)

                    if course.isCustomImport && !course.isLocalVideo {
                        Button {
                            startRepairCaptions()
                        } label: {
                            Label(repairingCaptions ? "正在重校字幕…" : "重新获取并重校字幕", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered).disabled(repairingCaptions)
                    }
                    Spacer()
                }

                if course.isCustomImport {
                    HStack(spacing: 8) {
                        BrandBadge(text: course.captionVersion >= 2 ? "已词级对齐 v\(course.captionVersion)" : (course.captionsKind.isEmpty ? "字幕源待确认" : course.captionsKind),
                                   color: course.captionVersion >= 2 ? Theme.brandGreen : Theme.amber)
                        Text(course.isLocalVideo
                             ? "本地视频：采用单音轨无压缩 16k PCM + VAD + Parakeet CoreML ANE 词级对齐与波谷切句。"
                             : "自定义导入课：优先 YouTube 人工 CC 词级对齐；无官方字幕时自动离线语音识别。")
                            .font(.caption).foregroundStyle(.secondary)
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

    // MARK: - Tab 2：AI 精讲学习卡与本地文件管理

    @ViewBuilder
    private var lessonsAndFilesTab: some View {
        SurfaceCard(padding: 16) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Theme.violet.opacity(0.15)).frame(width: 38, height: 38)
                    Image(systemName: "sparkles.rectangle.stack.fill").font(.system(size: 18)).foregroundStyle(Theme.violet)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(aiLessons.isEmpty ? "暂未生成 AI 精讲学习卡" : "AI 精讲学习卡已就绪")
                            .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                        BrandBadge(text: "\(aiLessons.count) / \(totalSents) 张", color: Theme.violet)
                    }
                    Text("包含逐句释义、语法拆解、发音要点与跟读技巧，已随课程素材一起缓存。")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button("生成更多 / 重生成") { regenSheetMode = 1 }
                    .buttonStyle(.bordered)
                if !aiLessons.isEmpty {
                    Button("查看全部精讲卡") { showLessonCards = true }
                        .buttonStyle(.borderedProminent).tint(Theme.violet)
                }
            }
        }

        if course.isLocalVideo {
            localCloudSyncCard
            localFileCard
        }
    }

    private var localCloudSyncCard: some View {
        let syncSt = app.cloudSyncStatus(for: course)
        let isSyncing = syncingToServer || (syncSt?.isSyncing == true)
        let state = syncSt?.state ?? "not_synced"
        let pillColor: Color = {
            switch state {
            case "synced": return Theme.brandGreen
            case "syncing": return Theme.primaryBlue
            case "outdated": return Theme.orange
            case "failed": return Theme.red
            default: return Theme.textSecondary
            }
        }()
        let lastTimeText: String = {
            let ts = syncSt?.lastSyncedAt ?? 0
            return ts > 0 ? "最近同步：\(CourseLibraryData.relativeTimeLabel(Double(ts)))" : "尚未同步到云端"
        }()

        return SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(pillColor.opacity(0.14)).frame(width: 38, height: 38)
                        if isSyncing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: state == "synced" ? "checkmark.icloud.fill" : (state == "failed" ? "exclamationmark.icloud.fill" : "icloud.and.arrow.up.fill"))
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(pillColor)
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("云端同步状态").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                            BrandBadge(text: isSyncing ? "同步中…" : (syncSt?.shortBadgeLabel ?? "未同步到云端"), color: pillColor)
                            Text(lastTimeText).font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Text("仅上传视频文件 MD5 + 基于视频生成的学习内容（英中字幕、提取的 .m4a 跟读音频、AI 精讲卡、思维导图），绝不上传原始视频文件。")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }

                // 5 项同步明细清单
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                    syncCheckItem(
                        title: "视频 MD5 指纹",
                        detail: course.videoMd5.count == 32 ? "\(course.videoMd5.prefix(12))…（不传原视频）" : "同步时自动计算",
                        ok: course.videoMd5.count == 32
                    )
                    syncCheckItem(
                        title: "英中字幕与时间轴",
                        detail: (syncSt?.syncedSentences ?? 0) > 0
                            ? "云端 \(syncSt!.syncedSentences) 句 · 中文 \(syncSt!.syncedZhDone) 句"
                            : "尚未同步（本地 \(totalSents) 句）",
                        ok: (syncSt?.syncedSentences ?? 0) > 0 && state == "synced"
                    )
                    syncCheckItem(
                        title: "跟读音频（.m4a）",
                        detail: (syncSt?.hasAudio == true)
                            ? "已同步 \(LocalVideoPolicy.formatByteSize(syncSt?.audioSizeBytes ?? 0))"
                            : "尚未同步",
                        ok: syncSt?.hasAudio == true
                    )
                    syncCheckItem(
                        title: "AI 精讲学习卡",
                        detail: (syncSt?.syncedLessonsDone ?? 0) > 0
                            ? "云端已存 \(syncSt!.syncedLessonsDone) 张（本地 \(aiLessons.count) 张）"
                            : "尚未同步（本地 \(aiLessons.count) 张）",
                        ok: (syncSt?.syncedLessonsDone ?? 0) > 0 && (syncSt?.syncedLessonsDone ?? 0) >= aiLessons.count
                    )
                    syncCheckItem(
                        title: "课程思维导图",
                        detail: (syncSt?.hasMindMap == true) ? "已同步至云端" : "尚未同步",
                        ok: syncSt?.hasMindMap == true
                    )
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.softGray.opacity(0.45)))

                if let msg = syncSt?.stageMessage, !msg.isEmpty {
                    HStack(spacing: 6) {
                        if isSyncing { ProgressView().controlSize(.mini) }
                        Text(msg)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(state == "failed" ? Theme.red : (state == "outdated" ? Theme.orangeDeep : Theme.primaryBlueDark))
                    }
                }

                HStack(spacing: 10) {
                    Button(isSyncing ? "同步中…" : (state == "synced" ? "重新同步" : "立即同步到服务器")) {
                        syncingToServer = true
                        Task {
                            _ = await app.syncLocalVideoToServer(videoId: course.id)
                            syncingToServer = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(state == "synced" ? Theme.brandGreen : Theme.primaryBlue)
                    .disabled(isSyncing || checkingCloudSync)

                    Button(checkingCloudSync ? "检查中…" : "检查云端状态") {
                        checkingCloudSync = true
                        Task {
                            await app.refreshCloudSyncStatus(for: course)
                            checkingCloudSync = false
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isSyncing || checkingCloudSync)

                    Spacer()
                }
            }
        }
        .task(id: course.id) {
            await app.refreshCloudSyncStatus(for: course)
        }
    }

    private func syncCheckItem(title: String, detail: String, ok: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 13))
                .foregroundStyle(ok ? Theme.brandGreen : Theme.textSecondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.heading)
                Text(detail).font(.system(size: 11)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
        }
    }

    private var localFileCard: some View {
        let pathExists = !course.localVideoPath.isEmpty && FileManager.default.fileExists(atPath: course.localVideoPath)
        return SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: pathExists ? "film.stack.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(pathExists ? Theme.violet : Theme.red)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("本地原视频文件（仅存本机，不上传云端）").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                            if !course.videoCodec.isEmpty { BrandBadge(text: course.videoCodec, color: Theme.violet) }
                            if course.videoWidth > 0 && course.videoHeight > 0 {
                                BrandBadge(text: "\(course.videoWidth)×\(course.videoHeight)", color: Theme.teal)
                            }
                            if course.fileSizeBytes > 0 {
                                BrandBadge(text: LocalVideoPolicy.formatByteSize(course.fileSizeBytes), color: Theme.primaryBlue)
                            }
                            if !pathExists {
                                BrandBadge(text: "原视频文件未找到", color: Theme.red)
                            }
                        }
                        Text(course.localVideoPath.isEmpty ? "未记录视频文件路径" : course.localVideoPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(pathExists ? Theme.textSecondary : Theme.red)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    if pathExists {
                        Button("在 Finder 中显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: course.localVideoPath)])
                        }.buttonStyle(.bordered)
                    }
                    Button(pathExists ? "更换路径" : "重新定位视频") {
                        pickRelinkVideoFile()
                    }.buttonStyle(.bordered).tint(pathExists ? Theme.primaryBlueDark : Theme.orange)

                    Spacer()

                    Button("删除课程…", role: .destructive) {
                        confirmDeleteLocal = true
                    }.buttonStyle(.bordered).tint(Theme.red)
                }
            }
        }
    }

    // MARK: - 动作辅助

    private func pickRelinkVideoFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedFileTypes = ["mp4", "mov", "m4v"]
        panel.message = "重新定位本地视频文件「\(course.title)」"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { _ = await app.relinkLocalVideo(course: course, newURL: url) }
    }

    private func startRepairCaptions() {
        repairingCaptions = true
        captionRepairText = "已提交字幕重校任务，正在优先拉取官方字幕并做词级对齐…"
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

    private func startZhTranslation() {
        zhGenerating = true
        zhStatusText = "正在调用本机模型离线翻译全课中文字幕…"
        Task {
            do {
                let pri = course.sections.first(where: { !app.progress.isDone(course.id, $0.n) })?.sentences.map(\.text) ?? []
                var p = try await APIClient.shared.translateZh(app.baseURL, videoId: course.id, priorityTexts: pri)
                zhProgressModel = p.model
                zhStatusText = "全课中文字幕生成中：\(p.done)/\(max(1, p.total)) 句"
                for _ in 0..<240 {
                    if !p.running { break }
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    if let q = try? await APIClient.shared.fetchZhProgress(app.baseURL, videoId: course.id) {
                        p = q
                        zhProgressModel = q.model
                        zhStatusText = q.error.isEmpty ? "全课中文字幕生成中：\(q.done)/\(q.total) 句" : "翻译提示：\(q.error)"
                    } else { break }
                }
                zhStatusText = p.error.isEmpty
                    ? "全课中文字幕已更新（\(p.done)/\(p.total) 句）。"
                    : "中文字幕部分完成（\(p.done)/\(p.total) 句）：\(p.error)"
                app.courseCache.removeValue(forKey: course.id)
                await app.openCourse(course, origin: app.detailOrigin)
            } catch {
                zhStatusText = "中文字幕生成失败（请确认 Ollama 或大模型配置）：\(error.localizedDescription)"
            }
            zhGenerating = false
        }
    }
}
