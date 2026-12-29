import SwiftUI
import ShadowCore

/// 跟读工作台（对齐参考 pad_landscape_player_screen.dart / ab-loop.jpg）：
/// 隐藏全局侧栏；顶部 PlayerTopBar；左 2/3 深色圆角舞台（顶部胶囊 + 中央字幕与绿圆播放键 + 底部毛玻璃控制条）
/// + 课程目录横滑卡；右 1/3 圆角 24「逐句精听」白面板（单句 / 完整 / 精讲）。
struct PracticeView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: PracticeSession
    @ObservedObject private var player: SegmentPlayer
    @ObservedObject private var recorder: MicRecorder
    @ObservedObject private var urlPreview: SegmentPlayer
    @ObservedObject private var previewPlayer: AudioPreviewPlayer
    @StateObject private var videoSync: VideoSyncController

    @State private var mosaicOn = AppSettings.bool("shadow.mosaicOn", default: true)
    @State private var mosaicHeight = AppSettings.double("shadow.mosaicHeightPct", default: 0.15)
    @State private var liaisonMarksOn = AppSettings.bool("shadow.liaisonMarksOn", default: true)
    @State private var segmentDrillGlossOn = AppSettings.bool("shadow.segmentDrillGlossOn", default: true)

    @State private var levels: [Int] = Array(repeating: 3, count: 40)
    @State private var queueFilter = ""
    @State private var locateNonce = 0
    @State private var showAllSections = false
    @State private var scoreExpanded = false
    @State private var onlyChangesFilter = false
    @State private var popMode = false
    @State private var popSub = false
    @State private var popFont = false
    @State private var popSpeed = false
    @State private var popLoop = false
    @State private var highlightedRowIdx: Int? = nil
    @State private var showCourseMap = false

    private static let speedPresets: [Double] = [0.6, 0.7, 0.8, 0.9, 1.0, 1.15, 1.3, 1.5]

    init(session: PracticeSession) {
        _session = ObservedObject(wrappedValue: session)
        _player = ObservedObject(wrappedValue: session.player)
        _recorder = ObservedObject(wrappedValue: session.recorder)
        _urlPreview = ObservedObject(wrappedValue: session.urlPreview)
        _previewPlayer = ObservedObject(wrappedValue: session.preview)
        _videoSync = StateObject(wrappedValue: VideoSyncController(session: session))
    }

    var body: some View {
        GeometryReader { geo in
            let availW = geo.size.width - 28 * 2 - 22
            let leftW = max(480, availW * (2.0 / 3.0))

            VStack(spacing: 0) {
                playerTopBar

                HStack(alignment: .top, spacing: 22) {
                    leftColumn
                        .frame(width: leftW)
                    rightPanel
                        .frame(width: max(320, geo.size.width - leftW - 78))
                }
                .padding(.horizontal, 28)
                .padding(.top, 10)
                .padding(.bottom, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .onDisappear { session.preview.stop() }
        .onReceive(recorder.$level) { lv in
            if session.recorder.isRecording {
                levels.append(lv)
                if levels.count > 40 { levels.removeFirst() }
            }
        }
        .onChange(of: player.loadError) { err in
            if !err.isEmpty { session.notifyPlayerLoadError(err) }
        }
        .onChange(of: recorder.isRecording) { rec in
            // MicRecorder 到达 30s 上限自动停止时，也走正常结束出分流程，避免卡片卡在录音态
            if !rec, session.P.recording { session.finishRecordingAndScore() }
        }
        .sheet(item: $session.selectedWord) { ctx in
            WordCardSheet(ctx: ctx, session: session)
        }
        .sheet(isPresented: $session.showLoopSheet) { LoopSheet(session: session) }
        .sheet(isPresented: $session.aiSheetOpen) { AISentenceSheet(session: session) }
        .sheet(isPresented: $session.summaryOpen) { SummarySheet(session: session) }
        .sheet(isPresented: $showAllSections) { AllSectionsSheet(session: session) }
        .sheet(isPresented: $showCourseMap) {
            CourseMapView(course: session.course, practiceSession: session)
                .environmentObject(app)
        }
        .onChange(of: session.P.s) { _ in session.revealedStartMs = nil }
    }

    // MARK: - PlayerTopBar（参考 player_top_bar.dart）

    private var playerTopBar: some View {
        HStack(spacing: 12) {
            Button {
                app.exitPracticeToShelf()
            } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.brandGreenDark)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.borderGray, lineWidth: 1.2))
            }
            .buttonStyle(.plain)
            .help("返回小节列表")

            VStack(alignment: .leading, spacing: 2) {
                Text(session.mode == .ls100 ? "100LS 听说训练空间" : (session.mode == .sevenStep ? "七步影子跟读空间" : "自由精听空间"))
                    .font(.system(size: 10.5, weight: .heavy))
                    .foregroundStyle(session.mode == .ls100 ? Theme.brandGreenDark : Color(hex: 0x64748B))
                Text(session.course.title)
                    .font(.system(size: 19, weight: .heavy))
                    .foregroundStyle(Theme.heading)
                    .lineLimit(1)
            }
            .frame(maxWidth: 320, alignment: .leading)

            if session.fullCourseMode {
                Text("完整全课 · 不分小节")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(Theme.violet))
            } else {
                Text("第 \(String(format: "%02d", session.section.n)) 集")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Theme.greenText)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(Color(hex: 0xECFDF5)))
            }

            if session.fullCourseMode {
                Menu {
                    Button("从头开始学习整课") { session.restartFullCourseFromBeginning() }
                    Divider()
                    Button("退出整课模式，按当前句回到对应小节") { session.exitFullCourseMode() }
                } label: {
                    Label("整课 \(session.P.s + 1)/\(session.sentences.count) 句", systemImage: "ellipsis.circle")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Theme.violet)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(Theme.violet.opacity(0.1)))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("全课是一个完整学习单元：共 \(session.sentences.count) 句，时间轴覆盖完整视频；点击可重练或回到单节模式")
            }

            let isFav = app.courseLibrary.isFavorite(session.course.id)
            let markedSec = app.courseLibrary.markedSection(for: session.course.id) ?? 0
            Button {
                app.toggleFavoriteCourse(session.course.id)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isFav ? Theme.amber : Theme.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(isFav ? Theme.yellow.opacity(0.14) : Color.white))
                    .overlay(Circle().strokeBorder(Theme.stroke, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help(isFav ? "已收藏本课，点击取消收藏" : "收藏本课（收藏后首页优先展示）")

            if !session.fullCourseMode {
            Button {
                app.toggleStudyMark(vid: session.course.id, section: session.section.n)
            } label: {
                Label(markedSec == session.section.n ? "正在学这节" : (markedSec > 0 ? "标到这节" : "标记在学"),
                      systemImage: markedSec == session.section.n ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(markedSec == session.section.n ? Color.white : Theme.brandGreenDark)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Capsule().fill(markedSec == session.section.n ? Theme.brandGreen : Theme.greenTint.opacity(0.6)))
                    .overlay(Capsule().strokeBorder(Theme.brandGreen.opacity(0.3), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help(markedSec == session.section.n
                  ? "本节已被标记为「我现在在学」，点击取消标记"
                  : "把本课第 \(session.section.n) 节标记为「我现在在学」\(markedSec > 0 ? "（当前标记在第 \(markedSec) 节，点击改标到本节）" : "")")
            }

            Spacer(minLength: 8)

            // 全站唯一学习模式：只在首页右上角选择，练习页仅显示当前模式徽章，不出现另一种模式切换器
            HStack(spacing: 6) {
                Image(systemName: session.mode == .ls100 ? "waveform.and.mic" : (session.mode == .sevenStep ? "list.number" : "waveform"))
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                Text(ModePolicy.topBarBadgeTitle(sessionMode: session.mode, globalTrack: app.learningTrack))
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Capsule().fill(Theme.greenTint))
            .overlay(Capsule().strokeBorder(Theme.brandGreen.opacity(0.28), lineWidth: 1))
            .help("当前学习模式固定为「\(app.learningTrack.title)」。如需更换，请回首页右上角切换。")

            Button {
                session.rightTab = 1
                app.showToast("已切换到右侧「完整」全文阅读页签")
            } label: {
                Label("全文阅读", systemImage: "book.pages")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(session.rightTab == 1 ? Theme.brandGreenDark : Theme.heading)
            }
            .buttonStyle(.plain)

            Menu {
                Button("一键跟读姿势（盲听+循环+0.75x）") { session.toggleShadowPose() }
                Button("思维导图 / 时间轴大纲") { showCourseMap = true }
                Button("悬浮迷你播放器") { FloatingMiniPlayerController.shared.toggle(app: app) }
                Divider()
                Button("Prompt 自定义卡片库") { app.showPromptLibrarySheet = true }
                Button("全库例句搜索") { app.showExampleSearchSheet = true }
                Button("今日跟读战报卡") { app.showReportCardSheet = true }
                Button("导出本段跟读留白音频包") { exportDrillFromPractice() }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                    .frame(width: 30, height: 30).background(Circle().fill(Theme.greenTint))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("更多学习工具：跟读姿势、导图大纲、悬浮小窗、Prompt 库、例句搜索、战报卡与练习音频导出")

            Button {
                app.selection = .guide
            } label: {
                Label("怎么学", systemImage: "lightbulb.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.heading)
            }
            .buttonStyle(.plain)

            Button {
                app.showToast("今日学习 \(app.progress.todayMinutes()) 分钟 · 已练 \(app.progress.scores.filter { $0.date == Dates.ymd(Dates.today()) }.count) 次评分 · 收藏短语 \(app.phraseBook.size) 条")
            } label: {
                Image(systemName: "timer")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.heading)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .help("今日学习统计")
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    // MARK: - 左列：深色舞台 + 课程目录横条

    // 新版三层练习布局：上方原视频（含可调高度马赛克遮罩）→ 中间小方块字幕卡 → 最下方全部操作区
    private var leftColumn: some View {
        VStack(spacing: 10) {
            VideoStageView(session: session, controller: videoSync, mosaicOn: $mosaicOn, mosaicHeight: $mosaicHeight)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)

            compactSubtitleCard

            bottomControlArea

            episodeStrip
        }
    }

    private func exportDrillFromPractice() {
        let slice = session.sentences.dropFirst(session.P.s).prefix(30)
        let items: [[String: Any]] = slice.map { ["startMs": $0.startMs, "endMs": $0.endMs, "text": $0.text, "zh": $0.zh] }
        guard !items.isEmpty else { app.showToast("当前没有可导出的字幕句"); return }
        app.showToast("正在导出跟读留白音频包…")
        Task {
            do {
                let res = try await APIClient.shared.exportDrill(app.localEngine.baseURL.isEmpty ? app.baseURL : app.localEngine.baseURL, vid: session.course.id, items: items)
                app.showToast("已导出练习音频与字幕到引擎 exports 目录")
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: res.m4a)])
            } catch {
                app.showToast("导出失败：\(error.localizedDescription)")
            }
        }
    }

    private var compactSubtitleCard: some View {
        let s = session.displaySentence
        let poseRevealed = (s != nil) && session.revealedStartMs != nil && session.revealedStartMs == s?.startMs
        let showText = session.subMode != .hidden || poseRevealed
        let absElapsed = player.currentAbsMs - Double(session.subtitleDelayMs) - Double(s?.startMs ?? 0)
        let activeWord = (player.isPlaying && showText) ? (s?.wordIndexAt(elapsedMs: absElapsed) ?? -1) : -1

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(sentencesLabel)
                    .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.brandGreenDark)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Theme.greenTint))
                Button { session.togglePhraseSelectionMode() } label: {
                    Label(session.phraseSelection.modeEnabled ? "退出选短语" : "选短语", systemImage: "text.badge.plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(session.phraseSelection.modeEnabled ? Color.white : Theme.primaryBlueDark)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Capsule().fill(session.phraseSelection.modeEnabled ? Theme.primaryBlue : Color(hex: 0xEFF6FF)))
                }
                .buttonStyle(.plain)
                .help("开启后点句首与句尾两个词框出连续多词短语；单点仍查单词（也可按住 Shift 连点）")
                Text(session.lapLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let soe = session.currentSOEResult {
                    Button {
                        session.rightTab = 0
                        scoreExpanded = true
                        locateNonce += 1
                    } label: {
                        Label("SOE \(soe.overallInt) 分 · \(soe.grade)", systemImage: "star.circle.fill")
                            .font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Theme.heading)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Theme.yellow))
                    }.buttonStyle(.plain)
                } else if let sc = session.lastScore {
                    Button {
                        session.rightTab = 0
                        scoreExpanded = true
                        locateNonce += 1
                    } label: {
                        Label(sc.valid ? "\(sc.total) 分" : sc.grade, systemImage: "star.circle.fill")
                            .font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Theme.heading)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Theme.yellow))
                    }.buttonStyle(.plain)
                }
            }

            HStack(alignment: .center, spacing: 10) {
                if let s {
                    if showText {
                        if session.subMode == .chinese {
                            if s.zh.isEmpty {
                                zhSubtitleWaitingBlock
                            } else {
                                Text(s.zh)
                                    .font(.system(size: min(22, max(15, session.fontSize * 0.72)), weight: .bold))
                                    .foregroundStyle(Theme.heading)
                                    .lineLimit(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            let isDrill = session.mode == .ls100 && session.ls100Progress.lsStage == .segmentDrill
                            let showWordGloss = session.subMode == .gloss || (session.subMode == .english && isDrill && segmentDrillGlossOn)
                            let fontSize: CGFloat = showWordGloss
                                ? min(18, max(14.5, (s.words.count > 18 ? 13.5 : session.fontSize * 0.62)))
                                : min(19, max(14, (s.words.count > 22 ? 14 : session.fontSize * 0.64)))
                            ScrollView(.vertical, showsIndicators: false) {
                                LiaisonSubtitleView(
                                    sentence: s,
                                    deck: app.deck,
                                    showGloss: showWordGloss,
                                    showLiaison: liaisonMarksOn,
                                    fontSize: fontSize,
                                    activeWord: activeWord,
                                    collectedForms: app.srsDeck.collectedSurfaceForms,
                                    selectedIndices: session.phraseSelection.sentenceIndex == session.displaySentenceIndex ? session.phraseSelection.indices : [],
                                    onTapWord: { raw, idx in
                                        session.handleWordTap(raw, wordIdx: idx, sentIdx: session.displaySentenceIndex, sentence: s)
                                    },
                                    onTapPhrase: { phrase in
                                        session.selectedWord = WordCardContext(raw: phrase, ctxS: s, ctxSi: session.displaySentenceIndex, ctxWi: 0)
                                    }
                                )
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(maxHeight: showWordGloss ? 126 : 76)
                        }
                    } else if session.shadowPoseActive {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("跟读姿势进行中 · 盲听遮罩 + 单句循环 + 0.75x", systemImage: "headphones")
                                .font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.greenTint)
                            Text("手动改语速、字幕或循环任一设置会自动退出姿势并恢复其余项")
                                .font(.system(size: 11)).foregroundStyle(Color(hex: 0x94A3B8))
                            Button { session.revealCurrentTemporarily() } label: {
                                Label("临时揭晓本句（切句后自动重遮）", systemImage: "eye.fill")
                                    .font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.stageBg)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Capsule().fill(Theme.greenTint))
                            }.buttonStyle(.plain)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.mode == .ls100 && session.lsPhase == .speak ? "盲跟复述阶段 · 字幕暂隐（可在设置中开「跟读亮字幕」）" : "字幕已隐藏 · 专注听声音与节奏")
                                .font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.textSecondary)
                            Text("本句 \(s.words.count) 词 · \(String(format: "%.1f", Double(s.durMs) / 1000.0)) 秒 · 点右侧眼睛图标或按 C 临时查看")
                                .font(.system(size: 11)).foregroundStyle(Color(hex: 0x94A3B8))
                        }
                    }
                } else {
                    Text("本小节为无逐句字幕区间泛听，下方操作区可循环播放整段区间。")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 4)

                VStack(spacing: 6) {
                    Button { session.toggleCc() } label: {
                        Image(systemName: session.subMode == .hidden ? "eye.slash.fill" : "eye.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(session.subMode == .hidden ? Theme.textSecondary : Theme.brandGreenDark)
                            .frame(width: 32, height: 30)
                            .background(RoundedRectangle(cornerRadius: 9).fill(session.subMode == .hidden ? Theme.softGray : Theme.greenTint))
                    }.buttonStyle(.plain).help("显示 / 隐藏字幕 (C)")
                    Button { session.startShadowRecording(playOriginalFirst: true) } label: {
                        Image(systemName: session.P.recording ? "stop.circle.fill" : "mic.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(width: 32, height: 30)
                            .background(RoundedRectangle(cornerRadius: 9).fill(session.P.recording ? Theme.red : Theme.brandGreen))
                    }.buttonStyle(.plain).help("听原声后跟读录音评分 (S)")
                }
            }

            // 底部：连读颜色图例 + 快捷开关（替代旧的「词义参考：……」灰字行）
            if showText, session.subMode != .chinese, session.subMode != .hidden {
                HStack(spacing: 8) {
                    LiaisonLegendBar(compact: true, showGloss: session.subMode == .gloss || (session.mode == .ls100 && session.ls100Progress.lsStage == .segmentDrill && segmentDrillGlossOn))
                    Spacer(minLength: 4)
                    if session.mode == .ls100 && session.ls100Progress.lsStage == .segmentDrill {
                        Button { segmentDrillGlossOn.toggle() } label: {
                            Text(segmentDrillGlossOn ? "词下中文：开" : "词下中文：关")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(segmentDrillGlossOn ? Theme.brandGreenDark : Theme.textSecondary)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Capsule().fill(segmentDrillGlossOn ? Theme.greenTint : Theme.softGray))
                        }
                        .buttonStyle(.plain)
                        .help("第4步片段循环：切换是否在英文单词正下方显示中文短释义")
                    }
                    Button { liaisonMarksOn.toggle() } label: {
                        Text(liaisonMarksOn ? "连读标注：开" : "连读标注：关")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(liaisonMarksOn ? Color(hex: 0x7C5CBF) : Theme.textSecondary)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Capsule().fill(liaisonMarksOn ? Color(hex: 0xF1EDFA) : Theme.softGray))
                    }
                    .buttonStyle(.plain)
                    .help("显示 / 关闭绿浪线连读、紫线变音、红字母不完全爆破与绿词重读标注")
                }
            } else if session.subMode == .chinese, !session.zhProgressText.isEmpty {
                Text(session.zhProgressText).font(.system(size: 10)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            if session.phraseSelection.count > 0, let cur = session.displaySentence {
                PhraseSelectionBar(session: session, sentence: cur)
            }
        }
        .onChange(of: session.displaySentenceIndex) { _ in
            session.phraseSelection.clearSelection()
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .frame(minHeight: 132, idealHeight: 156, maxHeight: 228)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            (session.waitingForZhSubtitles || session.shouldHoldZhPlayback) ? Theme.orangeAccent.opacity(0.55) : Color(hex: 0xE2E8F0),
            lineWidth: (session.waitingForZhSubtitles || session.shouldHoldZhPlayback) ? 1.5 : 1))
        .shadow(color: Color(hex: 0x0F172A).opacity(0.05), radius: 10, y: 4)
    }

    private var zhSubtitleWaitingBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                if session.zhWaitError.isEmpty {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 14)).foregroundStyle(Theme.orangeAccent)
                }
                Text(session.zhWaitError.isEmpty ? "中文字幕准备中 · 字幕未齐前视频暂不播放" : "中文字幕生成遇到问题")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(session.zhWaitError.isEmpty ? Theme.brandGreenDark : Color(hex: 0xB45309))
                Text("\(session.sectionZhReadyCount)/\(session.section.sentences.count) 句")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Theme.greenTint))
            }
            Text(session.zhWaitError.isEmpty
                 ? (session.zhProgressText.isEmpty ? "正在优先翻译当前小节中文字幕，就绪后自动开始第2遍播放。" : session.zhProgressText)
                 : session.zhWaitError)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { session.startZhTranslationAndPolling(forceRetry: true) } label: {
                    Label("重试翻译", systemImage: "arrow.clockwise").font(.system(size: 10.5, weight: .bold))
                }
                .buttonStyle(.plain).foregroundStyle(Theme.primaryBlueDark)
                Button { session.playZhAnywayIgnoringSubtitles() } label: {
                    Text("不等字幕，直接播放本节 ›").font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Color.white)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(Theme.brandGreen))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sentencesLabel: String {
        session.sentences.isEmpty ? "区间泛听" : (session.rangeDisplayIdx != nil ? "跟播第 \(session.displaySentenceIndex + 1)/\(session.sentences.count) 句 · \(Fmt.fmtMs(session.displaySentence?.startMs ?? 0))" : "第 \(session.P.s + 1)/\(session.sentences.count) 句 · \(Fmt.fmtMs(session.curSentence?.startMs ?? 0))")
    }

    private var bottomControlArea: some View {
        VStack(spacing: 7) {
            if session.waitingForOriginalVideo {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("原视频画面准备中 · 画面出来后自动播放，不会先响声音")
                        .font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("不等画面，先听声音") { session.playIgnoringOriginalVideoGate() }
                        .toyOutline(Theme.brandGreenDark, fontSize: 10.5)
                    Button("取消等待") { session.pausePlayback() }
                        .buttonStyle(.plain).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.greenTint))
            }
            if session.recorder.isRecording || player.isPreparing {
                stageRecordingBar
            } else if session.streamPreparing && !session.streamReady {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在在线取流（首次约 3–10 秒）…").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                }
            } else if session.streamFailed != nil && !session.streamReady {
                streamFailBanner
            }

            if session.mode == .ls100 {
                ls100ControlPanel
            } else if session.mode == .sevenStep && !session.sentences.isEmpty {
                sevenStepOverlayStrip
            }

            stageControlBar
        }
    }

    private var ls100ControlPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                ForEach(LS100Stage.allCases, id: \.rawValue) { st in
                    let active = session.ls100Progress.lsStage == st
                    Button {
                        session.enterLS100Stage(st.rawValue, autoplay: st != .enSubtitle)
                    } label: {
                        Text(st.shortTitle)
                            .font(.system(size: 11, weight: active ? .heavy : .semibold))
                            .foregroundStyle(active ? Color.white : Theme.textPrimary)
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .background(Capsule().fill(active ? Theme.brandGreenDark : Theme.softGray))
                    }
                    .buttonStyle(.plain)
                    .help(st.title + "：" + st.desc)
                }
                Spacer(minLength: 2)

                if session.ls100Progress.lsStage == .segmentDrill {
                    Menu {
                        ForEach([1, 3, 5, 10, 30], id: \.self) { n in
                            Button("每句循环 \(n) 遍") { session.setLS100SegmentTarget(n) }
                        }
                    } label: {
                        Text("每句 \(session.ls100Progress.segmentTarget) 遍 ▾")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                            .padding(.horizontal, 9).padding(.vertical, 6)
                            .background(Capsule().fill(Theme.greenTint))
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                } else if session.ls100Progress.lsStage == .blindHundred {
                    Menu {
                        ForEach([97, 50, 100, 200], id: \.self) { n in
                            Button("盲跟目标 \(n) 遍") { session.setLS100TargetPasses(n) }
                        }
                    } label: {
                        Text("目标 \(session.ls100Progress.targetPasses) 遍 ▾")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                            .padding(.horizontal, 9).padding(.vertical, 6)
                            .background(Capsule().fill(Theme.greenTint))
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                if session.ls100Progress.lsStage != .blindHundred, let next = LS100Stage(rawValue: session.ls100Progress.lsStage.rawValue + 1) {
                    Button { session.advanceLS100ToNextStage() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.right.circle.fill").font(.system(size: 14, weight: .bold))
                            Text("下一阶段：\(next.shortTitle)").font(.system(size: 13, weight: .heavy))
                        }
                    }
                    .buttonStyle(ToyButtonStyle(color: Theme.brandGreen, shadowColor: Theme.brandGreenDark,
                                               hPad: 14, vPad: 9, depth: 4, fontSize: 13))
                    .help("进入下一阶段：\(next.title)（当前：\(session.ls100Progress.lsStage.shortTitle)）")
                }
            }

            // 阶段完成 / 本句循环达标时的醒目横幅 CTA
            if session.ls100Progress.lsStage != .blindHundred,
               let next = LS100Stage(rawValue: session.ls100Progress.lsStage.rawValue + 1),
               (session.lsPhase == .done || (session.ls100Progress.lsStage == .segmentDrill && session.ls100Progress.drillPasses(si: session.P.s) >= session.ls100Progress.segmentTarget)) {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.ls100Progress.lsStage == .segmentDrill ? "本句已达到循环目标遍数，练得很扎实！" : "本阶段已完成一轮！")
                            .font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                        Text("下一步进入「\(next.shortTitle)」：\(next.title)")
                            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button { session.advanceLS100ToNextStage() } label: {
                        HStack(spacing: 5) {
                            Text("进入下一阶段：\(next.shortTitle)").font(.system(size: 13.5, weight: .heavy))
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .heavy))
                        }
                    }
                    .buttonStyle(ToyButtonStyle(color: Color(hex: 0x16A34A), shadowColor: Color(hex: 0x15803D),
                                               hPad: 16, vPad: 10, depth: 4, fontSize: 13.5))
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0xDCFCE7)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(hex: 0x22C55E), lineWidth: 1.4))
            }

            switch session.ls100Progress.lsStage {
            case .segmentDrill:
                HStack(spacing: 10) {
                    let done = session.ls100Progress.drillPasses(si: session.P.s)
                    Text("本句 \(done)/\(session.ls100Progress.segmentTarget) 遍")
                        .font(.system(size: 11.5, weight: .heavy, design: .rounded)).foregroundStyle(Theme.brandGreenDark)
                    ProgressView(value: min(Double(session.ls100Progress.segmentTarget), Double(done)),
                                 total: Double(max(1, session.ls100Progress.segmentTarget)))
                        .tint(Theme.brandGreen).frame(width: 110)
                    if session.lsPhase == .speak {
                        HStack(spacing: 4) {
                            Image(systemName: "mic.fill").font(.system(size: 10)).foregroundStyle(Theme.red)
                            Text("开口中 \(String(format: "%.1fs", session.lsSpeakRemaining))")
                                .font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.red)
                        }
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Capsule().fill(Theme.red.opacity(0.12)))
                    }
                    Spacer(minLength: 4)
                    Toggle("自动留白", isOn: Binding(
                        get: { session.ls100Progress.autoSpeakWindow },
                        set: { session.setLS100AutoSpeakWindow($0) }
                    )).toggleStyle(.checkbox).font(.system(size: 11)).fixedSize()
                    Toggle("跟读亮字幕", isOn: Binding(
                        get: { session.ls100Progress.showSubtitleOnSpeak },
                        set: { session.setLS100ShowSubOnSpeak($0) }
                    )).toggleStyle(.checkbox).font(.system(size: 11)).fixedSize()
                    Button("重练本句") { session.resetCurrentLSSentence() }
                        .buttonStyle(.plain).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                }
            case .blindHundred:
                HStack(spacing: 10) {
                    let p = session.ls100Progress
                    Text("盲跟 \(p.blindPassCount)/\(p.targetPasses) 遍")
                        .font(.system(size: 11.5, weight: .heavy, design: .rounded)).foregroundStyle(Theme.brandGreenDark)
                    ProgressView(value: Double(p.blindPassCount), total: Double(max(1, p.targetPasses)))
                        .tint(Theme.brandGreen).frame(width: 120)
                    Text("百遍进度约 \(p.overallHundredCount)/100")
                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 4)
                    Toggle("自动连播刷遍", isOn: $session.autoRepeatBlind)
                        .toggleStyle(.checkbox).font(.system(size: 11)).fixedSize()
                    Button(session.subMode == .hidden ? "核对一句" : "藏起字幕") {
                        session.setSubMode(session.subMode == .hidden ? .english : .hidden)
                    }.toyOutline(Theme.brandGreenDark, fontSize: 10.5)
                }
            case .zhSubtitle:
                HStack(spacing: 8) {
                    Image(systemName: session.waitingForZhSubtitles || session.shouldHoldZhPlayback ? "pause.circle.fill" : "globe")
                        .font(.system(size: 11)).foregroundStyle(session.waitingForZhSubtitles ? Theme.orangeAccent : Theme.primaryBlueDark)
                    Text(session.zhProgressText.isEmpty ? "中文字幕仅显示中文（英文隐藏）；首次进入自动调用本机模型离线翻译，字幕齐后自动播放" : session.zhProgressText)
                        .font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    Spacer(minLength: 4)
                    if session.shouldHoldZhPlayback || session.waitingForZhSubtitles {
                        Button("不等字幕直接播放") { session.playZhAnywayIgnoringSubtitles() }
                            .buttonStyle(.plain).font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Theme.orangeAccent)
                    }
                    Button("刷新中文字幕") { session.startZhTranslationAndPolling(forceRetry: true) }
                        .buttonStyle(.plain).font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                }
            case .enSubtitle:
                HStack(spacing: 10) {
                    Text(LS100Stage.enSubtitle.desc)
                        .font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    Spacer(minLength: 4)
                    Button { session.aiDeepAnalysis() } label: {
                        Label("AI 深解本句", systemImage: "sparkles").font(.system(size: 11, weight: .bold))
                    }.toyPrimary(Theme.brandGreen, shadow: Theme.brandGreenDark, fontSize: 11)
                }
            case .blindPass:
                Text(LS100Stage.blindPass.desc)
                    .font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary).lineLimit(2)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(hex: 0xF4FAEE)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.brandGreen.opacity(0.35), lineWidth: 1))
    }

    // MARK: - 舞台控制条与步骤浮条

    private var sevenStepOverlayStrip: some View {
        let steps = session.P.quick ? Steps.QUICK_STEPS : Array(0..<7)
        return HStack(spacing: 5) {
            ForEach(Array(steps.enumerated()), id: \.element) { pos, stepIdx in
                let isCur = session.P.step == stepIdx
                let done = pos < (session.P.quick ? max(0, Steps.quickIndex(session.P.step)) : session.P.step)
                Button { session.jumpToStep(stepIdx) } label: {
                    HStack(spacing: 4) {
                        ZStack {
                            Circle().fill(isCur ? Color.white.opacity(0.25) : (done ? Theme.brandGreen : Color.white.opacity(0.14)))
                                .frame(width: 17, height: 17)
                            Text(done && !isCur ? "✓" : "\(pos + 1)").font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(isCur || done ? Color.white : Color.white.opacity(0.8))
                        }
                        Text(session.P.quick ? Steps.QUICK_NAMES[pos] : Steps.shortName(stepIdx))
                            .font(.system(size: 10.5, weight: isCur ? .bold : .medium))
                            .foregroundStyle(isCur ? Color.white : Color.white.opacity(0.78))
                    }
                    .padding(.horizontal, 7).padding(.vertical, 5)
                    .background(Capsule().fill(isCur ? Theme.brandGreen : Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(Steps.HINT[stepIdx])
            }
            Spacer(minLength: 4)
            Button {
                session.toggleQuickMode()
            } label: {
                Text(session.P.quick ? "快练开" : "快练")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(session.P.quick ? Theme.brandGreenDark : Color.white)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Capsule().fill(session.P.quick ? Theme.brandGreen : Color.white.opacity(0.14)))
            }.buttonStyle(.plain)
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.38)))
    }

    private var stageControlBar: some View {
        VStack(spacing: 8) {
            if session.abA != nil {
                StageABRows(session: session, player: player)
            }

            StageScrubBar(session: session, player: player)

            HStack(spacing: 8) {
                // 左：上一句 / 播放·暂停 / 下一句 白圆钮（中间圆钮随播放状态实时切换播放/暂停图标；重听保留 R 快捷键）
                let transportActive = player.isPlaying || (player.isPreparing && session.P.playing)
                circleWhiteBtn(icon: "backward.end.fill", help: "上一句 (←)") { session.prevSentence() }
                circleWhiteBtn(icon: ModePolicy.transportCenterIcon(isPlaying: transportActive),
                               help: transportActive ? "暂停（空格）· 重听当前句按 R" : "播放 / 继续（空格）",
                               fontSize: 14.5) {
                    if transportActive { session.pausePlayback() } else { session.togglePlay() }
                }
                circleWhiteBtn(icon: "forward.end.fill", help: "下一句 (→)") { session.nextSentence() }

                Spacer(minLength: 4)

                // 字幕胶囊：严格按当前学习路线与理论阶段提供字幕选项（互斥另一种模式的字幕规则）
                Button { popSub.toggle() } label: {
                    controlPillLabel(icon: session.subMode.icon,
                                     text: session.subMode == .chinese ? "中文" : (session.subMode == .gloss ? "词下" : (session.subMode == .hidden ? "字幕关" : "英文")),
                                     active: session.subMode != .hidden)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $popSub, arrowEdge: .top) {
                    popMenuContent(width: 216) {
                        if session.mode == .ls100 {
                            switch session.ls100Progress.lsStage {
                            case .blindPass:
                                popItem("无字幕盲听（第1遍理论要求）", icon: "eye.slash", checked: session.subMode == .hidden) { session.setSubMode(.hidden); popSub = false }
                                popItem("临时亮英文核对", icon: "text.alignleft", checked: session.subMode == .english) { session.setSubMode(.english); popSub = false }
                            case .zhSubtitle:
                                popItem("中文字幕（第2遍只开中文）", icon: "globe", checked: session.subMode == .chinese) { session.setSubMode(.chinese); popSub = false }
                                popItem("隐藏字幕", icon: "eye.slash", checked: session.subMode == .hidden) { session.setSubMode(.hidden); popSub = false }
                            case .enSubtitle:
                                popItem("英文字幕（本阶段理论）", icon: "text.alignleft", checked: session.subMode == .english) { session.setSubMode(.english); popSub = false }
                                popItem("逐词上下对照（词下中文）", icon: "character.book.closed", checked: session.subMode == .gloss) { session.setSubMode(.gloss); popSub = false }
                                popItem("隐藏字幕", icon: "eye.slash", checked: session.subMode == .hidden) { session.setSubMode(.hidden); popSub = false }
                            case .segmentDrill:
                                popItem("词下中文对照（一词一中文）", icon: "character.book.closed.fill", checked: session.subMode == .english && segmentDrillGlossOn) { segmentDrillGlossOn = true; session.setSubMode(.english); popSub = false }
                                popItem("纯英文字幕（不带词下中文）", icon: "text.alignleft", checked: session.subMode == .english && !segmentDrillGlossOn) { segmentDrillGlossOn = false; session.setSubMode(.english); popSub = false }
                                popItem("词下释义（辅助精学）", icon: "book.pages", checked: session.subMode == .gloss) { session.setSubMode(.gloss); popSub = false }
                                popItem("隐藏字幕", icon: "eye.slash", checked: session.subMode == .hidden) { session.setSubMode(.hidden); popSub = false }
                            case .blindHundred:
                                popItem("关字幕复诵（第5步理论要求）", icon: "eye.slash", checked: session.subMode == .hidden) { session.setSubMode(.hidden); popSub = false }
                                popItem("核对一句（临时亮英文）", icon: "text.alignleft", checked: session.subMode == .english) { session.setSubMode(.english); popSub = false }
                            }
                        } else {
                            popItem("英文原文 (C)", icon: "text.alignleft", checked: session.subMode == .english) { session.setSubMode(.english); popSub = false }
                            popItem("词下释义 (G)", icon: "character.book.closed", checked: session.subMode == .gloss) { session.setSubMode(.gloss); popSub = false }
                            popItem("隐藏字幕", icon: "eye.slash", checked: session.subMode == .hidden) { session.setSubMode(.hidden); popSub = false }
                        }
                        Divider().padding(.vertical, 2)
                        HStack(spacing: 6) {
                            Image(systemName: "clock.arrow.2.circlepath").font(.system(size: 11)).foregroundStyle(Theme.textSecondary).frame(width: 16)
                            Text("字幕偏移").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                            Spacer(minLength: 2)
                            Button("-0.1s") { session.adjustSubtitleDelay(by: -100) }.toyOutline(fontSize: 10)
                            Text(String(format: "%+.1fs", Double(session.subtitleDelayMs) / 1000.0))
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced)).frame(width: 44, alignment: .center)
                            Button("+0.1s") { session.adjustSubtitleDelay(by: 100) }.toyOutline(fontSize: 10)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        popItem(session.autoAdvanceSentence ? "连续通读已开（播完接下一句）" : "开启连续通读（逐句停关闭）", icon: "forward.frame", checked: session.autoAdvanceSentence) {
                            session.setAutoAdvanceSentence(!session.autoAdvanceSentence)
                        }
                    }
                }

                // 字号胶囊
                Button { popFont.toggle() } label: {
                    Text("Aa").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $popFont, arrowEdge: .top) {
                    popMenuContent(width: 168) {
                        popItem("缩小字号 A-") { session.adjustFontSize(-2); popFont = false }
                        popItem("放大字号 A+") { session.adjustFontSize(2); popFont = false }
                        popItem("默认字号") { session.fontSize = app.prefs.fontSize; popFont = false }
                    }
                }

                // 语速胶囊
                Button { popSpeed.toggle() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill").font(.system(size: 10)).foregroundStyle(Theme.primaryBlueDark)
                        Text(String(format: "%.2gx", session.speed)).font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $popSpeed, arrowEdge: .top) {
                    popMenuContent(width: 156) {
                        ForEach(Self.speedPresets, id: \.self) { (v: Double) in
                            let isCurSpeed: Bool = abs(Double(session.speed) - v) < 0.01
                            let label = String(format: "%.2gx 倍速", v)
                            Button {
                                session.setSpeed(Float(v))
                                popSpeed = false
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isCurSpeed ? "checkmark.circle.fill" : "bolt.fill")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(isCurSpeed ? Theme.brandGreen : Theme.textSecondary)
                                        .frame(width: 16)
                                    Text(label)
                                        .font(.system(size: 12.5, weight: isCurSpeed ? .bold : .medium))
                                        .foregroundStyle(isCurSpeed ? Theme.brandGreenDark : Theme.textPrimary)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // 循环胶囊（品牌绿玩具立体按钮）
                Button { popLoop.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "repeat").font(.system(size: 11, weight: .bold))
                        Text(session.abLoopOn || session.loopCurrentSentence ? "循环中" : "循环").font(.system(size: 12, weight: .heavy))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: 12).fill(Theme.brandGreenDark).offset(y: 3)
                            RoundedRectangle(cornerRadius: 12).fill(Theme.brandGreen)
                        }
                    )
                }
                .buttonStyle(.plain)
                .padding(.bottom, 3)
                .popover(isPresented: $popLoop, arrowEdge: .top) {
                    popMenuContent(width: 238) {
                        popItem(session.canUseSentenceLoopTools ? (session.loopCurrentSentence ? "单句循环已开" : "开启单句循环") : "单句循环（第3/4步可用）",
                                icon: session.canUseSentenceLoopTools ? "repeat.1" : "lock.fill",
                                checked: session.loopCurrentSentence) {
                            session.toggleSingleLoopTool()
                            popLoop = false
                        }
                        popItem(session.abLoopOn ? "退出 AB 区间循环 (A)" : "开启当前句 AB 循环 (A)", icon: "repeat", checked: session.abLoopOn) {
                            session.toggleABLoop(); popLoop = false
                        }
                        Divider().padding(.vertical, 2)
                        popItem("以当前播放头设 A ([)", icon: "a.circle") { session.markPlayheadAsA(); popLoop = false }
                        popItem("以当前播放头设 B (])", icon: "b.circle") { session.markPlayheadAsB(); popLoop = false }
                        popItem("选择句子区间循环…", icon: "text.badge.checkmark", checked: session.isSelectingLoopRange) {
                            session.beginLoopSelection(); popLoop = false
                        }
                        if session.abA != nil {
                            popItem("导出当前 AB 区间音频 (.m4a)", icon: "square.and.arrow.up") { session.exportABRangeClip(); popLoop = false }
                        }
                        if session.abA != nil || session.abB != nil {
                            popItem("清除 AB 区间", icon: "xmark.circle") { session.clearABRange(); popLoop = false }
                        }
                        if session.mode == .sevenStep {
                            Divider().padding(.vertical, 2)
                            popItem("复读遍数设置… (L)", icon: "slider.horizontal.3") { session.showLoopSheet = true; popLoop = false }
                        }
                    }
                }

                // 七步 / 100LS 主控按钮
                if session.mode == .sevenStep || session.mode == .ls100 {
                    Button {
                        session.handlePrimary()
                    } label: {
                        Text(session.P.recording ? "结束评分" : session.primaryButtonTitle)
                    }
                    .buttonStyle(ToyButtonStyle(
                        color: session.P.recording ? Theme.red : Theme.brandGreen,
                        shadowColor: session.P.recording ? Color(hex: 0xC62828) : Theme.brandGreenDark,
                        cornerRadius: 12, hPad: 11, vPad: 8, depth: 3, fontSize: 12
                    ))
                    .help("空格键执行主按钮；点击步骤胶囊可跳步")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.88))
            }
        )
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.65), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.14), radius: 12, y: 4)
    }

    private func popMenuContent<Content: View>(width: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) { content() }
            .padding(8)
            .frame(width: width, alignment: .leading)
            .background(Color.white)
    }

    private func popItem(_ title: String, icon: String = "checkmark.circle", checked: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: checked ? "checkmark.circle.fill" : icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(checked ? Theme.brandGreen : Theme.textSecondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: checked ? .bold : .medium))
                    .foregroundStyle(checked ? Theme.brandGreenDark : Theme.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(checked ? Theme.brandGreen.opacity(0.10) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func circleWhiteBtn(icon: String, help: String, fontSize: CGFloat = 13, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: fontSize, weight: .bold))
                .foregroundStyle(Color(hex: 0x334155))
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.white))
                .shadow(color: Color.black.opacity(0.08), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func controlPillLabel(icon: String, text: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10)).foregroundStyle(active ? Theme.primaryBlueDark : Theme.textSecondary)
            Text(text).font(.system(size: 12, weight: .heavy)).foregroundStyle(active ? Theme.primaryBlueDark : Theme.textPrimary)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12).fill(active ? Color(hex: 0xE8F5FE) : Color.white))
    }

    private var stageRecordingBar: some View {
        HStack(spacing: 10) {
            Circle().fill(session.recorder.isRecording ? Theme.red : Theme.yellow).frame(width: 9, height: 9)
            if session.recorder.isRecording {
                Text("正在录音 \(String(format: "%.1f", Double(recorder.elapsedMs) / 1000.0))s · 念完点右侧结束")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                GeometryReader { geo in
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(Array(levels.suffix(24).enumerated()), id: \.offset) { _, lv in
                            Capsule().fill(Theme.brandGreen)
                                .frame(width: max(2, (geo.size.width - 23 * 2) / 24), height: max(3, CGFloat(lv) / 100 * geo.size.height))
                        }
                    }
                }
                .frame(width: 110, height: 20)
                Button("结束并评分") { session.finishRecordingAndScore() }
                    .toyPrimary(Theme.red, shadow: Color(hex: 0xC62828), fontSize: 12)
            } else {
                Text("正在准备音频…").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Capsule().fill(Color.black.opacity(0.62)))
    }

    private var streamFailBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.slash.circle.fill").foregroundStyle(Theme.red)
            Text("当前在线音频源暂不可用").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
            Spacer()
            Button("重试") { session.retryStream() }
                .buttonStyle(.plain).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.primaryBlue)
            Button("换可播课程") { app.switchToPlayableCourse() }
                .toyPrimary(fontSize: 11)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.12)))
    }

    // 无逐句字幕区间泛听舞台中央视图
    private var segmentOnlyStage: some View {
        VStack(spacing: 18) {
            Text("原声区间循环泛听")
                .font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.brandGreen)
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(Capsule().fill(Theme.brandGreen.opacity(0.16)))
            Text("\(session.section.startLabel) – \(session.section.endLabel)")
                .font(.system(size: 34, weight: .heavy, design: .rounded)).foregroundStyle(.white)
            Text("本区间 \(String(format: "%.0f", Double(session.section.endMs - session.section.startMs) / 1000)) 秒 · \(session.section.wpm) wpm · 服务端未下发逐句字幕（不伪造文字）")
                .font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.65)).multilineTextAlignment(.center)

            Button { session.toggleSegmentPlay() } label: {
                ZStack {
                    Circle().fill(Theme.brandGreen).frame(width: 64, height: 64)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 24)).foregroundStyle(.white)
                }
            }.buttonStyle(.plain)

            HStack(spacing: 14) {
                Button("从头播本段") { session.startSegmentLap() }.toyOutline(.white, fontSize: 12)
                Toggle("循环播放", isOn: $session.segInfiniteLoop).toggleStyle(.switch).tint(Theme.brandGreen).foregroundStyle(.white)
                Button("标记本区间已精听") { session.markRestDone() }.toyPrimary(fontSize: 12)
            }
            Text(session.lapLabel).font(.caption).foregroundStyle(Theme.brandGreen)
        }
    }

    // MARK: - 课程目录横滑卡（参考 PlayerEpisodeStrip）

    private var episodeStrip: some View {
        VStack(spacing: 8) {
            HStack {
                Text("课程目录").font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.heading)
                Spacer()
                Text(session.mode == .ls100 ? "100LS 五阶段递进 · 字幕随阶段自动切换" : "七步精磨跟读 · 支持 AB 区间循环工具")
                    .font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                Button("查看全部") { showAllSections = true }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.greenText)
                    .padding(.leading, 12)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(session.course.sections, id: \.id) { sec in
                        sectionCard(sec)
                    }
                    ForEach(session.course.restSections, id: \.id) { sec in
                        restSectionCard(sec)
                    }
                }
            }
            .frame(height: 108)
        }
    }

    private func sectionCard(_ sec: CourseSection) -> some View {
        let isCurrent = sec.n == session.section.n
        let done = app.progress.isDone(session.course.id, sec.n)
        let pct = done ? 100 : (isCurrent ? min(99, Int(Double(session.P.s) / Double(max(1, session.sentences.count)) * 100)) : 0)

        return Button {
            if sec.n != session.section.n { session.switchToSection(sec) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(done ? "已完成" : (isCurrent ? "继续学习" : "准备开始"))
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(isCurrent || done ? Theme.brandGreenDark : Theme.textSecondary)
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(isCurrent ? Theme.brandGreen : Theme.softGray).frame(width: 40, height: 40)
                        Image(systemName: isCurrent ? "play.fill" : "text.book.closed")
                            .font(.system(size: isCurrent ? 15 : 14, weight: .bold))
                            .foregroundStyle(isCurrent ? Color.white : Theme.textSecondary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "%02d", sec.n))
                            .font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.heading)
                        Text("第\(sec.n)节 · \(sec.startLabel)")
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.textSecondary)
                        Text("完成度 \(pct)% · \(sec.sentences.count) 句")
                            .font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .frame(width: 214, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(isCurrent ? Color(hex: 0xE6F4F1) : Color.white))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(isCurrent ? Theme.brandGreen : Theme.borderGray, lineWidth: isCurrent ? 1.6 : 1))
        }
        .buttonStyle(.plain)
    }

    private func restSectionCard(_ sec: CourseSection) -> some View {
        Button {
            session.switchToRestSection(sec)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("区间泛听").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.textSecondary)
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(Theme.softGray).frame(width: 40, height: 40)
                        Image(systemName: "waveform").font(.system(size: 15)).foregroundStyle(Theme.primaryBlueDark)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "%02d", sec.n)).font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.heading)
                        Text("\(sec.startLabel)–\(sec.endLabel)").font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                        Text("无逐句字幕区间").font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .frame(width: 214, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.85)))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.borderGray, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 右列：逐句精听白色圆角 24 面板

    private var rightPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("逐句精听").font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text(session.mode == .ls100 ? "点「播放本句」播这句 · 每个按钮反馈直接显示在句卡内" : "点「播放本句」立即播放 · 点单词查看词卡")
                        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if session.abLoopOn {
                    Button("退出循环") { session.stopABLoop() }
                        .buttonStyle(.plain).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                }
            }

            // 单句 / 完整 / 精讲 / 对话 分段控件（保留原有样式增量扩展对话页签）
            HStack(spacing: 0) {
                segmentBtn(0, "单句")
                segmentBtn(1, "完整")
                segmentBtn(2, "精讲")
                segmentBtn(3, "对话")
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(hex: 0xCBD5E1), lineWidth: 1))

            if session.sentences.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("本区间为无字幕泛听段，可切换带字幕的小节：").font(.caption).foregroundStyle(.secondary)
                        ForEach(session.course.sections, id: \.id) { sec in
                            Button("第 \(sec.n) 节 · \(sec.sentences.count) 句字幕") { session.switchToSection(sec) }
                                .buttonStyle(.plain).font(.callout.weight(.semibold)).foregroundStyle(Theme.primaryBlueDark)
                        }
                    }.padding(8)
                }
                .frame(maxHeight: .infinity)
            } else if session.rightTab == 0 {
                sentenceListTab
            } else if session.rightTab == 1 {
                FullTranscriptPanel(session: session)
            } else if session.rightTab == 3 {
                PracticeChatPanel(session: session)
            } else {
                InlineLessonPanel(session: session)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color(hex: 0xE2E8F0), lineWidth: 1))
        .shadow(color: Color(hex: 0x0F172A).opacity(0.07), radius: 20, x: 0, y: 10)
    }

    private func segmentBtn(_ tag: Int, _ title: String) -> some View {
        let active = session.rightTab == tag
        return Button { session.rightTab = tag } label: {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(active ? Theme.heading : Theme.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9).fill(active ? Theme.greenTint : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(active ? Theme.brandGreen.opacity(0.35) : Color.clear, lineWidth: 1))
        }
        .feedbackButton()
    }

    private func topToolPill(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(active ? Color.white : Theme.primaryBlueDark)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(active ? Theme.primaryBlue : Color.white))
                .overlay(Capsule().strokeBorder(active ? Theme.primaryBlueDark : Theme.primaryBlue.opacity(0.35), lineWidth: 1))
        }
        .feedbackButton()
    }

    private func highlightRow(_ idx: Int) {
        highlightedRowIdx = idx
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
            if highlightedRowIdx == idx { highlightedRowIdx = nil }
        }
    }

    private var selectionBannerText: String {
        if session.loopSelAnchor != nil, let f = session.loopSelFirst {
            return "已选起点第 \(f + 1) 句 · 请再点末句"
        }
        if let f = session.loopSelFirst, let l = session.loopSelLast {
            let lo = min(f, l) + 1, hi = max(f, l) + 1
            return lo == hi ? "已选第 \(lo) 句（单句循环）" : "已选第 \(lo)–\(hi) 句"
        }
        return "请选择循环首句"
    }

    private var sentenceListTab: some View {
        VStack(spacing: 8) {
            if session.mode == .freeListen {
                HStack(spacing: 6) {
                    ForEach(1...3, id: \.self) { pass in
                        let active = session.threePassStage == pass
                        Button { session.applyThreePass(pass) } label: {
                            Text("第\(pass)遍·" + (pass == 1 ? "看懂剧情" : (pass == 2 ? "听清表达" : "开口模仿")))
                                .font(.system(size: 10.5, weight: .heavy))
                                .foregroundStyle(active ? Color.white : Theme.brandGreenDark)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(active ? Theme.brandGreen : Color(hex: 0xE6F4F1)))
                                .overlay(Capsule().strokeBorder(active ? Theme.brandGreen : Theme.brandGreen.opacity(0.3), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help(PracticeSession.threePassDesc(pass))
                    }
                }
            }

            FlowLayout(spacing: 7, rowSpacing: 6) {
                topToolPill("定位当前", icon: "scope", active: false) {
                    let cur = session.displaySentenceIndex
                    locateNonce += 1
                    highlightRow(cur)
                    session.flashCardNotice(cur, icon: "scope", text: "已定位并高亮第 \(cur + 1) 句", tone: "blue", duration: 3)
                }
                .help("滚动到当前正在播放/选中的句子并短暂高亮")

                topToolPill("重听本句", icon: "arrow.clockwise", active: false) {
                    let cur = session.displaySentenceIndex
                    if session.player.isPlaying || session.preparingSentenceIdx != nil { session.pausePlayback() }
                    session.tapQueuePlay(cur)
                    locateNonce += 1
                    highlightRow(cur)
                }
                .help("从头重听当前句本句原声")

                topToolPill(session.shadowPoseActive ? "跟读姿势：开" : "一键跟读姿势",
                            icon: "headphones", active: session.shadowPoseActive) {
                    session.toggleShadowPose()
                }
                .help("三态合一：盲听遮罩 + 单句循环 + 0.75x 语速；开启后可临时揭晓本句")

                topToolPill("导图大纲", icon: "point.3.connected.trianglepath.dotted", active: showCourseMap) {
                    showCourseMap = true
                }
                .help("生成课程思维导图（节点跳时间码）与时间轴大纲")

                topToolPill("悬浮小窗", icon: "pip", active: false) {
                    FloatingMiniPlayerController.shared.toggle(app: app)
                }
                .help("打开悬浮迷你播放器并隐藏主窗口；关闭小窗后自动恢复主窗口")

                if (session.subMode == .english || session.subMode == .gloss),
                   session.mode != .ls100 || session.ls100Progress.lsStage.needsEnglishSubsAllowed {
                    topToolPill(session.subMode == .gloss ? "词下释义：开" : "词下释义",
                                icon: session.subMode == .gloss ? "captions.bubble.fill" : "captions.bubble",
                                active: session.subMode == .gloss) {
                        session.toggleQueueGloss()
                    }
                    .help("为所有句子显示/隐藏单词下方的中文短释义")
                }

                topToolPill(session.isSelectingLoopRange ? "取消选区间" : "选择区间",
                            icon: session.isSelectingLoopRange ? "xmark.circle.fill" : "text.badge.plus",
                            active: session.isSelectingLoopRange) {
                    if session.isSelectingLoopRange {
                        session.cancelLoopSelection()
                        session.flashCardNotice(session.P.s, icon: "xmark.circle", text: "已取消区间选择", tone: "gray", duration: 3)
                    } else {
                        session.beginLoopSelection()
                        highlightRow(session.P.s)
                    }
                }
                .help("点选首句与末句组成多句循环，保留句间停顿")

                Menu {
                    Button(onlyChangesFilter ? "✓ 只看含音变句子（点击取消）" : "只看含连读/弱读音变句子") {
                        onlyChangesFilter.toggle()
                        session.flashCardNotice(session.P.s, icon: "line.3.horizontal.decrease.circle", text: onlyChangesFilter ? "已筛选：只显示含连读/弱读音变的句子" : "已恢复显示全部句子", tone: "blue", duration: 4)
                    }
                    Button("AI 深解（语法·连读·吞音）") { session.aiDeepAnalysis() }
                    Button("传统整句讲解") { session.aiExplainSentence() }
                    Button("加入/移出明日复习") { session.toggleQueueReview(session.P.s) }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle").font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .background(Capsule().fill(Theme.softGray))
                        .overlay(Capsule().strokeBorder(Theme.borderGray, lineWidth: 1))
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            .padding(.horizontal, 2)

            if session.isSelectingLoopRange {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill").foregroundStyle(Theme.primaryBlueDark)
                        Text(selectionBannerText).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.primaryBlueDark)
                        Spacer(minLength: 0)
                    }
                    HStack {
                        Text("依次点选首句和末句；再点区间外重选。区间包含句间停顿。")
                            .font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 6)
                        Button("取消") { session.cancelLoopSelection() }.toyOutline(fontSize: 10)
                        Button("开始循环") { session.confirmLoopSelection() }.toyPrimary(fontSize: 10)
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0xE4F2FF)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(hex: 0x7DD3FC), lineWidth: 1))
            }

            if session.mode == .sevenStep && (session.P.step == 3 || session.P.step == 5) {
                HStack {
                    Text("点卡片勾选难读句（已选 \(session.hardChecked.count)）").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                    Spacer()
                    Button("重播勾选句") { session.playMarkedHardSentences() }.toyPrimary(fontSize: 11)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.greenTint))
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 11) {
                        if let sc = session.lastScore {
                            scorePanelCard(sc)
                                .id("scoreCardTop")
                        } else if session.soeLoading || !session.soeErr.isEmpty || session.currentSOEResult != nil {
                            VStack(alignment: .leading, spacing: 8) { soeCardContent() }
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.brandGreen.opacity(0.35)))
                                .id("scoreCardTop")
                        }
                        ForEach(Array(session.sentences.enumerated()), id: \.offset) { idx, s in
                            if (queueFilter.trimmingCharacters(in: .whitespaces).isEmpty || s.text.localizedCaseInsensitiveContains(queueFilter)) && (!onlyChangesFilter || !s.changes.isEmpty) {
                                sentenceQueueCard(idx, s)
                                    .id(idx)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onAppear {
                    if session.P.step == 3 || session.P.step == 5, session.hardChecked.isEmpty { session.initHardChecked() }
                    let initialIdx = session.displaySentenceIndex
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        proxy.scrollTo(initialIdx, anchor: .center)
                    }
                }
                .onChange(of: locateNonce) { _ in
                    withAnimation {
                        if scoreExpanded, session.lastScore != nil {
                            proxy.scrollTo("scoreCardTop", anchor: .top)
                        } else {
                            proxy.scrollTo(session.displaySentenceIndex, anchor: .center)
                        }
                    }
                }
                .onChange(of: session.displaySentenceIndex) { newVal in
                    // 声音播到哪句，右侧列表就自动高亮并居中滚动到哪句（含整节/区间跟播、AB 循环、连续通读）
                    withAnimation(.easeOut(duration: 0.22)) { proxy.scrollTo(newVal, anchor: .center) }
                }
                .onChange(of: session.lastScore != nil) { hasScore in
                    if hasScore, session.rightTab == 0 {
                        withAnimation { proxy.scrollTo("scoreCardTop", anchor: .top) }
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func sentenceQueueCard(_ idx: Int, _ s: Sentence) -> some View {
        // 跟播期间以正在发声的句下标为准；单句练习时 displaySentenceIndex == P.s
        let isCur = session.displaySentenceIndex == idx
        let showRowText = session.subMode != .hidden && session.subMode != .chinese && (session.mode == .freeListen || session.ccOn)
        let saved = app.isPhraseSaved(english: s.text, vid: session.course.id, startMs: s.startMs)
        let inReview = app.review.contains(s.text)
        let isHardStep = session.mode == .sevenStep && (session.P.step == 3 || session.P.step == 5)
        let checked = session.hardChecked.contains(idx)
        let isThisRecording = recorder.isRecording && session.recordingSentenceIdx == idx
        let isMicStarting = session.micStartingSentenceIdx == idx
        let isPreparingRow = session.preparingSentenceIdx == idx || (isCur && player.isPreparing && session.P.playing && !recorder.isRecording)
        let isHighlighted = highlightedRowIdx == idx

        let playSpec = SentenceQueueFeedback.playButton(
            isCurrent: isCur,
            playerPlaying: player.isPlaying,
            preparing: isPreparingRow,
            paused: session.P.paused,
            inSpeakWindow: isCur && session.lsPhase == .speak,
            isRangeFollow: session.rangeDisplayIdx != nil
        )
        let recordSpec = SentenceQueueFeedback.recordButton(
            isThisRowRecording: isThisRecording,
            isStarting: isMicStarting,
            anyRecording: recorder.isRecording,
            elapsedMs: recorder.elapsedMs
        )

        let abLabel = session.loopLabelForCard(idx)
        let inAB = abLabel != nil
        let abOnForRow = session.abLoopOn && inAB
        let selecting = session.isSelectingLoopRange
        let inSel = session.isInSelectionRange(idx)
        let highlightAB = session.abLoopOn && inAB
        let absElapsed = player.currentAbsMs - Double(session.subtitleDelayMs) - Double(s.startMs)
        let activeWord = (isCur && player.isPlaying) ? s.wordIndexAt(elapsedMs: absElapsed) : -1

        let history = app.attemptLog.forSentence(vid: session.course.id, startMs: s.startMs)
        let lastRec = history.max { $0.ts < $1.ts }
        let bestRec = history.filter { $0.valid }.max { $0.total < $1.total }
        let soeEv = session.soeResultsByStart[s.startMs]
        let refPreviewingThis = urlPreview.isPlaying && session.previewSentenceStartMs == s.startMs
        let recPreviewingThis = lastRec.map { previewPlayer.playingPath == $0.path && !$0.path.isEmpty } ?? false

        let cardBg: Color = isThisRecording ? Color(hex: 0xFFF7F7)
            : (inSel ? Color(hex: 0xE4F2FF)
            : (isHighlighted ? Color(hex: 0xE8F1FA)
            : (isCur ? Color(hex: 0xEFF8F5)
            : (highlightAB ? Color(hex: 0xF5FAFF) : Color.white))))
        let cardStroke: Color = isThisRecording ? Color(hex: 0xEF4444)
            : (isHighlighted ? Theme.primaryBlue
            : (inSel ? Color(hex: 0x0284C7)
            : (highlightAB ? Color(hex: 0x38BDF8)
            : (isCur ? Theme.brandGreen : Color(hex: 0xE5ECEA)))))
        let cardLineWidth: CGFloat = (isThisRecording || isHighlighted || inSel || isCur) ? 2 : 1

        return VStack(alignment: .leading, spacing: 9) {
            // 顶部状态行：句号、时间、AB/遍数/复习/最佳分徽章
            HStack(spacing: 6) {
                Text("\(idx + 1)")
                    .font(.system(size: 11.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(isCur ? Color.white : Theme.brandGreenDark)
                    .frame(width: 23, height: 21)
                    .background(RoundedRectangle(cornerRadius: 6).fill(isCur ? Theme.brandGreen : Theme.greenTint))

                Button { session.tapQueuePlay(idx) } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "clock").font(.system(size: 9.5))
                        Text(Fmt.fmtMs(s.startMs)).font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(isCur ? Theme.brandGreenDark : Theme.textSecondary)
                    .contentShape(Rectangle())
                }
                .feedbackButton()
                .help("播放这一句")

                if isHardStep {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 15)).foregroundStyle(checked ? Theme.brandGreen : Theme.textSecondary)
                }

                Spacer(minLength: 2)

                if let abLabel, session.abLoopOn {
                    Text(abLabel).font(.system(size: 9.5, weight: .heavy)).foregroundStyle(Theme.primaryBlueDark)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.skyLight))
                }
                if session.mode == .ls100 && session.ls100Progress.lsStage == .segmentDrill {
                    Text("已练 \(session.ls100Progress.drillPasses(si: idx))/\(session.ls100Progress.segmentTarget)")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.greenTint))
                }
                if inReview {
                    Button { session.toggleQueueReview(idx) } label: {
                        Label("复习中 · 点取消", systemImage: "calendar.badge.checkmark")
                            .font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.orangeDeep)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color(hex: 0xFEF3C7)))
                            .overlay(Capsule().strokeBorder(Theme.orangeAccent.opacity(0.35), lineWidth: 1))
                    }
                    .feedbackButton()
                    .help("已在明日复习清单，点击移出")
                }
                if let b = bestRec {
                    Text("\(b.total)分")
                        .font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Theme.scoreColor(b.total))
                }
            }

            // 主操作行：大按钮（播放 / 录音）——图标 + 明确文字 + 填充/描边状态 + 按压回弹
            HStack(spacing: 8) {
                Button { session.tapQueuePlay(idx) } label: {
                    queueSpecLabel(playSpec, fontSize: 12.5)
                }
                .feedbackButton()
                .help(playSpec.showSpinner ? "正在准备音频（点击可取消播放）" : (player.isPlaying && isCur ? "暂停这一句" : "立即播放第 \(idx + 1) 句本句原声"))

                Button { session.tapQueueRecord(idx) } label: {
                    queueSpecLabel(recordSpec, fontSize: 12.5)
                }
                .feedbackButton()
                .help(isThisRecording ? "结束本次录音并立即评分" : "定位到这一句并录音评分；说完再点一次结束")
            }

            // 次级工具行：文字标签清晰的胶囊按钮（词下释义 / 收藏 / AB循环 / AI深解 / 复习 / 更多）
            HStack(spacing: 0) {
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    if (session.subMode == .english || session.subMode == .gloss),
                       session.mode != .ls100 || session.ls100Progress.lsStage.needsEnglishSubsAllowed {
                        let glossOn = session.subMode == .gloss
                        Button { session.toggleQueueGloss() } label: {
                            Label(glossOn ? "释义已开" : "词下释义", systemImage: glossOn ? "captions.bubble.fill" : "captions.bubble")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .buttonStyle(QueuePillButtonStyle(active: glossOn, activeColor: Theme.brandGreen, inactiveTint: Theme.brandGreenDark))
                        .help("切换所有句子的单词下方中文短释义")
                    }

                    Button { session.toggleQueueStar(idx) } label: {
                        Label(saved ? "已收藏" : "收藏", systemImage: saved ? "star.fill" : "star")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .buttonStyle(QueuePillButtonStyle(active: saved, activeColor: Theme.amber, inactiveTint: Theme.orangeDeep, inactiveBg: Color(hex: 0xFFFDF5)))
                    .help(saved ? "已在短语库中，点击取消收藏" : "收藏本句到短语库")

                    Button { session.toggleQueueAB(idx) } label: {
                        Label(abOnForRow ? "循环中" : "循环本句", systemImage: "repeat.1")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .buttonStyle(QueuePillButtonStyle(active: abOnForRow, activeColor: Theme.primaryBlue, inactiveTint: Theme.primaryBlueDark))
                    .help(abOnForRow ? "正在循环本句，点击停止" : "开启本句 AB 循环播放")

                    Button {
                        if !recorder.isRecording { session.P.s = idx }
                        session.flashCardNotice(idx, icon: "sparkles", text: "正在打开第 \(idx + 1) 句 AI 深解（语法·连读·吞音）…", tone: "blue", duration: 4)
                        session.aiDeepAnalysis()
                    } label: {
                        Label("AI 深解", systemImage: "sparkles")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .buttonStyle(QueuePillButtonStyle(active: false, activeColor: Theme.brandGreen, inactiveTint: Theme.primaryBlueDark, inactiveBg: Color(hex: 0xF0F6FC)))
                    .help("解析本句语法结构、连读弱读与被吞掉的词")

                    Menu {
                        Button("循环播放本句 AB（保留句间停顿）") {
                            session.loopSentenceAB(idx)
                            session.flashCardNotice(idx, icon: "repeat.circle.fill", text: "已开启本句区间循环播放", tone: "green", duration: 5)
                        }
                        Button("单句循环开关（当前：\(session.loopCurrentSentence ? "开" : "关")）") {
                            session.loopCurrentSentence.toggle()
                            if !session.loopCurrentSentence { session.player.stopRepeat() }
                            session.flashCardNotice(idx, icon: "repeat", text: session.loopCurrentSentence ? "已开启单句循环（播放本句时不断重复）" : "已关闭单句循环", tone: "blue", duration: 4)
                        }
                        Button(inReview ? "移出明日复习清单" : "加入明日复习清单") { session.toggleQueueReview(idx) }
                        Button("导出本句原声片段 (.m4a)") {
                            session.exportLocalAudioClip(startMs: s.startMs + session.subtitleDelayMs,
                                                         endMs: s.endMs + session.subtitleDelayMs,
                                                         defaultName: "句子\(idx + 1)_\(s.startMs)ms")
                            session.flashCardNotice(idx, icon: "square.and.arrow.up", text: "已发起原声导出（若提示未缓存请先播放一次本课）", tone: "blue", duration: 5)
                        }
                        Button("生成这句三卡精讲") {
                            if !recorder.isRecording { session.P.s = idx }
                            session.openLessonForSentence(idx)
                            session.rightTab = 2
                        }
                        Button("传统整句模板讲解") {
                            if !recorder.isRecording { session.P.s = idx }
                            session.aiExplainSentence()
                        }
                        Divider()
                        Button("定位到列表中央并高亮") {
                            if !recorder.isRecording { session.P.s = idx }
                            locateNonce += 1
                            highlightRow(idx)
                        }
                    } label: {
                        Text("···")
                            .font(.system(size: 14, weight: .heavy))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 30, height: 26)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.softGray))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.borderGray, lineWidth: 1))
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help("更多：导出原声 / 单句循环 / 三卡精讲")
                }
            }

            // ===== 原位实时状态区（紧贴按钮下方，绝不再跑到列表最上面） =====

            if isThisRecording {
                RowRecordingBanner(levels: levels, elapsedMs: recorder.elapsedMs, level: recorder.level)
            } else if isMicStarting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在准备麦克风权限与输入设备，请稍候…").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.orangeDeep)
                }
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0xFFFBEB)))
            }

            if !isThisRecording && isCur {
                if isPreparingRow {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("正在切取并加载第 \(idx + 1) 句原声…").font(.system(size: 11.5, weight: .bold)).foregroundStyle(Theme.orangeDeep)
                            Text("首次精剪约 1 秒，之后会秒开；再点播放按钮可取消").font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0xFFFBEB)))
                } else if player.isPlaying && (session.P.playing || session.rangeDisplayIdx != nil) {
                    let prog = SentenceQueueFeedback.playProgress(currentAbsMs: player.currentAbsMs, startMs: s.startMs + session.subtitleDelayMs, durMs: s.durMs)
                    let isFollow = session.rangeDisplayIdx != nil
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: session.loopCurrentSentence ? "repeat.1.circle.fill" : (isFollow ? "waveform" : "speaker.wave.2.fill"))
                                .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                            Text(isFollow ? "跟播中 · 当前第 \(idx + 1) 句" : (session.loopCurrentSentence ? "单句循环播放中" : "正在播放本句"))
                                .font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                            Spacer()
                            Text(String(format: "%.1fs / %.1fs", min(Double(s.durMs), max(0, player.currentAbsMs - Double(s.startMs + session.subtitleDelayMs))) / 1000.0, Double(s.durMs) / 1000.0))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.brandGreenDark)
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.brandGreen.opacity(0.16)).frame(height: 6)
                                Capsule().fill(Theme.brandGreen).frame(width: max(6, g.size.width * prog), height: 6)
                            }
                        }
                        .frame(height: 6)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.greenTint))
                } else if session.lsPhase == .speak && session.mode == .ls100 {
                    HStack(spacing: 6) {
                        Image(systemName: "mic.circle.fill").foregroundStyle(Theme.primaryBlue)
                        Text("轮到你跟读 · 剩余 \(String(format: "%.1f", session.lsSpeakRemaining))s（也可点「录音评分」出分）")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.primaryBlueDark)
                    }
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.skyLight))
                }

                if !player.loadError.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "speaker.slash.fill").foregroundStyle(Color(hex: 0xDC2626))
                            Text("播放失败").font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Color(hex: 0xDC2626))
                            Spacer()
                            Button("重新取流") {
                                session.retryStream()
                                session.flashCardNotice(idx, icon: "arrow.triangle.2.circlepath", text: "正在重新拉取音频，就绪后请再点「播放本句」", tone: "amber", duration: 6)
                            }
                            .feedbackButton()
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                        }
                        Text(player.loadError).font(.system(size: 10.5)).foregroundStyle(Color(hex: 0x991B1B)).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0xFEF2F2)))
                }
            }

            // 卡片内即时操作回执（每次点按钮都会在这条区域留下明确文字结果）
            if let notice = session.cardNotices[idx] {
                let nc = QueueToneColors.of(notice.tone, filled: false)
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: notice.icon).font(.system(size: 11.5, weight: .bold)).foregroundStyle(nc.fg).padding(.top, 1)
                    Text(notice.text).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(nc.fg)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 2)
                    Button { session.dismissCardNotice(idx) } label: {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(nc.fg.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 9).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9).fill(nc.bg))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(nc.fg).frame(width: 3).padding(.vertical, 4).padding(.leading, 3)
                }
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(nc.border, lineWidth: 1))
                .id(notice.serial)
                .transition(.opacity)
            }

            // 本句练习成果内联卡：历史得分 + SOE 分 + 原声试听 / 我的录音回听（按钮状态实时切换）
            if !history.isEmpty || soeEv != nil {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("本句成绩").font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                        if let b = bestRec {
                            Text("最佳 \(b.total) 分").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.scoreColor(b.total))
                        } else if let lr = lastRec, !lr.valid {
                            Text("未检测到人声").font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                        }
                        if let ev = soeEv {
                            Text("SOE \(ev.overallInt) 分（\(ev.grade)）").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.scoreColor(ev.overallInt))
                        }
                        Spacer(minLength: 0)
                    }
                    FlowLayout(spacing: 6, rowSpacing: 6) {
                        Button { session.previewQueueReference(idx) } label: {
                            Label(refPreviewingThis ? "停止原声" : "听标准原声",
                                  systemImage: refPreviewingThis ? "stop.circle.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .buttonStyle(QueuePillButtonStyle(active: refPreviewingThis, activeColor: Theme.primaryBlue, inactiveTint: Theme.primaryBlueDark, inactiveBg: Color.white))

                        if let lr = lastRec, !lr.path.isEmpty {
                            Button { session.toggleQueueRecordingPlayback(idx: idx, path: lr.path) } label: {
                                Label(recPreviewingThis ? "停止回放" : "听我的录音",
                                      systemImage: recPreviewingThis ? "stop.circle.fill" : "ear.fill")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .buttonStyle(QueuePillButtonStyle(active: recPreviewingThis, activeColor: Theme.brandGreen, inactiveTint: Theme.brandGreenDark, inactiveBg: Color.white))
                        }
                        if session.lastScoreStartMs == s.startMs, session.lastScore != nil {
                            Button {
                                scoreExpanded = true
                                locateNonce += 1
                            } label: {
                                Label("波形与逐词", systemImage: "waveform")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .buttonStyle(QueuePillButtonStyle(active: false, activeColor: Theme.brandGreen, inactiveTint: Theme.brandGreenDark, inactiveBg: Color.white))
                            .help("滚动查看顶部完整波形对照与逐词匹配")
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0xF3F8F6)))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.brandGreen.opacity(0.2), lineWidth: 1))
            }

            // ===== 字幕正文（严格服从当前字幕显隐，不在盲听/仅中文阶段泄露英文） =====
            if session.subMode == .chinese && session.mode == .ls100 {
                Text(s.zh.isEmpty ? "中文字幕翻译准备中…" : s.zh)
                    .font(.system(size: 15.5, weight: .semibold)).foregroundStyle(s.zh.isEmpty ? Theme.textSecondary : Theme.heading)
                    .fixedSize(horizontal: false, vertical: true)
            } else if showRowText {
                LiaisonSubtitleView(
                    sentence: s,
                    deck: app.deck,
                    showGloss: session.subMode == .gloss,
                    showLiaison: liaisonMarksOn,
                    fontSize: session.subMode == .gloss ? 14.5 : 15,
                    activeWord: activeWord,
                    collectedForms: app.srsDeck.collectedSurfaceForms,
                    onTapWord: { raw, wi in session.tapWord(raw, wordIdx: wi, sentIdx: idx, sentence: s) }
                )

                if session.subMode != .gloss {
                    glossReferenceCard(for: s)
                }
            } else if session.subMode == .chinese {
                Text(s.zh.isEmpty ? "中文字幕生成中…" : s.zh)
                    .font(.system(size: 16, weight: .semibold)).foregroundStyle(s.zh.isEmpty ? Theme.textSecondary : Theme.heading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "eye.slash.fill").font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                    Text(session.mode == .ls100 ? "\(session.ls100StageTitle) · 字幕隐藏（\(s.words.count) 词 · \(String(format: "%.1f", Double(s.durMs) / 1000.0)) 秒）" : "字幕已隐藏 · \(s.words.count) 词")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                }
            }

            if isCur && showRowText {
                HStack(spacing: 6) {
                    ForEach(Array(s.chunks.filter { $0.split(separator: " ").count >= 2 }.prefix(3).enumerated()), id: \.offset) { _, c in
                        let cSaved = session.isChunkSaved(c)
                        Button { session.toggleChunkPhrase(c) } label: {
                            HStack(spacing: 3) {
                                Image(systemName: cSaved ? "star.fill" : "plus").font(.system(size: 8))
                                Text(c).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                            }
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Capsule().fill(cSaved ? Theme.yellow.opacity(0.28) : Theme.greenTint))
                            .foregroundStyle(cSaved ? Theme.brandGreenDark : Theme.textPrimary)
                        }
                        .feedbackButton()
                        .help("点击收藏/取消该意群短语")
                    }
                    Spacer(minLength: 0)
                }
            }

            if selecting {
                Text(selecting ? (session.loopSelAnchor == nil ? "点上方「播放本句」或卡片可选为区间端点" : "点选本句将作为区间终点") : "")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.primaryBlueDark)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(cardStroke, lineWidth: cardLineWidth))
        .shadow(color: isHighlighted ? Theme.primaryBlue.opacity(0.25) : Color.black.opacity(isCur ? 0.05 : 0.015), radius: isHighlighted ? 10 : 3, x: 0, y: 2)
        .animation(.easeInOut(duration: 0.2), value: isCur)
        .animation(.easeInOut(duration: 0.2), value: isThisRecording)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            session.tapQueuePlay(idx)
        }
        .onTapGesture {
            if isHardStep && !selecting {
                if session.hardChecked.contains(idx) { session.hardChecked.remove(idx) }
                else { session.hardChecked.insert(idx) }
                session.flashCardNotice(idx, icon: checked ? "square" : "checkmark.square.fill", text: checked ? "已取消难读标记" : "已加入难读句清单", tone: "blue", duration: 3)
            } else {
                session.selectQueueSentence(idx)
            }
        }
    }

    /// 右栏「词义参考」升级版：左侧翡翠绿竖条小卡片 + 「英文短语/词 + 中文释义」配对小白块（替代一长串灰字）
    private func glossReferenceCard(for s: Sentence) -> some View {
        let analysis = SubtitleCoach.analyze(s: s, deck: app.deck)
        let toks = s.words.isEmpty ? s.text.components(separatedBy: .whitespaces).filter { !$0.isEmpty } : s.words.map { $0.w }
        var items: [(String, String)] = []
        func addItem(_ en: String, _ zh: String) {
            let cleanEn = en.trimmingCharacters(in: .whitespaces)
            let cleanZh = zh.trimmingCharacters(in: .whitespaces)
            guard !cleanEn.isEmpty, !cleanZh.isEmpty else { return }
            if !items.contains(where: { $0.0.lowercased() == cleanEn.lowercased() }) {
                items.append((cleanEn, cleanZh))
            }
        }
        for ch in s.chunks.prefix(3) {
            let ws = ch.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            let zhParts = ws.map { SubtitleCoach.shortGloss(deck: app.deck, token: $0) }.filter { !$0.isEmpty }
            addItem(ch, zhParts.prefix(3).joined(separator: " "))
        }
        for st in analysis.words where st.isKeyWord {
            guard let raw = toks.indices.contains(st.wordIndex) ? toks[st.wordIndex] : nil else { continue }
            addItem(raw, st.gloss)
            if items.count >= 6 { break }
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "character.book.closed.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.brandGreen)
                Text("词义参考").font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                Text("意群 · 核心词").font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
            }
            if items.isEmpty {
                Text(LessonBuilder.phraseGloss(deck: app.deck, text: s.text))
                    .font(.system(size: 11)).foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                FlowLayout(spacing: 6, rowSpacing: 5, alignment: .leading) {
                    ForEach(Array(items.prefix(6).enumerated()), id: \.offset) { _, pair in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pair.0).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.heading).lineLimit(1)
                            Text(pair.1).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(hex: 0x0E8C8C)).lineLimit(1)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(hex: 0xD6E8E2), lineWidth: 1))
                    }
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(hex: 0xF2F8F5)))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(Theme.brandGreen).frame(width: 3.5).padding(.vertical, 8).padding(.leading, 2)
        }
    }

    private func queueSpecLabel(_ spec: QueueButtonSpec, fontSize: CGFloat) -> some View {
        let c = QueueToneColors.of(spec.tone, filled: spec.filled)
        return HStack(spacing: 5) {
            if spec.showSpinner {
                ProgressView().controlSize(.small).tint(c.fg)
            } else {
                Image(systemName: spec.icon).font(.system(size: fontSize - 1.5, weight: .bold))
            }
            Text(spec.label).font(.system(size: fontSize, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(c.fg)
        .frame(maxWidth: .infinity, minHeight: 34)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(c.bg))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(c.border, lineWidth: 1.2))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }



    // MARK: - 评分与同句录音历史卡（位于单句列表顶部，样式玩具化）

    private func scorePanelCard(_ sc: ShadowScore.Result) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Theme.scoreColor(sc.total).opacity(0.14)).frame(width: 50, height: 50)
                    Circle().strokeBorder(Theme.scoreColor(sc.total), lineWidth: 3).frame(width: 50, height: 50)
                    Text(sc.valid ? "\(sc.total)" : "—").font(.system(size: 20, weight: .heavy)).foregroundStyle(Theme.scoreColor(sc.total))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("跟读对照 · \(sc.grade)").font(.system(size: 14, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("本地节奏模型 + 波形对照，非音素口音评测").font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                    if let s = session.curSentence {
                        Text("\(Fmt.fmtMs(s.startMs)) 这句").font(.system(size: 10)).foregroundStyle(Theme.brandGreenDark)
                    }
                }
                Spacer()
                Button {
                    session.lastScore = nil
                    session.shadowCompare = nil
                    if let cs = session.curSentence { session.soeResultsByStart.removeValue(forKey: cs.startMs) }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                }.buttonStyle(.plain)
            }

            soeCardContent()

            if session.compareLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在提取原声片段、对齐波形并做本机词识别…").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textSecondary)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.8)))
            }

            if let cmp = session.shadowCompare {
                // 双波形叠加对照（蓝=原声，绿=我的录音；已去头静音对齐）
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        Label("原声", systemImage: "circle.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.primaryBlue)
                        Label("我的录音", systemImage: "circle.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                        Spacer()
                        Text("对齐起点").font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                    }
                    WaveformOverlayView(ref: cmp.refWave, rec: cmp.recWave)
                        .frame(height: 72)
                        .padding(.horizontal, 6)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.85)))
                    Text(String(format: "已去头静音对齐 · 有效发声 原声 %.1fs / 录音 %.1fs（保留真实语速与句中停顿）",
                                Double(cmp.refActiveSpanMs) / 1000.0, Double(cmp.recActiveSpanMs) / 1000.0))
                        .font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                }

                // 本机词识别匹配 chips（点击已匹配词回听录音词片段；漏读词播英文 TTS 示范）
                if let al = cmp.alignment {
                    HStack(spacing: 8) {
                        Text("词识别匹配 \(cmp.matchRate ?? 0)%").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.heading)
                        Spacer()
                        Text("绿匹配 · 红漏读 · 黄近似（点词试听）").font(.system(size: 9.5)).foregroundStyle(Theme.textSecondary)
                    }
                    FlowLayout(spacing: 6, rowSpacing: 6) {
                        ForEach(al.words, id: \.index) { w in
                            Button { session.playWordExcerpt(w) } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(w.text).font(.system(size: 11.5, weight: .bold)).foregroundStyle(wordChipFg(w.status))
                                    if w.status != .matched, let rec = w.recognizedText {
                                        Text("听似 \(rec)").font(.system(size: 8.5)).foregroundStyle(wordChipFg(w.status).opacity(0.85))
                                    }
                                }
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 8).fill(wordChipBg(w.status)))
                            }
                            .buttonStyle(.plain)
                            .help(w.status == .missing ? "未识别到该词，点击听英文示范发音" : "点击回听你在该词时间段的录音片段（±60ms）")
                        }
                    }
                    if !al.extras.isEmpty {
                        Text("可能多读/重复：\(al.extras.prefix(5).map { $0.text }.joined(separator: " "))")
                            .font(.system(size: 10, weight: .medium)).foregroundStyle(Color(hex: 0xB45309))
                    }
                }

                Text(cmp.asrStatusText).font(.system(size: 9.5)).foregroundStyle(Theme.textSecondary).lineLimit(3)

                if !cmp.tips.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label("针对性建议", systemImage: "lightbulb.fill").font(.system(size: 10.5, weight: .heavy)).foregroundStyle(Theme.brandGreenDark)
                            Spacer()
                            Button { session.speakShadowTips() } label: {
                                Label("朗读建议", systemImage: "speaker.wave.2.fill").font(.system(size: 10, weight: .bold))
                            }.buttonStyle(.plain).foregroundStyle(Theme.primaryBlueDark)
                        }
                        ForEach(Array(cmp.tips.prefix(3).enumerated()), id: \.offset) { _, t in
                            Text("• \(t)").font(.system(size: 10.5)).foregroundStyle(Theme.textPrimary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.greenTint.opacity(0.75)))
                }
            }

            HStack(spacing: 6) {
                Button { session.startRecordingImmediately() } label: { Label("直接重录", systemImage: "mic.fill") }
                    .toyPrimary(fontSize: 10.5)
                Button { session.playReferenceClip() } label: { Label("听原声片段", systemImage: "waveform") }
                    .toyOutline(Theme.brandGreenDark, fontSize: 10.5)
                Button { session.preview.toggle(path: sc.recPath) } label: {
                    Text(session.preview.playingPath == sc.recPath ? "停止" : "听录音")
                }.toyOutline(fontSize: 10.5)
                Button { session.exportCurrentSentenceClip() } label: { Image(systemName: "square.and.arrow.up") }
                    .toyOutline(fontSize: 10.5)
                Spacer(minLength: 2)
            }
            HStack {
                Button { session.startShadowRecording(playOriginalFirst: true) } label: {
                    Label("先听原声再录（保留字幕设置）", systemImage: "play.circle").font(.system(size: 10.5, weight: .semibold))
                }.buttonStyle(.plain).foregroundStyle(Theme.primaryBlueDark)
                Spacer()
                if session.shadowCompare == nil {
                    Text("重录后自动生成波形与词级对照").font(.system(size: 9.5)).foregroundStyle(Theme.textSecondary)
                }
            }

            if let curS = session.curSentence {
                let history = app.attemptLog.forSentence(vid: session.course.id, startMs: curS.startMs)
                if !history.isEmpty {
                    Button { withAnimation { scoreExpanded.toggle() } } label: {
                        HStack {
                            Label("同句历史 \(history.count) 次", systemImage: "clock.arrow.circlepath")
                                .font(.system(size: 10.5, weight: .bold)).foregroundStyle(Theme.primaryBlueDark)
                            Spacer()
                            Image(systemName: scoreExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.textSecondary)
                        }
                    }.buttonStyle(.plain)
                    if scoreExpanded {
                        attemptHistoryList(history: history, currentPath: sc.recPath)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0xF2F8F6)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.brandGreen.opacity(0.32), lineWidth: 1))
    }

    @ViewBuilder
    private func soeCardContent() -> some View {
        if session.soeLoading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("腾讯云 SOE 口语评测中（词/音素级准确度、流利度、完整度）…")
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.greenTint.opacity(0.7)))
        }
        if !session.soeErr.isEmpty, !session.soeLoading {
            HStack(alignment: .top, spacing: 8) {
                Label(session.soeErr, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11)).foregroundStyle(Color(hex: 0xB45309)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { session.soeErr = "" } label: { Image(systemName: "xmark").font(.system(size: 10)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(9).background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0xFFFBEB)))
        }
        if let ev = session.currentSOEResult {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().strokeBorder(Color(hex: 0xDCE7E3), lineWidth: 4).frame(width: 52, height: 52)
                        Circle().trim(from: 0, to: max(0.02, min(1, ev.overall / 100.0)))
                            .stroke(Theme.scoreColor(ev.overallInt), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90)).frame(width: 52, height: 52)
                        Text("\(ev.overallInt)").font(.system(size: 18, weight: .heavy)).foregroundStyle(Theme.scoreColor(ev.overallInt))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("腾讯云 SOE · \(ev.grade.isEmpty ? "评测完成" : ev.grade)").font(.system(size: 13, weight: .heavy)).foregroundStyle(Theme.heading)
                            BrandBadge(text: "音素/词级", color: Theme.brandGreen)
                        }
                        Text("点下方单词可听标准示范发音").font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    soeMetric("准确度", ev.accuracy)
                    soeMetric("流利度", ev.fluency)
                    soeMetric("完整度", ev.completion)
                }

                FlowLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(ev.words) { w in
                        let col = soeColor(w.colorKey)
                        Button { session.wordSpeaker.speak(w.word) } label: {
                            VStack(spacing: 1) {
                                Text(w.word).font(.system(size: 11.5, weight: .bold)).foregroundStyle(col.fg)
                                Text(w.matchTag == 0 ? String(format: "%.0f 分", w.accuracy) : w.tagLabel)
                                    .font(.system(size: 8.5)).foregroundStyle(col.fg.opacity(0.85))
                            }
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7).fill(col.bg))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(col.fg.opacity(0.3), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .help("\(w.tagLabel) · 准确度 \(Int(w.accuracy)) · 点击听示范")
                    }
                }
                Text("绿=发音到位 · 橙=发音偏弱 · 红=漏读/错读 · 灰=多读杂音").font(.system(size: 9.5)).foregroundStyle(Theme.textSecondary)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(ev.practiceAdvice().enumerated()), id: \.offset) { _, line in
                        Text("• \(line)").font(.system(size: 10.5)).foregroundStyle(Theme.textPrimary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.greenTint.opacity(0.65)))
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.brandGreen.opacity(0.28)))
        }
    }

    private func soeMetric(_ name: String, _ val: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                Spacer()
                Text("\(Int(val.rounded()))").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.scoreColor(Int(val)))
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.raised).frame(height: 5)
                    Capsule().fill(Theme.scoreColor(Int(val))).frame(width: max(3, g.size.width * CGFloat(min(100, max(0, val))) / 100.0), height: 5)
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity)
    }

    private func soeColor(_ key: String) -> (fg: Color, bg: Color) {
        switch key {
        case "green": return (Theme.brandGreenDark, Theme.greenTint)
        case "red": return (Color(hex: 0xC53030), Color(hex: 0xFDECEC))
        case "orange": return (Color(hex: 0xB45309), Color(hex: 0xFEF3C7))
        default: return (Color(hex: 0x64748B), Color(hex: 0xF1F5F9))
        }
    }

    private func wordChipBg(_ st: WordMatchStatus) -> Color {
        switch st {
        case .matched: return Color(hex: 0xECFDF5)
        case .missing: return Color(hex: 0xFEE2E2)
        case .uncertain: return Color(hex: 0xFEF3C7)
        }
    }

    private func wordChipFg(_ st: WordMatchStatus) -> Color {
        switch st {
        case .matched: return Theme.brandGreenDark
        case .missing: return Color(hex: 0xDC2626)
        case .uncertain: return Color(hex: 0xB45309)
        }
    }

    private func attemptHistoryList(history: [AttemptRecord], currentPath: String) -> some View {
        let best = app.attemptLog.bestForSentence(vid: session.course.id, startMs: session.curSentence?.startMs ?? -1)?.total
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("本句练习历史（\(history.count) 次）", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.heading)
                Spacer()
                if let best { Text("最佳 \(best) 分").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.brandGreenDark) }
            }
            ForEach(Array(history.prefix(6).enumerated()), id: \.element.id) { idx, r in
                let attemptNo = history.count - idx
                HStack(spacing: 8) {
                    Text("#\(attemptNo)").font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.textSecondary).frame(width: 26, alignment: .leading)
                    Text(r.timeLabel).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                    BrandBadge(text: r.valid ? "\(r.total) 分 · \(r.grade)" : r.grade, color: r.valid ? Theme.scoreColor(r.total) : .secondary)
                    if r.total == best && r.valid {
                        Image(systemName: "crown.fill").font(.system(size: 10)).foregroundStyle(Theme.yellow)
                    }
                    Spacer(minLength: 2)
                    Button {
                        if FileManager.default.fileExists(atPath: r.path) {
                            session.preview.toggle(path: r.path)
                        } else {
                            app.showToast("录音文件已不在本机")
                        }
                    } label: {
                        let playing = !r.path.isEmpty && session.preview.playingPath == r.path
                        Label(playing ? "停止" : "试听", systemImage: playing ? "stop.circle.fill" : "ear")
                            .font(.system(size: 11, weight: .semibold))
                    }.buttonStyle(.plain).foregroundStyle(Theme.primaryBlueDark)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 9).fill(!r.path.isEmpty && r.path == currentPath ? Theme.brandGreen.opacity(0.09) : Color.white.opacity(0.8)))
            }
        }
    }
}


