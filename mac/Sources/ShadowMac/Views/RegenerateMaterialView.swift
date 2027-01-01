import SwiftUI
import ShadowCore

/// 「重新生成学习素材」弹窗：选择内置算法 / 本地 Whisper / 大模型语义断句（本地 Ollama 或远端大模型），
/// 勾选字幕、中文、AI 精讲卡，选择缓存到本地 / 服务器（或额外推送远端服务器），实时展示进度与结果。
struct RegenerateMaterialSheet: View {
    @EnvironmentObject var app: AppState
    @Environment(\.dismiss) private var dismiss

    let course: Video
    var initialSectionN: Int = 0
    var initialLessonsOnly: Bool = false

    @State private var modelsInfo: MaterialModelsInfo?
    @State private var modelsLoading = true
    @State private var engine = "segment"

    @State private var taskSubtitles = true
    @State private var taskZh = true
    @State private var taskLessons = false
    @State private var zhForce = false

    @State private var modelSource = "local_ollama" // local_ollama | remote_llm
    @State private var ollamaModel = "qwen2.5:14b"
    @State private var zhModel = "hy-mt2:latest"
    @State private var remoteModel = ""
    @State private var llmBaseOverride = ""
    @State private var llmKeyInput = ""

    @State private var lessonScope = "window20" // window20（默认 20 句成本闸门） | section | all
    @State private var confirmAllCost = false
    @State private var sectionN = 1

    @State private var cacheLocal = true
    @State private var cacheServer = true
    @State private var downloadAudio = false
    @State private var pushRemote = false
    @State private var pushRemoteBase = ""

    @State private var jobId: String?
    @State private var job: MaterialJob?
    @State private var running = false
    @State private var errorText = ""
    @State private var appliedText = ""
    @State private var pollTask: Task<Void, Never>?

    private var totalSents: Int { course.sections.reduce(0) { $0 + $1.sentences.count } }

    private var selectedTasks: [String] {
        var out: [String] = []
        if taskSubtitles { out.append("subtitles") }
        if taskZh { out.append("zh") }
        if taskLessons { out.append("lessons") }
        return out
    }

