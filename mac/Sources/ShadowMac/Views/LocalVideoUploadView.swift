import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ShadowCore

/// 本地视频上传与一站式学习内容生成弹窗：
/// 支持拖拽或选择 .mp4/.mov/.m4v（H.264 & HEVC，无 65MB 限制），自动复制到 ShadowingTalkVideo 并生成全套学习内容。
struct LocalVideoUploadView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var inspection: LocalVideoInspection? = nil
    @State private var inspecting = false
    @State private var title = ""
    @State private var subtitleURL: URL? = nil
    @State private var autoEnrich = true
    @State private var autoOpen = LocalVideoManager.autoOpenWhenReady
    @State private var localError = ""
    @State private var isDropTargeted = false
    @State private var duplicateCourse: Video? = nil
    @State private var allowDuplicateImport = false
    @State private var checkingRemoteSync = false
    @State private var remoteSyncMatch: RemoteVideoSyncSummary? = nil
    @State private var ignoreRemoteSync = false
    @State private var selectedAudioTrackID: Int32 = 0
    @State private var submitted = false
    @StateObject private var trackPreview = LocalVideoTrackPreviewPlayer()

    private var destDir: URL { LocalVideoManager.currentDirectoryURL }
    private var freeSpaceText: String {
        if let bytes = LocalVideoManager.freeDiskSpaceBytes(at: destDir) {
            return LocalVideoPolicy.formatByteSize(bytes)
        }
        return "未知"
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Theme.borderGray)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    dropZoneCard

                    if let info = inspection {
                        previewMetaCard(info)
                        if let dup = duplicateCourse, !allowDuplicateImport {
                            duplicateWarningCard(dup)
                        }
                        if checkingRemoteSync {
                            SurfaceCard(padding: 12) {
                                HStack(spacing: 10) {
                                    ProgressView().controlSize(.small)
                                    Text("正在按视频 MD5（\(info.videoMd5.prefix(12))…）查询服务器是否已有现成讲解…")
                                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.primaryBlueDark)
                                    Spacer()
                                }
                            }
                        } else if let remote = remoteSyncMatch, !ignoreRemoteSync {
                            remoteSyncMatchCard(remote)
                        }
                        if info.audioTracks.count > 1 {
                            audioTrackPickerCard(info)
                        }
                        courseConfigCard(info)
                        autoContentSummaryCard(info)
                    }

                    if !localError.isEmpty || !app.importModel.errorMessage.isEmpty {
                        Text(localError.isEmpty ? app.importModel.errorMessage : localError)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.red)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.red.opacity(0.08)))
                    }

                    if submitted || app.importModel.isRunning {
                        progressCard
                    }

                    footerActions
                }
                .padding(20)
            }
        }
        .frame(width: 780, height: 680)
        .background(Theme.warmCardBg.opacity(0.4))
        .onDisappear { trackPreview.stop() }
    }

    // MARK: - 顶栏

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("上传本地视频学习").font(.system(size: 22, weight: .heavy)).foregroundStyle(Theme.heading)
                Text("支持 MP4 / MOV / M4V（H.264 与 HEVC，无 65MB 限制）。自动复制到本地视频目录并生成字幕、中文翻译、逐句语法精讲与思维导图。")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if app.importModel.isRunning {
                Button("最小化到后台") { dismiss() }
                    .toyOutline(Theme.primaryBlueDark, fontSize: 12)
            } else {
                Button("关闭") { dismiss() }
                    .toyOutline(Theme.textSecondary, fontSize: 12)
            }
        }
        .padding(20)
        .background(Color.white)
    }

    // MARK: - 拖拽 / 选择区

    private var dropZoneCard: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(isDropTargeted ? Theme.brandGreen.opacity(0.18) : Theme.skyLight)
                    .frame(width: 52, height: 52)
                Image(systemName: inspecting ? "hourglass" : "film.stack.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.brandGreenDark)
            }
            if inspecting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在解析视频元数据、封面帧并计算文件 MD5…").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.heading)
                }
            } else {
                Text(inspection == nil ? "拖入本地英语视频到此处，或点击下方按钮选择" : "已选择：\(inspection!.fileName)（可重新拖入或点击更换）")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                Text("原生免转码支持 MP4 / MOV / M4V · 存入目录：\(destDir.path)（可用 \(freeSpaceText)）")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            HStack(spacing: 10) {
                Button(inspection == nil ? "选择本地视频…" : "更换视频…") { pickVideoFile() }
                    .toyPrimary(Theme.brandGreen, fontSize: 12.5)
                    .disabled(app.importModel.isRunning || inspecting)
                Button("更改存储目录…") {
                    dismiss()
                    app.selection = .settings
                }
                .toyOutline(Theme.textSecondary, fontSize: 12)
                .disabled(app.importModel.isRunning)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .padding(.horizontal, 16)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(isDropTargeted ? Theme.greenTint : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(
                    isDropTargeted ? Theme.brandGreen : Theme.borderGray,
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1.5, dash: [7, 5])
                )
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    // MARK: - 视频元数据预览卡

    private func previewMetaCard(_ info: LocalVideoInspection) -> some View {
        SurfaceCard(padding: 14) {
            HStack(spacing: 14) {
                Group {
                    if let img = info.thumbnail {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            Theme.softGray
                            Image(systemName: "video.fill").font(.title2).foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
                .frame(width: 152, height: 86)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 6) {
                    Text(info.fileName)
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.heading)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        BrandBadge(text: info.fileExtension.uppercased(), color: Theme.primaryBlue)
                        BrandBadge(text: info.codec, color: Theme.violet)
                        if info.width > 0 && info.height > 0 {
                            BrandBadge(text: "\(info.width)×\(info.height)", color: Theme.teal)
                        }
                        BrandBadge(text: LocalVideoPolicy.formatDuration(info.durationSec), color: Theme.orange)
                        BrandBadge(text: LocalVideoPolicy.formatByteSize(info.fileSizeBytes), color: Theme.brandGreenDark)
                    }
                    Text("上传时将复制副本到「\(destDir.lastPathComponent)」文件夹，不删除你的原始文件 · MD5 \(info.videoMd5.prefix(12))…")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func duplicateWarningCard(_ dup: Video) -> some View {
        SurfaceCard(padding: 14) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 20)).foregroundStyle(Theme.amber)
                VStack(alignment: .leading, spacing: 3) {
                    Text("检测到该视频可能已导入过").font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.heading)
                    Text("已有课程：《\(dup.title)》").font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                Spacer()
                Button("直接去学习") {
                    dismiss()
                    Task { await app.openCourse(dup, origin: .shelf) }
                }
                .toyPrimary(Theme.brandGreen, fontSize: 12)
                Button("仍作为新课程导入") {
                    allowDuplicateImport = true
                }
                .toyOutline(Theme.textSecondary, fontSize: 12)
            }
        }
    }

    private func remoteSyncMatchCard(_ remote: RemoteVideoSyncSummary) -> some View {
        SurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(Theme.primaryBlue.opacity(0.14)).frame(width: 36, height: 36)
                        Image(systemName: "icloud.and.arrow.down.fill")
                            .font(.system(size: 18)).foregroundStyle(Theme.primaryBlueDark)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("服务器已存在相同视频的课程讲解（MD5 完全匹配）")
                                .font(.system(size: 13.5, weight: .heavy)).foregroundStyle(Theme.heading)
                            BrandBadge(text: remote.enrichmentState == "ready_full" ? "已完整生成" : "云端缓存", color: Theme.brandGreen)
                        }
                        Text("云端课程：《\(remote.title)》 · \(remote.totalSections) 小节 · \(remote.totalSentences) 句 · 中文字幕 \(remote.zhDone) 句 · 逐句精讲 \(remote.lessonsDone) 张\(remote.hasAudio ? " · 含跟读音频 (\(LocalVideoPolicy.formatByteSize(remote.audioSizeBytes)))" : "")\(remote.hasMindMap ? " · 含思维导图" : "")")
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                HStack(spacing: 10) {
                    Button("从服务器拉取讲解与课程（免等待）") {
                        submitPullFromServer()
                    }
                    .toyPrimary(Theme.primaryBlue, shadow: Theme.primaryBlueDark, fontSize: 12.5)
                    .disabled(app.importModel.isRunning)

                    Button("忽略云端，本机重新生成") {
                        ignoreRemoteSync = true
                    }
                    .toyOutline(Theme.textSecondary, fontSize: 12)
                    .disabled(app.importModel.isRunning)
                    Spacer()
                }
            }
        }
    }

    // MARK: - 多音轨选择与试听卡（国语 / 粤语 / 英语三语视频必选英语轨）

    private func audioTrackPickerCard(_ info: LocalVideoInspection) -> some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.badge.magnifyingglass")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.orangeDeep)
                    Text("检测到多音轨视频（共 \(info.audioTracks.count) 条音轨），请选择英语原声轨")
                        .font(.system(size: 13.5, weight: .heavy)).foregroundStyle(Theme.heading)
                    Spacer()
                    BrandBadge(text: "避免字幕错乱", color: Theme.orange)
                }
                Text("多语种视频（如国/粤/英三语）必须选中英语音轨，系统将仅导出并识别该条音轨，绝不混音。若音轨未标语言，请点右侧「试听 8 秒」听辨哪一条是英文原声。")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 6) {
                    ForEach(info.audioTracks) { track in
                        let isSelected = (selectedAudioTrackID == track.id)
                        let isPlaying = (trackPreview.playingTrackID == track.id)
                        let isLoading = (trackPreview.loadingTrackID == track.id)
                        HStack(spacing: 10) {
                            Button {
                                selectedAudioTrackID = track.id
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                                        .font(.system(size: 15))
                                        .foregroundStyle(isSelected ? Theme.brandGreen : Theme.textSecondary)
                                    Text(track.displayLabel)
                                        .font(.system(size: 12.5, weight: isSelected ? .bold : .medium))
                                        .foregroundStyle(Theme.heading)
                                    if track.isLikelyEnglish {
                                        BrandBadge(text: "推荐英语", color: Theme.brandGreen)
                                    } else if track.isDefaultEnabled {
                                        BrandBadge(text: "视频默认轨", color: Theme.textSecondary)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(app.importModel.isRunning)

                            Button {
                                trackPreview.togglePreview(videoURL: info.sourceURL, trackID: track.id)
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
                            .disabled(app.importModel.isRunning)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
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

                if !trackPreview.errorMessage.isEmpty {
                    Text(trackPreview.errorMessage)
                        .font(.system(size: 11.5)).foregroundStyle(Theme.red)
                }
            }
        }
    }

    // MARK: - 标题与字幕配置卡

    private func courseConfigCard(_ info: LocalVideoInspection) -> some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("课程标题").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.heading)
                    TextField("输入课程标题（留空默认取文件名）", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .disabled(app.importModel.isRunning)
                }

                HStack(spacing: 10) {
                    Button("附带外挂字幕（SRT / VTT）") { pickSubtitleFile() }
                        .toyOutline(Theme.primaryBlueDark, fontSize: 12)
                        .disabled(app.importModel.isRunning)
                    if let s = subtitleURL {
                        Text(s.lastPathComponent)
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                            .lineLimit(1)
                        Button("清除") { subtitleURL = nil }
                            .buttonStyle(.borderless).font(.system(size: 11.5)).foregroundStyle(Theme.red)
                            .disabled(app.importModel.isRunning)
                    } else {
                        Text("未附带字幕：自动使用本机 Whisper 离线识别（兜底 macOS 语音识别）")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - 一站式自动生成说明

    private func autoContentSummaryCard(_ info: LocalVideoInspection) -> some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "sparkles").foregroundStyle(Theme.violet)
                    Text("上传后自动生成全套学习内容").font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.heading)
                    Spacer()
                    Toggle("自动生成中文与逐句语法精讲", isOn: $autoEnrich)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                        .disabled(app.importModel.isRunning)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                    featureBullet("英文字幕与词级时间轴（含连读/弱读/语块）")
                    featureBullet("视频真实封面截帧与原视频同步画面")
                    featureBullet("中文字幕翻译（首节优先，全课自动补齐）", dim: !autoEnrich)
                    featureBullet("逐句语法拆解、发音要点与核心短语精讲卡", dim: !autoEnrich)
                    featureBullet("课程思维导图与时间轴大纲（节点跳句）")
                    featureBullet("完整支持七步跟读 / 100LS / 查词 / FSRS / SOE")
                }

                if info.durationSec >= 1800 && autoEnrich {
                    Text("提示：该视频超过 30 分钟，系统会采用「优先可学 + 后台全量补齐」策略：第 1 小节中文与语法精讲就绪即可立即开练，其余小节在后台分批补齐且支持随时暂停/继续。")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.orangeDeep)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.amber.opacity(0.12)))
                }

                Toggle("第 1 小节就绪后自动打开课程开始学习", isOn: $autoOpen)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                    .onChange(of: autoOpen) { LocalVideoManager.autoOpenWhenReady = $0 }
                    .disabled(app.importModel.isRunning)
            }
        }
    }

    private func featureBullet(_ text: String, dim: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: dim ? "circle" : "checkmark.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(dim ? Theme.textSecondary : Theme.brandGreen)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(dim ? Theme.textSecondary : Theme.textPrimary)
                .lineLimit(1)
        }
    }

    // MARK: - 进度卡片

    private var progressCard: some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(app.importModel.stageTitle.isEmpty ? "准备中…" : app.importModel.stageTitle)
                        .font(.system(size: 13.5, weight: .heavy)).foregroundStyle(Theme.heading)
                    Spacer()
                    Text("\(Int(app.importModel.progress * 100))%")
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.brandGreenDark)
                    if app.importModel.isRunning {
                        Button("取消等待") { app.importModel.cancelImport() }
                            .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Theme.red)
                    }
                }
                ProgressView(value: app.importModel.progress)
                Text(app.importModel.message)
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary).textSelection(.enabled)
                if !app.importModel.logLines.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(app.importModel.logLines.suffix(4).enumerated()), id: \.offset) { _, line in
                            Text("· \(line)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    // MARK: - 底部按钮

    private var footerActions: some View {
        HStack {
            if let dup = duplicateCourse, !allowDuplicateImport {
                Text("请先在上方选择「直接去学习」或「仍作为新课程导入」")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button(app.importModel.isRunning ? "生成中…" : "开始上传并生成课程") {
                submitUpload()
            }
            .toyPrimary(Theme.brandGreen, fontSize: 14)
            .disabled(inspection == nil || app.importModel.isRunning || inspecting || (duplicateCourse != nil && !allowDuplicateImport))
            .opacity((inspection == nil || app.importModel.isRunning || inspecting || (duplicateCourse != nil && !allowDuplicateImport)) ? 0.55 : 1)
        }
    }

    // MARK: - 交互逻辑

    private func pickVideoFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, UTType(filenameExtension: "m4v") ?? .mpeg4Movie]
        panel.message = "选择要学习的本地英语视频（支持 MP4 / MOV / M4V）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadInspection(for: url)
    }

    private func pickSubtitleFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedFileTypes = ["srt", "vtt"]
        panel.message = "选择对应的外挂字幕文件（可选）"
        if panel.runModal() == .OK { subtitleURL = panel.url }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !app.importModel.isRunning, let first = providers.first else { return false }
        first.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            var foundURL: URL?
            if let data = item as? Data {
                foundURL = URL(dataRepresentation: data, relativeTo: nil)
            } else if let u = item as? URL {
                foundURL = u
            } else if let str = item as? String {
                foundURL = URL(string: str)
            }
            guard let url = foundURL else { return }
            Task { @MainActor in
                loadInspection(for: url)
            }
        }
        return true
    }

    private func loadInspection(for url: URL) {
        trackPreview.stop()
        localError = ""
        inspecting = true
        duplicateCourse = nil
        allowDuplicateImport = false
        remoteSyncMatch = nil
        ignoreRemoteSync = false
        checkingRemoteSync = false
        selectedAudioTrackID = 0
        let syncBase = app.srsSyncBase
        Task {
            do {
                let info = try await LocalVideoManager.inspectVideo(url: url)
                await MainActor.run {
                    inspection = info
                    title = info.suggestedTitle
                    subtitleURL = info.autoDetectedSubtitleURL
                    selectedAudioTrackID = info.recommendedAudioTrackID ?? info.audioTracks.first?.id ?? 0
                    duplicateCourse = LocalVideoPolicy.findDuplicate(mediaHash: info.mediaHash, videoMd5: info.videoMd5, in: app.catalog)
                    inspecting = false
                    checkingRemoteSync = true
                }
                let matched = await VideoCloudSyncService.shared.checkRemote(md5: info.videoMd5, baseURL: syncBase)
                await MainActor.run {
                    if inspection?.videoMd5 == info.videoMd5 {
                        remoteSyncMatch = matched
                        checkingRemoteSync = false
                    }
                }
            } catch {
                await MainActor.run {
                    inspection = nil
                    localError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    inspecting = false
                    checkingRemoteSync = false
                }
            }
        }
    }

    private func submitPullFromServer() {
        guard let info = inspection else { return }
        trackPreview.stop()
        localError = ""
        submitted = true
        let trackID: Int32? = selectedAudioTrackID > 0 ? selectedAudioTrackID : info.recommendedAudioTrackID
        app.importModel.startLocalVideoPullFromServer(
            inspection: info,
            title: title,
            selectedAudioTrackID: trackID,
            autoOpen: autoOpen,
            app: app
        )
    }

    private func submitUpload() {
        guard let info = inspection else { return }
        trackPreview.stop()
        localError = ""
        submitted = true
        let trackID: Int32? = selectedAudioTrackID > 0 ? selectedAudioTrackID : info.recommendedAudioTrackID
        app.importModel.startLocalVideoUpload(
            inspection: info,
            title: title,
            subtitleURL: subtitleURL,
            selectedAudioTrackID: trackID,
            autoEnrich: autoEnrich,
            autoOpen: autoOpen,
            app: app
        )
    }
}