/// 录音进行中的卡片原位横幅：红圆点、计时、实时麦克风电平波形与「是否听到声音」提示。
struct RowRecordingBanner: View {
    let levels: [Int]
    let elapsedMs: Int
    let level: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(Color(hex: 0xDC2626)).frame(width: 9, height: 9)
                Text("正在录音 · 请大声跟读").font(.system(size: 12, weight: .heavy)).foregroundStyle(Color(hex: 0xDC2626))
                Text(String(format: "%.1fs / 30s", Double(elapsedMs) / 1000.0))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced)).foregroundStyle(Color(hex: 0x991B1B))
                Spacer()
                Text(level > 8 ? "✓ 已听到你的声音" : "声音偏小 / 未检测到声音")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(level > 8 ? Theme.brandGreenDark : Theme.orangeDeep)
            }
            HStack(alignment: .center, spacing: 3) {
                ForEach(Array(SentenceQueueFeedback.levelBars(levels: levels, count: 24).enumerated()), id: \.offset) { _, h in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color(hex: 0xDC2626).opacity(0.45 + Double(h) * 0.55))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, h * 28))
                }
            }
            .frame(height: 30)
            .animation(.easeOut(duration: 0.08), value: levels)
            Text("说完请点击上方红色「结束并评分」按钮立即出分（满 30 秒自动结束）")
                .font(.system(size: 10)).foregroundStyle(Color(hex: 0x991B1B))
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: 0xFFF1F2)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(hex: 0xFCA5A5), lineWidth: 1))
    }
}

