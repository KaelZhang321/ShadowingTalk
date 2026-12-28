import SwiftUI
import ShadowCore

struct PracticeView: View {
    @EnvironmentObject var app: AppState
    @ObservedObject var session: PracticeSession
    @ObservedObject private var player: SegmentPlayer
    @ObservedObject private var recorder: MicRecorder
    @ObservedObject private var urlPreview: SegmentPlayer

    @State private var levels: [Int] = Array(repeating: 3, count: 40)
    @State private var queueFilter = ""

    init(session: PracticeSession) {
        _session = ObservedObject(wrappedValue: session)
        _player = ObservedObject(wrappedValue: session.player)
        _recorder = ObservedObject(wrappedValue: session.recorder)
        _urlPreview = ObservedObject(wrappedValue: session.urlPreview)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if session.mode == .sevenStep {
                stepStrip.padding(.horizontal, 20).padding(.vertical, 9)
            } else {
                freeModeStrip.padding(.horizontal, 20).padding(.vertical, 8)
            }

            if !session.cacheDone && !session.cacheText.isEmpty {
                HStack(spacing: 10) {
                    ProgressView(value: session.cacheFraction).frame(width: 150).tint(Theme.teal)
                    Text(session.cacheText).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }.padding(.horizontal, 22).padding(.top, 6)
            } else if session.cacheDone {
                Text(session.cacheText).font(.caption).foregroundStyle(Color(hex: 0x0E8576))
                    .padding(.horizontal, 22).padding(.top, 4)
            }

            if session.streamPreparing && !session.streamReady {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在云端在线取流（首次拉流通常 3–10 秒）…").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                }.padding(.horizontal, 22).padding(.vertical, 8)
            }

            if session.streamFailed != nil && !session.streamReady {
                noAudioBanner.padding(.horizontal, 20).padding(.bottom, 8)
            }

            HSplitView {
                leftMain
                    .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
                rightPanel
                    .frame(minWidth: 350, idealWidth: 405, maxWidth: 490)
                    .frame(maxHeight: .infinity)
            }
        }
        .background(Theme.surface2)
        .onDisappear { session.preview.stop() }
        .onReceive(recorder.$level) { lv in
            if session.recorder.isRecording {
                levels.append(lv)
                if levels.count > 40 { levels.removeFirst() }
            }
        }
        .sheet(item: $session.selectedWord) { ctx in
            WordCardSheet(ctx: ctx, session: session)
        }
        .sheet(isPresented: $session.showLoopSheet) { LoopSheet(session: session) }
        .sheet(isPresented: $session.aiSheetOpen) { AISentenceSheet(session: session) }
        .sheet(isPresented: $session.summaryOpen) { SummarySheet(session: session) }
    }

    // MARK: - 顶部工具栏

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                session.stopAll()
                app.detailCourse = session.course
                app.detailOrigin = .shelf
                app.selection = .shelf
            } label: {
                Label("小节列表", systemImage: "chevron.left")
            }.buttonStyle(.borderless)

            VStack(alignment: .leading, spacing: 2) {
                Text(session.course.title).font(.headline).lineLimit(1)
                HStack(spacing: 6) {
                    Text("第 \(session.section.n) 节 · \(session.section.startLabel)–\(session.section.endLabel)").font(.caption).foregroundStyle(.secondary)
                    if session.course.audioPlayable {
                        BrandBadge(text: session.course.audioSource == "bilibili" ? "B站音频" : "可播音频", color: Theme.teal)
                    }
                }
            }

            Menu {
                ForEach(session.course.sections, id: \.id) { sec in
                    Button("第 \(sec.n) 节（\(sec.startLabel)–\(sec.endLabel)）· \(sec.sentences.count) 句") {
                        session.switchToSection(sec)
                    }
                }
            } label: {
                Label("切换小节", systemImage: "arrow.triangle.2.circlepath")
            }.menuStyle(.borderedButton).fixedSize()

            Spacer()

            Picker("", selection: Binding(get: { session.mode }, set: { session.switchMode($0) })) {
                Text("自由精听").tag(PracticeMode.freeListen)
                Text("七步跟读").tag(PracticeMode.sevenStep)
            }.pickerStyle(.segmented).frame(width: 158).labelsHidden().help("切换自由精听工作台与七步自动流程")

            Picker("语速", selection: Binding(get: { session.speed }, set: { session.setSpeed($0) })) {
                ForEach([0.6, 0.7, 0.8, 0.9, 1.0, 1.15, 1.3, 1.5], id: \.self) { v in
                    Text(String(format: "%.2gx", v)).tag(Float(v))
                }
            }.frame(width: 78).labelsHidden()

            if session.mode == .sevenStep {
                Button {
                    session.toggleCc()
                } label: {
                    Label(session.ccOn ? "字幕开" : "字幕关", systemImage: session.ccOn ? "captions.bubble.fill" : "captions.bubble")
                }.buttonStyle(.bordered).help("开关英文字幕（快捷键 C）；按 G 循环词下释义模式")

                Button {
                    session.showLoopSheet = true
                } label: {
                    Label("遍数 \(session.loopCfg.slash)", systemImage: "repeat")
                }.buttonStyle(.bordered).help("设置四个自动步骤的复读遍数（快捷键 L）")

                Button {
                    session.toggleQuickMode()
                } label: {
                    Text(session.P.quick ? "快练3步 · 开" : "快练3步")
                        .font(.callout.weight(session.P.quick ? .semibold : .regular))
                }.buttonStyle(.bordered).tint(session.P.quick ? Theme.orange : nil)
            } else {
                Menu {
                    ForEach(SubtitleDisplayMode.allCases) { m in
                        Button(m.title) { session.setSubMode(m) }
                    }
                } label: {
                    Label(session.subMode.title, systemImage: session.subMode.icon)
                }.menuStyle(.borderedButton).fixedSize().help("字幕模式（快捷键 G 循环）")
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 11)
        .background(Theme.surface)
    }

    // MARK: - 步骤条与自由模式工具条

    private var stepStrip: some View {
        let steps = session.P.quick ? Steps.QUICK_STEPS : Array(0..<7)
        return HStack(spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.element) { pos, stepIdx in
                let isCur = session.P.step == stepIdx
                let done = pos < (session.P.quick ? max(0, Steps.quickIndex(session.P.step)) : session.P.step)
                Button {
                    session.jumpToStep(stepIdx)
                } label: {
                    HStack(spacing: 5) {
                        ZStack {
                            Circle().fill(isCur ? Color.white.opacity(0.28) : (done ? Theme.teal : Color.secondary.opacity(0.18)))
                                .frame(width: 20, height: 20)
                            Text("\(pos + 1)").font(.system(size: 11, weight: .bold))
                                .foregroundStyle(isCur ? Color.white : (done ? Color.white : Color.primary))
                        }
                        Text(session.P.quick ? Steps.QUICK_NAMES[pos] : Steps.shortName(stepIdx))
                            .font(.system(size: 13, weight: isCur ? .semibold : .regular))
                        if Steps.USER[stepIdx] {
                            Image(systemName: "hand.point.up.left.fill").font(.system(size: 10)).opacity(0.75)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .foregroundStyle(isCur ? Color.white : Color.primary)
                    .background(Capsule().fill(isCur ? Theme.orange : (done ? Theme.teal.opacity(0.12) : Color.primary.opacity(0.05))))
                }
                .buttonStyle(.plain)
                .help(Steps.HINT[stepIdx])
            }
            Spacer()
            Text(session.P.quick ? "快练第 \(session.P.stepNo)/3 步" : "第 \(session.P.step + 1)/7 步")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var freeModeStrip: some View {
        HStack(spacing: 12) {
            Label("自由精听工作台", systemImage: "slider.horizontal.3").font(.callout.weight(.semibold)).foregroundStyle(Theme.orangeDeep)
            Text("点句即播 · 右侧可切逐句/全文/精讲 · 快捷键 G 切字幕 · A 开 AB 循环")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 4) {
                Text("字号").font(.caption).foregroundStyle(.secondary)
                Button { session.adjustFontSize(-2) } label: { Text("A-").font(.caption) }.buttonStyle(.bordered).controlSize(.small)
                Text("\(Int(session.fontSize))").font(.caption.monospacedDigit()).frame(width: 22)
                Button { session.adjustFontSize(2) } label: { Text("A+").font(.caption) }.buttonStyle(.bordered).controlSize(.small)
            }
        }
    }

    // MARK: - 无音频提示

    private var noAudioBanner: some View {
        SurfaceCard(padding: 12) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "speaker.slash.circle.fill").font(.title2).foregroundStyle(Theme.red)
                VStack(alignment: .leading, spacing: 3) {
                    Text("该课程当前无可用在线音频源").font(.body.weight(.semibold))
                    Text(session.streamFailed ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button("重试取流") { session.retryStream() }.buttonStyle(.bordered)
                Button("换一门可播放课程") { app.switchToPlayableCourse() }
                    .buttonStyle(.borderedProminent).tint(Theme.orange)
                if !session.sentences.isEmpty {
                    Button("字幕练习手动推进") { session.advanceManualSubtitleOnly() }
                        .buttonStyle(.link)
                }
            }
        }
    }

    // MARK: - 左侧主区域

    @ViewBuilder private var leftMain: some View {
        if session.sentences.isEmpty {
            segmentOnlyPanel
        } else {
            sentencePanel
        }
    }

    private var sentencePanel: some View {
        let s = session.curSentence
        let showText = session.subMode != .hidden && (session.mode == .freeListen || session.ccOn)
        let showGloss = showText && session.subMode == .gloss
        let absElapsed = player.currentAbsMs - Double(s?.startMs ?? 0)
        let activeWord = (session.P.playing && showText && player.isPlaying) ? (s?.wordIndexAt(elapsedMs: absElapsed) ?? -1) : -1
        let durMs = s?.durMs ?? 1
        let lapProgress = min(1, max(0, (player.currentAbsMs - Double((s?.startMs ?? 0) - PracticeSession.leadMs)) / Double(durMs + PracticeSession.leadMs + PracticeSession.tailMs)))

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SurfaceCard(padding: 22) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            BrandBadge(text: session.mode == .freeListen ? "第 \(session.P.s + 1) / \(session.sentences.count) 句 · 自由精听"
                                       : (session.P.quick ? Steps.QUICK_NAMES[max(0, Steps.quickIndex(session.P.step))] : session.stepLabel), color: Theme.orange)
                            if showText {
                                Picker("", selection: Binding(get: { session.subMode }, set: { session.setSubMode($0) })) {
                                    Text("原文").tag(SubtitleDisplayMode.english)
                                    Text("词下释义").tag(SubtitleDisplayMode.gloss)
                                }.pickerStyle(.segmented).frame(width: 142).labelsHidden()
                            } else {
                                Button("显示字幕 (C)") { session.setSubMode(.english) }
                                    .buttonStyle(.borderless).font(.caption).foregroundStyle(Theme.orangeDeep)
                            }
                            Spacer()
                            Button {
                                session.toggleCurrentSentencePhrase()
                            } label: {
                                let saved = s.map { app.isPhraseSaved(english: $0.text, vid: session.course.id, startMs: $0.startMs) } ?? false
                                Label(saved ? "已存短语" : "收藏短语", systemImage: saved ? "star.fill" : "star")
                                    .font(.caption.weight(.medium))
                            }.buttonStyle(.borderless).foregroundStyle(Theme.amber)
                            Button {
                                session.openLessonForCurrent()
                            } label: { Label("精讲这句 (P)", systemImage: "sparkles").font(.caption.weight(.semibold)) }
                            .buttonStyle(.borderless).foregroundStyle(Theme.violet)
                            .disabled(s == nil)
                        }

                        if let s {
                            if showGloss {
                                FlowLayout(spacing: 7, rowSpacing: 11) {
                                    ForEach(Array(s.words.enumerated()), id: \.offset) { idx, w in
                                        let gloss = LessonBuilder.wordGloss(deck: app.deck, token: w.w)
                                        let hot = activeWord == idx
                                        Button {
                                            session.tapWord(w.w, wordIdx: idx, sentIdx: session.P.s)
                                        } label: {
                                            VStack(spacing: 3) {
                                                Text(w.w)
                                                    .font(.system(size: session.fontSize, weight: hot ? .bold : .medium))
                                                    .foregroundStyle(hot ? Color.white : Color.primary)
                                                Text(gloss.isEmpty ? "·" : gloss)
                                                    .font(.system(size: max(11, session.fontSize * 0.46)))
                                                    .foregroundStyle(hot ? Color.white.opacity(0.92) : (gloss.isEmpty ? Color.secondary.opacity(0.45) : Color(hex: 0xA84C17)))
                                            }
                                            .padding(.horizontal, 6).padding(.vertical, 4)
                                            .background(RoundedRectangle(cornerRadius: 8).fill(hot ? Theme.orange : Color.primary.opacity(0.025)))
                                        }.buttonStyle(.plain)
                                    }
                                }
                            } else if showText {
                                FlowLayout(spacing: 4, rowSpacing: 10) {
                                    ForEach(Array(s.words.enumerated()), id: \.offset) { idx, w in
                                        Button {
                                            session.tapWord(w.w, wordIdx: idx, sentIdx: session.P.s)
                                        } label: {
                                            Text(w.w)
                                                .font(.system(size: session.fontSize, weight: activeWord == idx ? .bold : .medium))
                                                .foregroundStyle(activeWord == idx ? Color.white : Color.primary)
                                                .padding(.horizontal, 6).padding(.vertical, 3)
                                                .background(RoundedRectangle(cornerRadius: 7).fill(activeWord == idx ? Theme.orange : Color.clear))
                                        }
                                        .buttonStyle(.plain)
                                        .help("点击查看「\(w.w)」词根词缀与讲解")
                                    }
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("字幕已关闭 · 专注听节奏与语调")
                                        .font(.title2.weight(.medium)).foregroundStyle(.secondary)
                                    Text("本句共 \(s.words.count) 个词 · 点击右上角「显示字幕」或按 C 查看原文")
                                        .font(.callout).foregroundStyle(.tertiary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 18)
                            }

                            ProgressView(value: (player.isPlaying || session.P.playing) ? lapProgress : 0)
                                .tint(Theme.orange)

                            HStack(spacing: 12) {
                                Text("句子 \(session.P.s + 1) / \(session.sentences.count)")
                                    .font(.callout.weight(.medium))
                                Text("\(Fmt.fmtMs(s.startMs)) – \(Fmt.fmtMs(s.endMs)) · \(String(format: "%.1f", Double(s.durMs)/1000.0))s · \(s.words.count) 词")
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(session.lapLabel).font(.caption).foregroundStyle(Theme.orangeDeep).lineLimit(1)
                            }

                            if showText && !s.chunks.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("意群切分").font(.caption).foregroundStyle(.secondary)
                                        Text("点击胶囊收藏为短语").font(.caption2).foregroundStyle(.tertiary)
                                    }
                                    FlowLayout(spacing: 8, rowSpacing: 6) {
                                        ForEach(Array(s.chunks.enumerated()), id: \.offset) { _, c in
                                            let saved = session.isChunkSaved(c)
                                            Button { session.toggleChunkPhrase(c) } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: saved ? "star.fill" : "plus").font(.system(size: 9))
                                                    Text(c).font(.callout)
                                                }
                                                .padding(.horizontal, 10).padding(.vertical, 5)
                                                .background(Capsule().fill(saved ? Theme.amber.opacity(0.22) : Theme.teal.opacity(0.12)))
                                            }.buttonStyle(.plain)
                                        }
                                    }
                                }
                            }

                            if showText && !s.changes.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("语流音变提示").font(.caption).foregroundStyle(.secondary)
                                    FlowLayout(spacing: 8, rowSpacing: 6) {
                                        ForEach(Array(s.changes.enumerated()), id: \.offset) { _, c in
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text("\(c.from) · \(c.type) \(Steps.stars(c.type))")
                                                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.orangeDeep)
                                                if !c.hint.isEmpty {
                                                    Text(c.hint).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                                }
                                            }
                                            .padding(.horizontal, 10).padding(.vertical, 6)
                                            .background(RoundedRectangle(cornerRadius: 9).fill(Theme.orange.opacity(0.09)))
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 主控制区
                SurfaceCard(padding: 18) {
                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            Button { session.replay() } label: {
                                Label("重听 (R)", systemImage: "arrow.counterclockwise")
                            }.buttonStyle(.bordered).controlSize(.large)

                            Button { session.handlePrimary() } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: primaryIcon)
                                    Text(session.primaryButtonTitle).font(.body.weight(.semibold))
                                }.frame(minWidth: 156)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(session.P.recording ? Theme.red : Theme.orange)
                            .controlSize(.large)
                            .keyboardShortcut(.defaultAction)

                            Button { session.startShadowRecording() } label: {
                                Label(session.P.recording ? "结束并评分" : "跟读评分 (S)", systemImage: session.P.recording ? "stop.circle.fill" : "mic.fill")
                            }
                            .buttonStyle(.bordered).tint(Theme.red).controlSize(.large)

                            Spacer()

                            Button { session.prevSentence() } label: { Label("上一句", systemImage: "chevron.left") }
                                .buttonStyle(.bordered).help("快捷键 ←")
                            Button { session.nextSentence() } label: { Label("下一句", systemImage: "chevron.right") }
                                .buttonStyle(.bordered).help("快捷键 →")
                        }

                        HStack(spacing: 16) {
                            Button { session.startRecordingImmediately() } label: { Label("立即开口录", systemImage: "bolt.fill") }
                                .buttonStyle(.link).font(.callout)

                            Button {
                                if let s { app.toggleReview(chunk: s.text, vid: session.course.id, sec: session.section.n, si: session.P.s) }
                            } label: {
                                let inR = s.map { app.review.contains($0.text) } ?? false
                                Label(inR ? "移出明日复习" : "加入明日复习", systemImage: inR ? "checkmark.circle.fill" : "plus.circle")
                            }.buttonStyle(.link).font(.callout)

                            Spacer()

                            Text("空格 主控 · R 重听 · S 录音 · G 字幕模式 · A AB循环")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }

                if session.mode == .freeListen {
                    ABTimelineBar(session: session, player: player).padding(.horizontal, 1)
                }

                if session.recorder.isRecording || player.isPreparing {
                    recordingCard
                }

                if let sc = session.lastScore {
                    scoreCard(sc)
                }

                if session.mode == .sevenStep && session.P.step == 5 {
                    hardPracticeCard
                }
            }
            .padding(20)
        }
    }

    private var primaryIcon: String {
        if !session.streamReady { return "arrow.clockwise" }
        if session.P.recording { return "stop.circle.fill" }
        if session.mode == .sevenStep && session.P.isUserStep { return session.P.step == 6 ? "mic.fill" : "checkmark.circle.fill" }
        return player.isPlaying ? "pause.fill" : "play.fill"
    }

    private var recordingCard: some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Circle().fill(Theme.red).frame(width: 9, height: 9)
                    Text(session.recorder.isRecording ? "正在录音 · \(String(format: "%.1f", Double(recorder.elapsedMs) / 1000.0))s" : "正在准备音频…")
                        .font(.callout.weight(.semibold)).foregroundStyle(Theme.red)
                    Spacer()
                    if session.recorder.isRecording {
                        Text("电平 \(recorder.level) / 100").font(.caption).foregroundStyle(.secondary)
                        Button("结束并评分") { session.finishRecordingAndScore() }
                            .buttonStyle(.borderedProminent).tint(Theme.red)
                    }
                }
                if session.recorder.isRecording {
                    GeometryReader { geo in
                        HStack(alignment: .bottom, spacing: 3) {
                            ForEach(Array(levels.enumerated()), id: \.offset) { _, lv in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(lv >= 14 ? Theme.orange : Color.secondary.opacity(0.25))
                                    .frame(width: max(2, (geo.size.width - 39 * 3) / 40), height: max(4, CGFloat(lv) / 100 * geo.size.height))
                            }
                        }
                    }.frame(height: 54)
                }
            }
        }
    }

    private func scoreCard(_ sc: ShadowScore.Result) -> some View {
        SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    ZStack {
                        Circle().fill(Theme.scoreColor(sc.total).opacity(0.15)).frame(width: 74, height: 74)
                        Circle().strokeBorder(Theme.scoreColor(sc.total), lineWidth: 3).frame(width: 74, height: 74)
                        Text(sc.valid ? "\(sc.total)" : "—").font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.scoreColor(sc.total))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("跟读节奏评分 · \(sc.grade)").font(.title3.weight(.semibold))
                        Text("本地信号模型（节奏/完整/停顿/音量/起音），不评判口音好坏、不排名")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("原句 \(sc.refDurMs)ms · \(sc.refWpm) wpm　｜　你的录音 \(sc.recDurMs)ms · \(sc.recWpm) wpm")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if sc.valid {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        subBar("节奏同步", sc.rhythm, 30)
                        subBar("时长完整", sc.complete, 20)
                        subBar("流利停顿", sc.fluency, 20)
                        subBar("音量清晰", sc.volume, 15)
                        subBar("起音响应", sc.onset, 15)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(sc.tips.enumerated()), id: \.offset) { _, tip in
                        Label(tip, systemImage: "lightbulb.fill").font(.callout).foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        if let s = session.curSentence { session.previewSentenceAudio(s) }
                    } label: { Label("试听原声", systemImage: "play.circle") }.buttonStyle(.bordered)
                    Button {
                        session.preview.toggle(path: sc.recPath)
                    } label: {
                        Label(session.preview.playingPath == sc.recPath ? "停止回放" : "试听我的录音",
                              systemImage: session.preview.playingPath == sc.recPath ? "stop.circle" : "ear")
                    }.buttonStyle(.bordered)
                    Button("重新录一遍") { session.startRecordingImmediately() }.buttonStyle(.bordered)
                    Spacer()
                    Button("下一句") { session.nextSentence() }.buttonStyle(.borderedProminent).tint(Theme.orange)
                }

                // 同一句多次练习历史对比（参考 pronunciation-practice-history）
                if let curS = session.curSentence {
                    let history = app.attemptLog.forSentence(vid: session.course.id, startMs: curS.startMs)
                    if !history.isEmpty {
                        Divider()
                        attemptHistoryList(history: history, currentPath: sc.recPath)
                    }
                }
            }
        }
    }

    private func attemptHistoryList(history: [AttemptRecord], currentPath: String) -> some View {
        let best = app.attemptLog.bestForSentence(vid: session.course.id, startMs: session.curSentence?.startMs ?? -1)?.total
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("本句练习历史（共 \(history.count) 次录音）", systemImage: "clock.arrow.circlepath")
                    .font(.callout.weight(.semibold))
                Spacer()
                if let best { Text("最好成绩 \(best) 分").font(.caption).foregroundStyle(Theme.orangeDeep) }
            }
            ForEach(Array(history.prefix(8).enumerated()), id: \.element.id) { idx, r in
                let attemptNo = history.count - idx
                HStack(spacing: 10) {
                    Text("#\(attemptNo)").font(.caption.weight(.bold)).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
                    Text(r.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    BrandBadge(text: r.valid ? "\(r.total) 分 · \(r.grade)" : r.grade, color: r.valid ? Theme.scoreColor(r.total) : .secondary)
                    if r.total == best && r.valid {
                        Image(systemName: "crown.fill").font(.caption).foregroundStyle(Theme.amber).help("本句最佳")
                    }
                    Text("时长 \(String(format: "%.2f", Double(r.durMs) / 1000.0))s").font(.caption2).foregroundStyle(.tertiary)
                    Spacer()
                    Button {
                        if FileManager.default.fileExists(atPath: r.path) {
                            session.preview.toggle(path: r.path)
                        } else {
                            app.showToast("录音文件已不在本机")
                        }
                    } label: {
                        let isThisPlaying = !r.path.isEmpty && session.preview.playingPath == r.path
                        return Label(isThisPlaying ? "停止" : "试听",
                                     systemImage: isThisPlaying ? "stop.circle.fill" : "ear")
                            .font(.caption)
                    }.buttonStyle(.bordered).controlSize(.small)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(!r.path.isEmpty && r.path == currentPath ? Theme.orange.opacity(0.07) : Color.clear))
            }
            if history.count > 8 {
                Text("仅显示最近 8 次，完整历史已计入「学习成长」统计。").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private func subBar(_ title: String, _ val: Int, _ maxV: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title).font(.caption).foregroundStyle(.secondary); Spacer(); Text("\(val) / \(maxV)").font(.caption.weight(.medium)) }
            ProgressView(value: Double(val), total: Double(maxV)).tint(Theme.teal)
        }
    }

    private var hardPracticeCard: some View {
        SurfaceCard(padding: 16) {
            HStack {
                Text("单练难点：当前已勾选 \(session.hardChecked.count) 句").font(.callout.weight(.semibold))
                Spacer()
                Button("重播所有勾选句") { session.playMarkedHardSentences() }.buttonStyle(.bordered)
                Button("继续下一步 →") { session.confirmHardAndContinue() }.buttonStyle(.borderedProminent).tint(Theme.orange)
            }
        }
    }

    // MARK: - 区间泛听（无逐句字幕的 restSections）

    private var segmentOnlyPanel: some View {
        ScrollView {
            VStack {
                Spacer()
                SurfaceCard(padding: 26) {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            BrandBadge(text: "原声区间循环泛听", color: Theme.teal)
                            BrandBadge(text: "本区间无服务端逐句字幕", color: .secondary)
                        }
                        Text("\(session.section.startLabel) – \(session.section.endLabel)")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                        Text("本段时长 \(String(format: "%.1f", Double(session.section.endMs - session.section.startMs)/1000.0)) 秒 · \(session.section.wpm) wpm · 难度 \(session.section.difficulty)")
                            .font(.callout).foregroundStyle(.secondary)

                        ProgressView(value: min(1, max(0, player.currentAbsMs - Double(session.section.startMs)) / Double(max(1, session.section.endMs - session.section.startMs))))
                            .tint(Theme.teal)

                        Text(session.lapLabel).font(.callout).foregroundStyle(Theme.orangeDeep)

                        HStack(spacing: 12) {
                            Button {
                                session.toggleSegmentPlay()
                            } label: {
                                Label(player.isPlaying ? "暂停泛听" : "播放 / 继续", systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                                    .frame(minWidth: 120)
                            }.buttonStyle(.borderedProminent).tint(Theme.orange).controlSize(.large)

                            Button { session.startSegmentLap() } label: { Label("从头播本段", systemImage: "arrow.counterclockwise") }
                                .buttonStyle(.bordered).controlSize(.large)

                            Toggle("循环播放", isOn: $session.segInfiniteLoop).toggleStyle(.switch)
                            Spacer()
                            Button("标记本区间已精听") { session.markRestDone() }.buttonStyle(.bordered)
                        }

                        Divider()
                        Text("服务端仅提供前 \(session.course.sections.count) 个精编小节的逐句字幕；未下发字幕的时间段不伪造文字。可设置 A/B 区间循环泛听，或在「切换小节」菜单选带字幕的小节。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 740)
                Spacer()
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 右侧三页签面板（逐句 / 全文 / 精讲）

    private var rightPanel: some View {
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { session.rightTab }, set: { session.rightTab = $0 })) {
                Text("逐句").tag(0)
                Text("全文").tag(1)
                Text("精讲").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(10)
            .background(Theme.surface)
            .disabled(session.sentences.isEmpty)

            Divider()

            if session.sentences.isEmpty {
                restSectionList
            } else if session.rightTab == 0 {
                sentenceQueueTab
            } else if session.rightTab == 1 {
                FullTranscriptPanel(session: session)
            } else {
                InlineLessonPanel(session: session)
            }
        }
        .background(Theme.surface2.opacity(0.6))
    }

    private var restSectionList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("切换带字幕的精编小节").font(.caption).foregroundStyle(.secondary)
                ForEach(session.course.sections, id: \.id) { sec in
                    Button("第 \(sec.n) 节 · \(sec.sentences.count) 句字幕") { session.switchToSection(sec) }
                        .buttonStyle(.link).font(.callout)
                }
            }.padding(14)
        }
    }

    private var sentenceQueueTab: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("句子队列").font(.headline)
                    Spacer()
                    Text("\(session.P.s + 1)/\(session.sentences.count)").font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(.secondary)
                    TextField("搜索本小节句子…", text: $queueFilter).textFieldStyle(.plain).font(.caption)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.raised))
                if session.mode == .sevenStep && (session.P.step == 3 || session.P.step == 5) {
                    Text("勾选难读的句子，点下方按钮单练")
                        .font(.caption).foregroundStyle(Theme.orangeDeep)
                    Button("重播勾选的 \(session.hardChecked.count) 句") { session.playMarkedHardSentences() }
                        .buttonStyle(.borderedProminent).tint(Theme.orange).controlSize(.small)
                }
            }
            .padding(12)
            .background(Theme.surface)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(session.sentences.enumerated()), id: \.offset) { idx, s in
                            if queueFilter.trimmingCharacters(in: .whitespaces).isEmpty || s.text.localizedCaseInsensitiveContains(queueFilter) {
                                queueRow(idx, s)
                                    .id(idx)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if session.mode == .sevenStep && (session.P.step == 3 || session.P.step == 5) {
                                            if session.hardChecked.contains(idx) { session.hardChecked.remove(idx) }
                                            else { session.hardChecked.insert(idx) }
                                        } else {
                                            session.jumpToSentence(idx)
                                        }
                                    }
                            }
                        }
                    }.padding(10)
                }
                .onChange(of: session.P.s) { newVal in
                    withAnimation { proxy.scrollTo(newVal, anchor: .center) }
                }
                .onAppear {
                    if session.P.step == 3 || session.P.step == 5 {
                        if session.hardChecked.isEmpty { session.initHardChecked() }
                    }
                }
                .onChange(of: session.P.step) { st in
                    if st == 3 || st == 5 { session.initHardChecked() }
                }
            }
        }
    }

    private func queueRow(_ idx: Int, _ s: Sentence) -> some View {
        let cur = session.P.s == idx
        let isHardStep = session.mode == .sevenStep && (session.P.step == 3 || session.P.step == 5)
        let checked = session.hardChecked.contains(idx)
        let showRowText = session.mode == .freeListen || session.ccOn
        let saved = app.isPhraseSaved(english: s.text, vid: session.course.id, startMs: s.startMs)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                if isHardStep {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .foregroundStyle(checked ? Theme.orange : Color.secondary)
                } else {
                    Text("\(idx + 1)").font(.caption.weight(cur ? .bold : .regular))
                        .foregroundStyle(cur ? Theme.orangeDeep : .secondary).frame(width: 20, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 3) {
                    if showRowText {
                        Text(s.text).font(.callout).lineLimit(3).foregroundStyle(cur ? Color.primary : Color.secondary)
                    } else {
                        Text("字幕已关 · \(s.words.count) 词").font(.callout).foregroundStyle(cur ? Theme.orangeDeep : Color.secondary)
                    }
                    Text("\(Fmt.fmtMs(s.startMs)) · \(String(format: "%.1f", Double(s.durMs)/1000))s" + (s.changes.isEmpty ? "" : " · 含 \(s.changes.count) 处音变"))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("AB") { session.loopSentenceAB(idx) }
                    .buttonStyle(.borderless).font(.caption2.weight(.semibold)).foregroundStyle(Theme.orangeDeep).help("循环本句区间")
                Button("精讲") { session.openLessonForSentence(idx) }
                    .buttonStyle(.borderless).font(.caption2).foregroundStyle(Theme.violet).help("生成这句三卡精讲")
                Button {
                    session.P.s = idx
                    session.toggleCurrentSentencePhrase()
                } label: {
                    Image(systemName: saved ? "star.fill" : "star").font(.caption2)
                }.buttonStyle(.borderless).foregroundStyle(saved ? Theme.amber : Color.secondary).help(saved ? "移出短语库" : "收藏本句到短语库")
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 9).fill(cur ? Theme.orange.opacity(0.14) : Color.clear))
        .overlay(alignment: .leading) {
            if cur { RoundedRectangle(cornerRadius: 2).fill(Theme.orange).frame(width: 3).padding(.vertical, 6) }
        }
    }
}