    private var canStart: Bool {
        !running && !selectedTasks.isEmpty && (cacheLocal || cacheServer || !pushRemoteBase.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("重新生成学习素材").font(.system(size: 21, weight: .heavy)).foregroundStyle(Theme.heading)
                    Text("《\(course.title)》").font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                Spacer()
                if let j = job, !j.isRunning {
                    Button("关闭") { dismiss() }.buttonStyle(.bordered)
                } else {
                    Button("后台运行 / 关闭") { pollTask?.cancel(); dismiss() }.buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !running && job == nil {
                        engineSection
                        tasksSection
                        modelSection
                        cacheSection
                    }
                    if let err = errorText.isEmpty ? nil : errorText {
                        SurfaceCard(padding: 12) {
                            Label(err, systemImage: "exclamationmark.triangle.fill")
                                .font(.callout).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if job != nil {
                        progressCard
                    }
                }
                .padding(24)
            }

            Divider()
            HStack(spacing: 12) {
                Text("当前字幕模型源：" + modelSourceLabel)
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                Spacer()
                if running {
                    Button("后台继续") { dismiss() }.buttonStyle(.bordered)
                } else if job?.isDone == true {
                    Button("完成") { dismiss() }.toyPrimary(fontSize: 14)
                } else {
                    Button("取消") { dismiss() }.buttonStyle(.bordered)
                    Button {
                        if taskLessons && lessonScope == "all" {
                            confirmAllCost = true
                        } else {
                            startRegenerate(confirmCost: false)
                        }
                    } label: {
                        Label("开始生成并缓存", systemImage: "sparkles")
                    }
                    .toyPrimary(fontSize: 14)
                    .disabled(!canStart)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(minWidth: 700, idealWidth: 740, minHeight: 640, idealHeight: 760)
        .alert("确认批量生成全课精讲？", isPresented: $confirmAllCost) {
            Button("取消", role: .cancel) {}
            Button("确认生成（约 \(lessonScopeTargetCount) 句）") { startRegenerate(confirmCost: true) }
        } message: {
            Text("全课精讲最多处理 \(lessonScopeTargetCount) 句，将消耗较多 LLM Token 与时间。默认推荐「当前起 20 句」小窗口。覆盖前会自动备份原版到本机，可随时找回。")
        }
        .onAppear {
            let marked = app.courseLibrary.markedSection(for: course.id) ?? 0
            sectionN = initialSectionN > 0 ? initialSectionN : (marked > 0 ? marked : (course.sections.first?.n ?? 1))
            if initialLessonsOnly {
                taskSubtitles = false; taskZh = false; taskLessons = true
            }
            pushRemoteBase = AppDefaults.defaultBase
            loadModels()
        }
        .onDisappear { pollTask?.cancel() }
    }

    private var modelSourceLabel: String {
        if modelSource == "local_ollama" {
            return "本地 Ollama（\(ollamaModel)）"
        }
        return "远端大模型（\(effectiveRemoteModel.isEmpty ? "服务端已配模型" : effectiveRemoteModel)）"
    }

    private var effectiveRemoteModel: String {
        if !remoteModel.trimmingCharacters(in: .whitespaces).isEmpty { return remoteModel.trimmingCharacters(in: .whitespaces) }
        return modelsInfo?.llm?.model ?? ""
    }

    // MARK: - 区块

    private var engineSection: some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("1. 英文字幕重生成引擎").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.heading)
                ForEach(modelsInfo?.engines ?? Self.fallbackEngines) { opt in
                    Button {
                        engine = opt.id
                        taskSubtitles = true
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: engine == opt.id ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(engine == opt.id ? Theme.brandGreen : Theme.textSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(opt.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                                    if opt.id == "whisper" {
                                        BrandBadge(text: whisperBadgeText, color: (modelsInfo?.whisper.modelReady ?? false) ? Theme.brandGreen : Theme.amber)
                                    }
                                }
                                Text(opt.subtitle).font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                        }
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(engine == opt.id ? Theme.greenTint : Theme.surface2))
                    }
                    .buttonStyle(.plain)
                }
                if modelsLoading {
                    Text("正在读取模型与引擎状态…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private static let fallbackEngines: [MaterialEngineOption] = [
        MaterialEngineOption(id: "segment", title: "内置算法重切（推荐）", subtitle: "重拉官方 CC 字幕与 ASR 词级时间，新分句算法修复 0.8s 碎段", localOnly: false),
        MaterialEngineOption(id: "whisper", title: "本地 Whisper 模型识别", subtitle: "本机 faster-whisper 离线语音识别，重出英文字幕与逐词时间", localOnly: true),
        MaterialEngineOption(id: "llm", title: "大模型语义断句精修", subtitle: "选本地 Ollama 或远端大模型理解语义断句，时间轴仍取真实词级时间", localOnly: false),
    ]

    private var whisperBadgeText: String {
        guard let w = modelsInfo?.whisper else { return "检测中" }
        if w.modelReady && w.runtimeReady { return "模型已就绪" }
        return "首次使用将自动准备"
    }

    private var tasksSection: some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("2. 处理内容").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.heading)
                Toggle("重生成英文字幕与逐词时间轴（含 0.8s 碎段治理）", isOn: $taskSubtitles)
                    .font(.callout)
                HStack(spacing: 14) {
                    Toggle("生成 / 补齐中文字幕", isOn: $taskZh).font(.callout)
                    Toggle("强制全部重翻", isOn: $zhForce).font(.caption).disabled(!taskZh)
                }
                HStack(spacing: 12) {
                    Toggle("生成 AI 精讲学习卡（释义 / 语法 / 发音 / 技巧）", isOn: $taskLessons).font(.callout)
                }
                if taskLessons {
                    HStack(spacing: 12) {
                        Picker("精讲范围", selection: $lessonScope) {
                            Text("当前起 20 句（省 Token）").tag("window20")
                            Text("仅当前/指定小节").tag("section")
                            Text("全课（最多 160 句）").tag("all")
                        }
                        .pickerStyle(.segmented).frame(maxWidth: 460)
                        Text("本次范围共 \(lessonScopeTargetCount) 句 · 覆盖前自动备份原版字幕与精讲到本机 ~/.parrot_shadowing/course_backups（保留最近 6 版）")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                }
                if (taskZh && !taskSubtitles) || taskLessons || (taskSubtitles && taskLessons) {
                    HStack(spacing: 10) {
                        Text("关联小节（优先翻译 / 精讲）").font(.caption).foregroundStyle(Theme.textSecondary)
                        Picker("", selection: $sectionN) {
                            ForEach(course.sections, id: \.n) { s in
                                Text("P\(s.n)").tag(s.n)
                            }
                        }
                        .frame(width: 110)
                        Text("共 \(totalSents) 句 · 中文 \(course.sections.flatMap(\.sentences).filter { !$0.zh.isEmpty }.count)/\(totalSents)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    HStack(spacing: 10) {
                        Text("当前/指定小节（优先处理）").font(.caption).foregroundStyle(Theme.textSecondary)
                        Picker("", selection: $sectionN) {
                            ForEach(course.sections, id: \.n) { s in
                                Text("第 \(s.n) 节").tag(s.n)
                            }
                        }
                        .frame(width: 130)
                    }
                }
            }
        }
    }

    private var modelSection: some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text("3. 模型来源（用于断句 / 翻译 / 精讲）").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.heading)
                Picker("", selection: $modelSource) {
                    Text("本地模型（Ollama）").tag("local_ollama")
                    Text("远端大模型").tag("remote_llm")
                }
                .pickerStyle(.segmented).frame(width: 360)