/// 单句卡次级胶囊按钮：开启态实色填充、关闭态描边浅底，按压回弹。
private struct QueuePillButtonStyle: ButtonStyle {
    var active: Bool
    var activeColor: Color
    var inactiveTint: Color
    var inactiveBg: Color = Color.white

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(active ? Color.white : inactiveTint)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Capsule().fill(active ? activeColor : inactiveBg))
            .overlay(Capsule().strokeBorder(active ? activeColor : inactiveTint.opacity(0.38), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.93 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}


/// 原声（蓝，半透明）与录音（绿）RMS 波形叠加图，统一振幅比例尺便于比较响度与节奏位置
private struct WaveformOverlayView: View {
    let ref: [Double]
    let rec: [Double]

    var body: some View {
        Canvas { ctx, size in
            let n = max(ref.count, rec.count, 1)
            let peak = max(ref.max() ?? 0.01, rec.max() ?? 0.01, 0.05)
            let slot = size.width / CGFloat(n)
            let barW = max(1, slot * 0.58)
            for i in 0..<n {
                let x = (CGFloat(i) + 0.5) * slot - barW / 2
                if i < ref.count {
                    let h = max(2, CGFloat(ref[i] / peak) * size.height * 0.94)
                    let rect = CGRect(x: x, y: (size.height - h) / 2, width: barW, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: barW / 2), with: .color(Theme.primaryBlue.opacity(0.42)))
                }
                if i < rec.count {
                    let h = max(2, CGFloat(rec[i] / peak) * size.height * 0.94)
                    let rect = CGRect(x: x + barW * 0.18, y: (size.height - h) / 2, width: barW * 0.68, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: barW / 2), with: .color(Theme.brandGreenDark.opacity(0.85)))
                }
            }
        }
    }
}

// MARK: - 查看全部小节弹窗

private struct AllSectionsSheet: View {
    @ObservedObject var session: PracticeSession
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("课程目录 · \(session.course.title)").font(.title3.weight(.heavy)).foregroundStyle(Theme.heading)
                Spacer()
                Button("关闭") { dismiss() }.toyOutline()
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(session.course.sections, id: \.id) { sec in
                        Button {
                            session.switchToSection(sec)
                            dismiss()
                        } label: {
                            HStack {
                                Text("第 \(sec.n) 节").font(.body.weight(.bold))
                                Text("\(sec.startLabel)–\(sec.endLabel) · \(sec.sentences.count) 句")
                                    .font(.caption).foregroundStyle(Theme.textSecondary)
                                if app.courseLibrary.markedSection(for: session.course.id) == sec.n {
                                    BrandBadge(text: "正在学标记", color: Theme.brandGreen, filled: true)
                                }
                                Spacer()
                                if sec.n == session.section.n {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.brandGreen)
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 14).fill(sec.n == session.section.n ? Theme.greenTint : Theme.softGray))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(22)
        .frame(minWidth: 640, minHeight: 460)
    }
}