                if modelSource == "local_ollama" {
                    let models = modelsInfo?.ollamaModels ?? []
                    if models.isEmpty && !modelsLoading {
                        Text("未检测到运行中的本机 Ollama。可改用「远端大模型」，或启动 Ollama 后重试。")
                            .font(.caption).foregroundStyle(Theme.orangeDeep)
                    }
                    HStack(spacing: 12) {
                        Text("断句 / 精讲模型").font(.caption).frame(width: 110, alignment: .leading)
                        Picker("", selection: $ollamaModel) {
                            ForEach(candidateChatModels(models), id: \.self) { Text($0).tag($0) }
                        }
                        .frame(maxWidth: 280)
                    }
                    if taskZh {
                        HStack(spacing: 12) {
                            Text("中文翻译模型").font(.caption).frame(width: 110, alignment: .leading)
                            Picker("", selection: $zhModel) {
                                ForEach(zhCandidateModels(models), id: \.self) { Text($0).tag($0) }
                            }
                            .frame(maxWidth: 280)
                            Text("推荐 hy-mt2 翻译模型").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    Text("本机离线运行，不消耗云端额度，密钥不出本机。").font(.caption2).foregroundStyle(Theme.textSecondary)
                } else {
                    HStack(spacing: 12) {
                        Text("模型名称").font(.caption).frame(width: 86, alignment: .leading)
                        TextField("如 deepseek-chat", text: $remoteModel)
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                        if let llm = modelsInfo?.llm, llm.configured {
                            Text("服务端当前：\(llm.model)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 12) {
                        Text("接口 Base").font(.caption).frame(width: 86, alignment: .leading)
                        TextField(modelsInfo?.llm?.base ?? "留空则使用服务端已配置的接口地址", text: $llmBaseOverride)
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 360)
                    }
                    HStack(spacing: 12) {
                        Text("API Key").font(.caption).frame(width: 86, alignment: .leading)
                        SecureField(modelsInfo?.llm?.hasKey == true ? "留空使用服务端已保存密钥（不回显）" : "输入 API Key（仅本次任务使用）", text: $llmKeyInput)
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 360)
                    }
                    Text("Key 只作为本次请求参数传给当前引擎的临时调用，不写日志、不改全局配置、不下发给其他客户端。")
                        .font(.caption2).foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    private var cacheSection: some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 9) {
                Text("4. 缓存与保存位置").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.heading)
                Toggle("缓存到本地（写入 Mac 课程磁盘缓存与本机引擎，立即生效）", isOn: $cacheLocal).font(.callout)
                Toggle("缓存到服务器（写入服务端持久化覆盖库，重启不丢，电视端同步使用）", isOn: $cacheServer).font(.callout)
                Toggle("同时预缓存本课音频到服务端磁盘", isOn: $downloadAudio).font(.callout)
                Divider().opacity(0.5)
                HStack(spacing: 8) {
                    Toggle("同时推送到另一台远端服务器", isOn: $pushRemote).font(.caption)
                    if pushRemote {
                        TextField("如 http://152.136.109.23:8765", text: $pushRemoteBase)
                            .textFieldStyle(.roundedBorder).font(.caption).frame(maxWidth: 280)
                    }
                }
                if !cacheLocal && !cacheServer {
                    Text("请至少勾选「缓存到本地」或「缓存到服务器」之一（或开启推送）。")
                        .font(.caption2).foregroundStyle(Theme.orangeDeep)
                }
            }
        }
    }

    private var progressCard: some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: jobIconName).font(.system(size: 20)).foregroundStyle(jobColor)
                    Text(job?.stage ?? "提交任务中").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.heading)
                    Spacer()
                    Text("\(Int(((job?.progress ?? 0) * 100).rounded()))%")
                        .font(.callout.weight(.bold)).foregroundStyle(Theme.brandGreenDark)
                }
                ProgressView(value: job?.progress ?? 0.02).tint(Theme.brandGreen)
                Text(job?.message ?? "已提交…").font(.callout).foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if let steps = job?.steps, !steps.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(steps.enumerated()), id: \.offset) { _, st in
                            HStack(spacing: 8) {
                                Image(systemName: st.status == "done" ? "checkmark.circle.fill" : (st.status == "warn" ? "exclamationmark.circle.fill" : "clock.fill"))
                                    .font(.caption).foregroundStyle(st.status == "done" ? Theme.brandGreen : (st.status == "warn" ? Theme.orange : Theme.primaryBlue))
                                Text(st.name).font(.caption.weight(.semibold)).frame(width: 110, alignment: .leading)
                                Text(st.detail).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(2)
                            }
                        }
                    }
                    .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Theme.surface2))
                }

                if let j = job, j.isDone {
                    HStack(spacing: 8) {
                        if j.cachedLocal { BrandBadge(text: "已缓存本地", color: Theme.brandGreen) }
                        if j.cachedServer { BrandBadge(text: "已写入服务端", color: Theme.primaryBlue) }
                        if !j.pushedRemote.isEmpty {
                            BrandBadge(text: j.pushedRemote.hasPrefix("失败") ? j.pushedRemote : "已推送远端", color: j.pushedRemote.hasPrefix("失败") ? Theme.orange : Theme.brandGreen)
                        }
                    }
                    let s = j.stats
                    Text("结果统计：\(s.sections) 节 / \(s.sentences) 句 · 中文 \(s.zhDone)/\(s.zhTotal) · <1.15s 短句 \(s.shortBelow1_15s) 句 · AI 精讲卡 \(s.aiLessons) 张")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if !appliedText.isEmpty {
                    Label(appliedText, systemImage: "checkmark.seal.fill").font(.caption.weight(.semibold)).foregroundStyle(Theme.brandGreenDark)
                }
            }
        }
    }

    private var jobIconName: String {
        guard let j = job else { return "hourglass" }
        if j.status == "done" { return "checkmark.circle.fill" }
        if j.status == "error" { return "xmark.octagon.fill" }
        return "arrow.triangle.2.circlepath"
    }

    private var jobColor: Color {
        guard let j = job else { return Theme.primaryBlue }
        if j.status == "done" { return Theme.brandGreen }
        if j.status == "error" { return Theme.red }
        return Theme.primaryBlue
    }

    // MARK: - 数据与任务

    private func candidateChatModels(_ models: [String]) -> [String] {
        var list = models.filter { !$0.lowercased().contains("hy-mt") }
        if list.isEmpty { list = models }
        if !ollamaModel.isEmpty && !list.contains(ollamaModel) { list.insert(ollamaModel, at: 0) }
        return list
    }

    private func zhCandidateModels(_ models: [String]) -> [String] {
        var list = models.filter { $0.lowercased().contains("hy-mt") || $0.lowercased().contains("translate") }
        for m in models where !list.contains(m) { list.append(m) }
        if list.isEmpty { list = [zhModel] }
        return list
    }

    private func loadModels() {
        modelsLoading = true
        Task {
            do {
                let info = try await APIClient.shared.fetchMaterialModels(app.baseURL)
                await MainActor.run {
                    modelsInfo = info
                    let models = info.ollamaModels
                    if !models.contains(ollamaModel) || ollamaModel.lowercased().contains("hy-mt") {
                        let nonTrans = models.filter { !$0.lowercased().contains("hy-mt") }
                        if let pref = nonTrans.first(where: { $0.contains("qwen2.5") }) ?? nonTrans.first ?? models.first {
                            ollamaModel = pref
                        }
                    }
                    if !zhModel.isEmpty, !models.contains(zhModel) {
                        zhModel = models.first(where: { $0.lowercased().contains("hy-mt") }) ?? models.first ?? zhModel
                    }
                    if let llm = info.llm {
                        remoteModel = llm.model
                        if modelSource == "local_ollama" && models.isEmpty && llm.configured && !llm.isLocal {
                            modelSource = "remote_llm"
                        }
                    }
                    modelsLoading = false
                }
            } catch {
                await MainActor.run { modelsLoading = false }
            }
        }
    }

    private var lessonScopeTargetCount: Int {
        let secs = course.sections.sorted { $0.n < $1.n }
        let chosen = secs.first(where: { $0.n == sectionN }) ?? secs.first
        guard let chosen else { return 0 }
        switch lessonScope {
        case "section":
            return chosen.sentences.count
        case "window20":
            let start = chosen.startMs
            let fromHere = secs.flatMap(\.sentences).filter { $0.startMs >= start }
            return min(20, fromHere.count)
        default:
            return min(160, secs.flatMap(\.sentences).count)
        }
    }

    private func startRegenerate(confirmCost: Bool = false) {
        errorText = ""
        appliedText = ""
        running = true
        job = nil
        let tasks = selectedTasks
        if tasks.isEmpty {
            running = false
            errorText = "请至少勾选一项处理内容"
            return
        }
        // 若只处理中文/精讲而未选英文字幕，服务端仍按 tasks 工作；engine 字段保持合法值
        var body: [String: Any] = [
            "id": course.id,
            "engine": engine,
            "tasks": tasks,
            "modelSource": modelSource,
            "zhForce": zhForce,
            "lessonScope": lessonScope,
            "confirmCost": confirmCost,
            "sectionN": sectionN,
            "prioritySec": sectionN,
            "downloadAudio": downloadAudio,
            "cacheLocal": cacheLocal,
            "cacheServer": cacheServer,
        ]
        if modelSource == "local_ollama" {
            body["model"] = ollamaModel
            body["zhModel"] = zhModel
        } else {
            body["model"] = effectiveRemoteModel
            let b = llmBaseOverride.trimmingCharacters(in: .whitespaces)
            let k = llmKeyInput.trimmingCharacters(in: .whitespaces)
            if !b.isEmpty { body["llmBase"] = b }
            if !k.isEmpty { body["llmKey"] = k }
        }
        if pushRemote {
            let pb = pushRemoteBase.trimmingCharacters(in: .whitespaces)
            if !pb.isEmpty { body["pushRemoteBase"] = pb }
        }

        Task {
            do {
                let jid = try await APIClient.shared.startMaterialRegenerate(app.baseURL, body: body)
                await MainActor.run {
                    jobId = jid
                    job = MaterialJob(jobId: jid, kind: "regenerate", videoId: course.id, status: "running",
                                      stage: "已提交", progress: 0.03, message: "任务已进入后台队列…", steps: [],
                                      stats: MaterialJobStats(), cachedLocal: false, cachedServer: false,
                                      pushedRemote: "", resultVideo: nil)
                    pollTask?.cancel()
                    pollTask = Task { await pollLoop(jid) }
                }
            } catch {
                await MainActor.run {
                    running = false
                    errorText = "启动失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private func pollLoop(_ jid: String) async {
        while !Task.isCancelled {
            if let j = try? await APIClient.shared.fetchMaterialJob(app.baseURL, jobId: jid) {
                await MainActor.run { self.job = j }
                if !j.isRunning {
                    if j.isDone { await applyResult(j) }
                    await MainActor.run { running = false }
                    return
                }
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
    }

    private func applyResult(_ j: MaterialJob) async {
        if let v = j.resultVideo {
            await APIClient.shared.saveVideoDiskCache(v)
            await MainActor.run {
                app.courseCache[course.id] = v
                if app.detailCourse?.id == course.id {
                    app.detailCourse = v
                }
                appliedText = j.cachedServer ? "已应用到当前课程页面，并写入持久化缓存（重启不丢）。" : "已应用到当前课程页面并缓存到本地。"
                if app.activePractice?.course.id == course.id {
                    appliedText += " 当前已打开的练习页保持原字幕，重新进入练习即加载新素材。"
                }
            }
        } else {
            if let fresh = try? await APIClient.shared.video(app.baseURL, course.id, useDiskCache: false) {
                await MainActor.run {
                    app.courseCache[course.id] = fresh
                    if app.detailCourse?.id == course.id { app.detailCourse = fresh }
                }
            }
        }
        await MainActor.run { prefetchRefresh() }
        Task { await app.refreshHealthAndCatalog() }
    }

    private func prefetchRefresh() {
        Task { await app.prefetch.refreshServerStatus(vid: course.id) }
    }
}

/// AI 精讲卡查看弹窗
struct AILessonCardsSheet: View {
    let cards: [AILessonCard]
    let courseTitle: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("AI 精讲学习卡 · \(cards.count) 张").font(.title3.weight(.heavy)).foregroundStyle(Theme.heading)
                Spacer()
                Button("关闭") { dismiss() }.buttonStyle(.bordered)
            }
            .padding(20)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(cards) { c in
                        SurfaceCard(padding: 14) {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(String(format: "%02d:%02d  %@", (c.startMs / 1000) / 60, (c.startMs / 1000) % 60, c.english))
                                    .font(.system(size: 13.5, weight: .bold)).foregroundStyle(Theme.heading)
                                if !c.zh.isEmpty { Text("释义：" + c.zh).font(.callout).foregroundStyle(Theme.brandGreenDark) }
                                if !c.grammar.isEmpty { Text("语法：" + c.grammar).font(.caption).foregroundStyle(Theme.textPrimary) }
                                if !c.sound.isEmpty { Text("发音：" + c.sound).font(.caption).foregroundStyle(Theme.textPrimary) }
                                if !c.tip.isEmpty { Text("技巧：" + c.tip).font(.caption).foregroundStyle(Theme.textSecondary) }
                                if !c.keyPhrases.isEmpty {
                                    HStack(spacing: 6) {
                                        Text("核心短语：").font(.caption.weight(.semibold)).foregroundStyle(Theme.violet)
                                        ForEach(c.keyPhrases, id: \.self) { kp in
                                            BrandBadge(text: kp, color: Theme.violet)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 760, height: 680)
    }
}
