import SwiftUI

/// Parrot Shadowing 2.0 — Open-Canvas Immersive Audio Studio (Backed by PracticeViewModel)
struct PracticeView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var saved: SavedExpressionStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appReduceMotion) private var reduceMotion

    @StateObject private var vm: PracticeViewModel
    @State private var subtitleSwipeOffset: CGFloat = 0
    @State private var swipeThresholdReached = false
    @State private var playOrbLongPressed = false

    init(material: Material, section: Material.Section?, initialTrack: LearningTrack) {
        _vm = StateObject(wrappedValue: PracticeViewModel(material: material, section: section, initialTrack: initialTrack))
    }

    var body: some View {
        ZStack {
            PageBackdrop(
                accent: vm.recorder.isRecording ? Brand.red : (vm.recorder.isEvaluating ? Brand.violet : vm.track.color),
                breathing: false
            )

            GeometryReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 20) {
                        // Layer 1: Top Bar + Interactive Stage Timeline
                        VStack(spacing: 10) {
                            topBar
                            StageTimelineView(
                                track: vm.track,
                                currentStep: vm.step,
                                isPreview: vm.preview != nil
                            ) { vm.previewStep($0) }
                        }

                        if vm.preview != nil { previewBanner }

                        if vm.hasVideoMedia {
                            SlidingPillBar(
                                items: [false, true],
                                selection: vm.showVideoStage,
                                activeFill: Brand.buttonFill,
                                inactiveFill: Brand.surface2,
                                scrollable: false,
                                spacing: 8
                            ) { next in
                                vm.showVideoStage = next
                            } label: { isVideo, selected in
                                HStack(spacing: 5) {
                                    Image(systemName: isVideo ? "video.fill" : "waveform")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text(isVideo ? "视频与画中画" : "音频核心")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(selected ? Brand.onPrimary : Brand.muted)
                                .frame(minHeight: 34)
                            }
                            .frame(maxWidth: 260)
                        }

                        // Layer 2: Floating Open-Canvas Audio Core or Native 16:9 Video + PiP
                        if vm.hasVideoMedia && vm.showVideoStage {
                            VideoStageCard(player: vm.audio.player)
                        } else {
                            PracticeOpenStageCenterpiece(
                                clock: vm.audio.clock,
                                meter: vm.recorder.meter,
                                track: vm.track,
                                step: vm.step,
                                coreState: vm.audioCoreState,
                                rangeStart: vm.activeRangeStart,
                                rangeEnd: vm.activeRangeEnd,
                                compact: proxy.size.height < 520,
                                sevenLaps: vm.progress.sevenLaps,
                                sevenTarget: vm.target,
                                drillDone: vm.currentDrillCount,
                                drillTarget: vm.effectiveDrillTarget,
                                drillCountdown: vm.followCountdown,
                                drillCountdownTotal: vm.followCountdownTotal,
                                drillNotice: vm.drillNotice,
                                blindRounds: vm.progress.blindRounds,
                                sentenceBlindCount: vm.sentenceBlindCount,
                                blindSections: vm.blindSections,
                                selectedBlindSectionId: vm.selectedBlindSectionId,
                                selectedBlindSectionRounds: vm.activeBlindSectionRounds,
                                isRecordingBusy: vm.isRecordingBusy,
                                onTapCore: {
                                    guard !vm.playDisabled, !vm.isRecordingBusy else { return }
                                    vm.togglePlay()
                                },
                                onCancelEvaluation: { vm.cancelSOEEvaluation() },
                                onSelectDrillTarget: { vm.updateDrillTarget($0) },
                                onSelectBlindSection: { vm.selectBlindSection($0) }
                            )
                        }

                        // Layer 3: Floating Centered Cinema Subtitles
                        cinemaSubtitleStage

                        if let notice = vm.interruptionNotice { Notice(text: notice) }
                        stageAdvanceRow
                    }
                    .frame(maxWidth: AppMetrics.maxReadingWidth)
                    .padding(.horizontal, proxy.size.width <= 375 ? AppMetrics.compactMargin : AppMetrics.margin)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                    .padding(.bottom, 20)
                }
            }
        }
        .foregroundStyle(Brand.ink)
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .simultaneousGesture(edgeBackSwipeGesture)
        .safeAreaInset(edge: .bottom) { floatingPlayerDock }
        .sheet(item: $vm.sheet) { item in sheetContent(item) }
        .confirmationDialog("保存位置并退出？", isPresented: $vm.exit) {
            Button("保存并退出") { vm.flushSessionTime(); vm.stopAndClear(); vm.persist(); dismiss() }
            Button("继续练习", role: .cancel) {}
        } message: { Text("将保存当前阶段与句子位置；未完成的整遍不会计入。") }
        .confirmationDialog("重置当前学习阶段？", isPresented: $vm.confirmResetStage) {
            Button("重置当前阶段", role: .destructive) { vm.resetCurrentStageProgress() }
            Button("取消", role: .cancel) {}
        } message: { Text("将重置本阶段的训练计数，不影响其他阶段、课程或本机收藏。") }
        .alert("学习提示", isPresented: Binding(get: { vm.message != nil || vm.audio.error != nil }, set: { if !$0 { vm.message = nil; vm.audio.error = nil } })) {
            Button("好", role: .cancel) { vm.message = nil; vm.audio.error = nil }
        } message: { Text(vm.message ?? vm.audio.error ?? "") }
        .onAppear {
            AppShortcutRouter.shared.isPracticeScreenActive = true
            OrientationLock.apply(.allButUpsideDown)
            vm.attach(store: store, saved: saved)
        }
        .onDisappear {
            AppShortcutRouter.shared.isPracticeScreenActive = false
            OrientationLock.apply(.portrait)
            vm.handleDisappear()
        }
        .onChange(of: scenePhase) { _, value in vm.handleScenePhase(value) }
        .transaction { if reduceMotion { $0.animation = nil; $0.disablesAnimations = true } }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                vm.flushSessionTime(); vm.stopAndClear(); vm.persist(); dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .frame(width: 40, height: 40)
                    .background(Brand.surface, in: Circle())
                    .overlay(Circle().stroke(Brand.cardLine, lineWidth: 0.75))
            }
            .buttonStyle(PressScaleButtonStyle())
            .accessibilityLabel("退出训练")

            Spacer(minLength: 4)

            VStack(spacing: 2) {
                Text(vm.track.englishTag)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(vm.track.color)
                Text(vm.material.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                vm.sheet = .controls
                Haptics.selection()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .frame(width: 40, height: 40)
                    .background(Brand.surface, in: Circle())
                    .overlay(Circle().stroke(Brand.cardLine, lineWidth: 0.75))
            }
            .buttonStyle(PressScaleButtonStyle())
            .accessibilityLabel("训练控制与设置")
        }
        .frame(height: 46)
    }

    // MARK: - Preview Banner

    private var previewBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Badge("阶段预览", color: Brand.amber)
                Text("\(vm.track.title) · \(vm.track.names[vm.step])")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
            }
            HStack(spacing: 10) {
                if !vm.textOnly {
                    Button("从此阶段开始") { vm.activatePreview() }
                        .buttonStyle(PrimaryButtonStyle(accent: vm.track == .hundred ? Brand.violet : nil))
                }
                Button("取消") { vm.cancelPreview() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .contentSurface(padding: 14, radius: 18, accentBorder: Brand.amber)
    }

    // MARK: - Cinema Subtitles Stage

    private var cinemaSubtitleStage: some View {
        VStack(spacing: 14) {
            if vm.holdChinese {
                Notice(text: "中文字幕未全部就绪，默认等待。")
                Button("提前听声音") { vm.earlyChinese = true }
                    .buttonStyle(GhostButtonStyle())
                    .disabled(vm.preview != nil)
            }

            if let current = vm.current {
                VStack(spacing: 14) {
                    // Header row: compact sentence index on left, non-wrapping micro actions on right
                    HStack(spacing: 8) {
                        RollingNumberText(text: String(format: "%02d / %02d", vm.index + 1, max(vm.sentences.count, 1)))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(Brand.tertiary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 4)
                        if vm.showEnglishSubtitle {
                            ViewThatFits(in: .horizontal) {
                                subtitleMicroActions(current)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    subtitleMicroActions(current)
                                }
                                .fixedSize(horizontal: false, vertical: true)
                                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                            }
                        }
                    }

                    if vm.showEnglishSubtitle || vm.showChineseSubtitle {
                        VStack(spacing: 12) {
                            if vm.showEnglishSubtitle {
                                KineticSentenceView(
                                    clock: vm.audio.clock,
                                    sentence: current,
                                    isPlaying: vm.audio.playing,
                                    showAnnotations: vm.showAnnotations,
                                    onTapWord: { word, hints in vm.openGlossary(word, hints: hints, resetHistory: true) }
                                )
                            }
                            if vm.showChineseSubtitle {
                                Text(current.translation?.isEmpty == false ? current.translation! : "本句译文暂缺")
                                    .chineseTranslation()
                                    .foregroundStyle(Brand.tertiary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 108, alignment: .top)
                        .padding(.vertical, 8)
                        .offset(x: subtitleSwipeOffset)
                        .opacity(1.0 - min(0.16, abs(Double(subtitleSwipeOffset)) / 140.0))
                        .contextMenu {
                            Button {
                                guard !vm.isRecordingBusy else { return }
                                vm.stopAndClear(); vm.sheet = .aiLesson
                            } label: {
                                Label("AI 精讲本句", systemImage: "sparkles")
                            }
                            Button {
                                vm.save(text: current.text, kind: .sentence, translation: current.translation)
                            } label: {
                                Label("收藏整句", systemImage: "bookmark")
                            }
                            if vm.showEnglishSubtitle {
                                Button {
                                    guard !vm.isRecordingBusy else { return }
                                    vm.stopAndClear(); vm.phraseMode = false; vm.selectedWords = []; vm.collectionFeedback = nil; vm.sheet = .words
                                } label: {
                                    Label("选择单词 / 短语", systemImage: "text.cursor")
                                }
                            }
                            Button {
                                UIPasteboard.general.string = current.text
                                Haptics.selection()
                            } label: {
                                Label("复制英文", systemImage: "doc.on.doc")
                            }
                        }
                    } else {
                        Button {
                            guard !vm.playDisabled, !vm.isRecordingBusy else { return }
                            vm.togglePlay()
                        } label: {
                            VStack(spacing: 6) {
                                Text("专注倾听声音")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(Brand.ink)
                                Text(vm.postureMode ? "跟读姿势已开启 · 轻触此处播放/暂停" : "轻触此处播放/暂停 · 点下方 EN / CN 显示字幕")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Brand.tertiary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 108, alignment: .center)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if vm.allowedSentenceIndices.count > 1 {
                        sentenceStepper.padding(.top, 4)
                    }
                }
            } else {
                Notice(text: "无逐句字幕，可直接完整播放本机媒体。")
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .simultaneousGesture(sentenceSwipeGesture)
    }

    private func subtitleMicroActions(_ current: Material.Sentence) -> some View {
        HStack(spacing: 6) {
            inlineMicroAction("精讲", icon: "sparkles", tint: Brand.violet) {
                guard !vm.isRecordingBusy else { vm.message = "请先结束录音与评分。"; return }
                vm.stopAndClear()
                vm.sheet = .aiLesson
            }
            inlineMicroAction("选短语", icon: "text.cursor", tint: Brand.cyan) {
                guard !vm.isRecordingBusy else { vm.message = "请先结束录音与评分。"; return }
                vm.stopAndClear(); vm.phraseMode = false; vm.selectedWords = []; vm.collectionFeedback = nil; vm.sheet = .words
            }
            inlineMicroAction("收藏", icon: "bookmark", tint: Brand.cyan) {
                vm.save(text: current.text, kind: .sentence, translation: current.translation)
            }
            if !vm.hundred && vm.step == 5 {
                inlineMicroAction(vm.hardSentences.contains(vm.index) ? "已标" : "难点", icon: vm.hardSentences.contains(vm.index) ? "star.fill" : "star", tint: Brand.amber) {
                    if vm.hardSentences.contains(vm.index) { vm.hardSentences.remove(vm.index) }
                    else { vm.hardSentences.insert(vm.index) }
                    Haptics.selection()
                }
            }
        }
    }

    private func inlineMicroAction(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(tint.opacity(0.09), in: Capsule())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.95))
    }

    private var sentenceStepper: some View {
        let disabled = vm.preview != nil || vm.allowedSentenceIndices.count < 2 || vm.isRecordingBusy
        return HStack(spacing: 14) {
            Button { vm.changeSentence(-1) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
                    Text("上一句").font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Brand.ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Brand.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Brand.cardLine, lineWidth: 1))
                .shadow(color: Brand.cardShadow, radius: 10, y: 3)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PressScaleButtonStyle(scale: 0.96))

            Button { vm.changeSentence(1) } label: {
                HStack(spacing: 6) {
                    Text("下一句").font(.system(size: 15, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(Brand.ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Brand.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Brand.cardLine, lineWidth: 1))
                .shadow(color: Brand.cardShadow, radius: 10, y: 3)
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PressScaleButtonStyle(scale: 0.96))
        }
        .opacity(disabled ? 0.35 : 1)
        .disabled(disabled)
    }

    private var edgeBackSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                guard value.startLocation.x <= 26,
                      !vm.isRecordingBusy,
                      value.translation.width > 72,
                      abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                Haptics.selection()
                vm.flushSessionTime()
                vm.stopAndClear()
                vm.persist()
                dismiss()
            }
    }

    private var dockSwipeUpGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                guard !vm.isRecordingBusy,
                      value.translation.height < -42,
                      abs(value.translation.height) > abs(value.translation.width) * 1.5 else { return }
                vm.sheet = .controls
                Haptics.selection()
            }
    }

    private var sentenceSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                guard value.startLocation.x > 26 else { return }
                let horizontal = value.translation.width
                let vertical = value.translation.height
                guard abs(horizontal) > abs(vertical) * 1.25 else { return }
                guard vm.preview == nil, !vm.isRecordingBusy, vm.allowedSentenceIndices.count > 1 else { return }
                // Soft rubber-band resistance (max ±26pt) so swipe feels responsive without jarring layout
                let damped = max(-26, min(26, horizontal * 0.28))
                subtitleSwipeOffset = damped
                let crossed = abs(horizontal) > 60
                if crossed && !swipeThresholdReached {
                    swipeThresholdReached = true
                    Haptics.lap()
                } else if !crossed && swipeThresholdReached {
                    swipeThresholdReached = false
                }
            }
            .onEnded { value in
                guard value.startLocation.x > 26 else {
                    withAnimation(AppMotion.springSettle(reduceMotion)) { subtitleSwipeOffset = 0 }
                    return
                }
                let horizontal = value.translation.width
                let vertical = value.translation.height
                let shouldSwitch = abs(horizontal) > 60 && abs(horizontal) > abs(vertical) * 1.35
                    && vm.preview == nil && !vm.isRecordingBusy && vm.allowedSentenceIndices.count > 1
                swipeThresholdReached = false
                if shouldSwitch {
                    vm.changeSentence(horizontal < 0 ? 1 : -1)
                }
                withAnimation(AppMotion.springSettle(reduceMotion)) {
                    subtitleSwipeOffset = 0
                }
            }
    }

    @ViewBuilder private var stageAdvanceRow: some View {
        VStack(spacing: 8) {
            if vm.preview == nil && vm.canTrain && !vm.textOnly && !(vm.hundred && vm.step == 4) {
                Button(vm.stageCompletionLabel) { vm.triggerStageCompletion() }
                    .buttonStyle(GhostButtonStyle(color: vm.track.color))
            }
            if vm.textOnly {
                Notice(text: "纯文本预览，不计训练遍数。")
            } else if !vm.hasMedia {
                Notice(text: "本机媒体不可用，请返回课程详情下载。")
            }
        }
    }

    // MARK: - Layer 4: Seekable Timeline + Quick Strip + Spatial Floating Control Dock

    private var floatingPlayerDock: some View {
        VStack(spacing: 8) {
            if let remaining = vm.followCountdown {
                HStack(spacing: 10) {
                    Image(systemName: "timer")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Brand.onPrimary)
                    Text("跟读倒计时 \(remaining) 秒 · 自动确认并重播")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Brand.onPrimary)
                    Spacer()
                    ProgressView(value: Double(vm.currentDrillCount), total: Double(max(vm.effectiveDrillTarget, 1)))
                        .progressViewStyle(.linear)
                        .tint(Brand.onPrimary)
                        .frame(width: 62)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Brand.buttonFill, in: Capsule())
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            } else {
                PracticeSeekSlider(
                    clock: vm.audio.clock,
                    rangeStart: vm.activeRangeStart,
                    rangeEnd: vm.activeRangeEnd,
                    trackColor: vm.track.color,
                    disabled: vm.playDisabled || vm.isRecordingBusy
                ) { targetSec in
                    vm.seekInteractive(to: targetSec)
                }
            }

            HStack(spacing: 6) {
                // Speed pill with long-press quick menu (PRD §15.2)
                dockMicroPill(vm.speedLabel, active: vm.audio.speed != 1.0) {
                    vm.sheet = .controls; Haptics.selection()
                }
                .contextMenu {
                    ForEach(PlayerModel.speeds, id: \.self) { sp in
                        Button { vm.selectSpeed(sp) } label: {
                            Label(sp == 1.0 ? "1.0×" : String(format: "%.2g×", sp), systemImage: abs(vm.audio.speed - sp) < 0.01 ? "checkmark" : "gauge.medium")
                        }
                    }
                }

                if vm.current != nil && vm.canTrain && vm.preview == nil && !(vm.hundred && vm.step == 3) {
                    dockMicroPill("LOOP", active: vm.loopSentence) { vm.toggleSentenceLoop() }
                }
                dockMicroPill("EN", active: vm.showEnglishSubtitle) { vm.toggleSubtitle(.english) }
                dockMicroPill("CN", active: vm.showChineseSubtitle) { vm.toggleSubtitle(.chinese) }
                if vm.fullUnit && vm.canTrain && vm.preview == nil {
                    dockMicroPill(vm.isFullUnitActive ? "取消\(vm.fullUnitDisplayLabel)" : vm.fullUnitDisplayLabel, active: !vm.manualSentencePlayback) {
                        vm.toggleFullUnit()
                    }
                }
                Spacer(minLength: 0)
                Button {
                    vm.sheet = .controls; Haptics.selection()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Brand.secondaryInk)
                        .frame(width: 32, height: 30)
                        .background(Brand.surface2, in: Capsule())
                }
                .buttonStyle(PressScaleButtonStyle())
                .accessibilityLabel("更多训练设置")
            }
            .padding(.horizontal, 4)

            HStack(alignment: .center, spacing: 6) {
                dockNavButton("上一步", icon: "backward.end.fill", disabled: vm.step <= 0 || vm.isRecordingBusy) {
                    vm.navigateStep(-1)
                }

                Button { vm.replay() } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .frame(width: 44, height: 44)
                        .background(Brand.surface2, in: Circle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .disabled(vm.playDisabled || vm.isRecordingBusy)
                .opacity((vm.playDisabled || vm.isRecordingBusy) ? 0.35 : 1)
                .accessibilityLabel("重听")

                // Hero Play / Pause Orb (Native Button for 100% reliable tap + simultaneous long-press loop)
                Button {
                    if playOrbLongPressed {
                        playOrbLongPressed = false
                        return
                    }
                    vm.togglePlay()
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: vm.isPlaying
                                        ? [vm.track.color, vm.track.color.opacity(0.84)]
                                        : [Brand.buttonFill, Brand.buttonFillPressed],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.45), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.0
                            )
                        Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(vm.isPlaying ? Color.white : Brand.onPrimary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .frame(width: 64, height: 64)
                    .shadow(color: Brand.floatShadow, radius: 14, y: 5)
                    .contentShape(Circle())
                    .scaleEffect(vm.isPlaying ? 1.03 : 1)
                    .animation(AppMotion.springPop(reduceMotion), value: vm.isPlaying)
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.92))
                .disabled(vm.playDisabled || vm.isRecordingBusy)
                .opacity((vm.playDisabled || vm.isRecordingBusy) ? 0.35 : 1)
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.48)
                        .onEnded { _ in
                            guard !vm.playDisabled, !vm.isRecordingBusy else { return }
                            playOrbLongPressed = true
                            vm.startLoop()
                        }
                )
                .accessibilityLabel(vm.playControlLabel)
                .accessibilityHint("长按开启单句循环")

                Button {
                    vm.stopAndClear(); vm.persist(); Haptics.selection()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .frame(width: 44, height: 44)
                        .background(Brand.surface2, in: Circle())
                }
                .buttonStyle(PressScaleButtonStyle())
                .disabled(!vm.canStopPlayback || vm.isRecordingBusy)
                .opacity((!vm.canStopPlayback || vm.isRecordingBusy) ? 0.35 : 1)
                .accessibilityLabel("停止播放")

                if vm.canRecord {
                    RecordMicButtonLeaf(
                        meter: vm.recorder.meter,
                        isRecording: vm.recorder.isRecording,
                        isEvaluating: vm.recorder.isEvaluating,
                        disabled: vm.playDisabled,
                        onPressBegan: { vm.recordPressBegan() },
                        onPressEnded: { vm.recordPressEnded() },
                        onAccessibilityToggle: { vm.accessibilityToggleRecord() }
                    )
                }

                dockNavButton("下一步", icon: "forward.end.fill", disabled: vm.step >= vm.track.names.count - 1 || vm.isRecordingBusy) {
                    vm.navigateStep(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .glassOverlay(radius: 30)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .background(Brand.paper.opacity(0.92), ignoresSafeAreaEdges: .bottom)
        .simultaneousGesture(dockSwipeUpGesture)
        .animation(AppMotion.micro(reduceMotion), value: vm.followCountdown)
    }

    private func dockMicroPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(active ? Brand.onPrimary : Brand.secondaryInk)
                .padding(.horizontal, 10)
                .frame(minHeight: 30)
                .background(active ? vm.track.color : Brand.surface2, in: Capsule())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.95))
        .disabled(vm.isRecordingBusy)
    }

    private func dockNavButton(_ title: String, icon: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(Brand.secondaryInk)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(disabled)
        .opacity(disabled ? 0.32 : 1)
        .accessibilityLabel(title)
    }

    // MARK: - Sheets

    @ViewBuilder private func sheetContent(_ item: PracticeSheet) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch item {
                    case .controls:
                        PracticeControlsSheet(
                            track: vm.track,
                            speed: vm.audio.speed,
                            canFullUnit: vm.fullUnit && vm.canTrain && vm.preview == nil,
                            fullUnitLabel: vm.fullUnitDisplayLabel,
                            isFullUnitActive: vm.isFullUnitActive,
                            showEnglish: vm.showEnglishSubtitle,
                            showChinese: vm.showChineseSubtitle,
                            hasAnnotations: vm.material.hasStudyAnnotations,
                            showAnnotations: vm.showAnnotations,
                            allowInfiniteLoop: !(vm.hundred && vm.step == 3),
                            loopSentence: vm.loopSentence,
                            postureMode: vm.postureMode,
                            canReset: vm.preview == nil && vm.canTrain,
                            onSelectSpeed: { vm.selectSpeed($0); vm.sheet = nil },
                            onToggleFullUnit: { vm.toggleFullUnit(); vm.sheet = nil },
                            onToggleEnglish: { vm.toggleSubtitle(.english) },
                            onToggleChinese: { vm.toggleSubtitle(.chinese) },
                            onToggleAnnotations: {
                                if vm.material.hasStudyAnnotations { vm.showAnnotations.toggle(); Haptics.selection() }
                                else { vm.message = "本课暂无连读标注数据。" }
                            },
                            onToggleLoop: { vm.toggleSentenceLoop(); vm.sheet = nil },
                            onTogglePosture: { vm.togglePosture(); vm.sheet = nil },
                            onOpenStages: { vm.openStages() },
                            onOpenRules: { vm.sheet = .rules },
                            onResetStage: { vm.sheet = nil; vm.confirmResetStage = true }
                        )
                    case .stages:
                        stagePicker
                    case .words:
                        wordPicker
                    case .glossary:
                        DictionarySheetView(
                            word: vm.glossaryWord,
                            historyCount: vm.glossaryHistory.count,
                            hints: vm.glossaryHints,
                            sentenceText: vm.current?.text,
                            youdaoDetail: vm.youdaoDetail,
                            youdaoLoading: vm.youdaoLoading,
                            youdaoError: vm.youdaoError,
                            collectionFeedback: vm.collectionFeedback,
                            onSpeak: { text, lang in vm.wordSpeaker.speak(text, language: lang) },
                            onLookupWord: { nextWord in vm.openGlossary(nextWord, hints: [], resetHistory: false) },
                            onGoBack: { vm.popGlossaryHistory() },
                            onRetryYoudao: { vm.triggerYoudaoLookup(force: true) },
                            onSaveWord: { w in vm.save(text: w, kind: .word, translation: nil) }
                        )
                        .onDisappear { vm.wordSpeaker.stop() }
                    case .stageComplete:
                        VStack(alignment: .leading, spacing: 16) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(Brand.success)
                            Text(vm.stageSummaryTitle).pageTitle()
                            Text(vm.stageSummaryDetail).listSub().foregroundStyle(Brand.muted)
                            Button("进入下一阶段") { vm.sheet = nil }
                                .buttonStyle(PrimaryButtonStyle(accent: vm.track == .hundred ? Brand.violet : nil))
                        }
                    case .completion:
                        PracticeCompletionView(
                            title: vm.completionTitle.isEmpty ? "\(vm.track.title) · 完成" : vm.completionTitle,
                            courseTitle: vm.material.title,
                            track: vm.track,
                            sessionSeconds: vm.totalSessionSeconds,
                            sentenceCount: vm.sentences.count,
                            roundsCompleted: vm.hundred && vm.step == 4 ? vm.progress.blindRounds : nil,
                            latestSOEScore: vm.latestEvaluation?.overallInt,
                            onSaveAndExit: { vm.sheet = nil; vm.flushSessionTime(); vm.stopAndClear(); vm.persist(); dismiss() },
                            onStay: { vm.sheet = nil }
                        )
                    case .rules:
                        VStack(alignment: .leading, spacing: 14) {
                            Text(vm.track.names[vm.step]).courseTitle()
                            Text(vm.track.hints[vm.step]).listSub().foregroundStyle(Brand.muted).lineSpacing(4)
                            Divider().overlay(Brand.line)
                            Notice(text: "七步自动阶段需完整单元 1/2/1/3 遍；理解与难点手动推进。100LS 片段听说可选 10/20/30/40 遍（默认 10），读满自动停止，再点单遍重听。")
                            Notice(text: "100LS 第 5 步支持选择「全文 / 第 1 段 / 第 2 段…」盲跟，完整播放或单句循环均自动计入 97 遍。")
                            Notice(text: "支持拖动底部进度条定位、按住麦克风录音评分、声波图与一键 A/B 对比试听。")
                            Notice(text: "手势快捷操作：字幕左右滑动切句 · 长按句子弹出精讲/收藏/复制菜单 · 盲听区轻触播放/暂停 · 长按播放键开启单句循环 · 底部控制栏上滑打开更多设置 · 屏幕左边缘右滑保存并返回。")
                        }
                    case .soe:
                        VoiceAnalysisView(
                            evaluation: vm.latestEvaluation,
                            isPlayingOriginal: vm.audio.playing,
                            originalStart: vm.latestRecordingStart,
                            originalEnd: vm.latestRecordingEnd,
                            originalWaveform: vm.originalWaveform,
                            isPlayingRecording: vm.recorder.isPlayingRecording,
                            recordingWaveform: vm.recorder.recordingWaveform,
                            isABComparing: vm.isABComparing,
                            playbackClock: vm.audio.clock,
                            recorderMeter: vm.recorder.meter,
                            onToggleOriginal: { vm.toggleSOEOriginalPlayback() },
                            onToggleRecording: { vm.toggleSOERecordingPlayback() },
                            onToggleABCompare: { vm.toggleABCompare() },
                            onRecordAgain: { vm.recordAgainFromSheet() }
                        )
                        .onDisappear { vm.stopABCompare(); vm.stopAndClear(); vm.recorder.stopPlayback() }
                    case .aiLesson:
                        if let current = vm.current {
                            AILessonSheetView(
                                kind: "sent",
                                sourceText: current.text,
                                translation: current.translation,
                                bundledNote: current.bundledNote,
                                onSpeak: { text, lang in vm.wordSpeaker.speak(text, language: lang) }
                            )
                            .onDisappear { vm.wordSpeaker.stop() }
                        }
                    }
                }
                .padding(AppMetrics.margin)
                .frame(maxWidth: AppMetrics.maxReadingWidth, alignment: .leading)
            }
            .background(PageBackdrop(accent: vm.track.color))
            .foregroundStyle(Brand.ink)
            .navigationTitle(sheetTitle(item))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { vm.sheet = nil }
                        .font(.system(size: 14, weight: .semibold))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var stagePicker: some View {
        VStack(alignment: .leading, spacing: 16) {
            Notice(text: "点击阶段先进入预览，确认后才会切换本机进度。")
            Picker("轨道", selection: $vm.draftTrack) {
                ForEach(LearningTrack.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: vm.draftTrack) { _, _ in vm.draftStep = 0 }

            VStack(spacing: 0) {
                ForEach(vm.draftTrack.names.indices, id: \.self) { value in
                    Button {
                        vm.draftStep = value
                        vm.preview = StagePreview(track: vm.draftTrack, step: value)
                        vm.reveal = false; vm.earlyChinese = false
                        vm.subtitleOptions = vm.defaultSubtitles(for: vm.draftTrack, step: value)
                        vm.sheet = nil
                    } label: {
                        HStack(spacing: 12) {
                            Text(String(format: "%02d", value + 1))
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .foregroundStyle(vm.draftTrack.color)
                                .frame(width: 28, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(vm.draftTrack.names[value]).listTitle().foregroundStyle(Brand.ink)
                                Text(vm.draftTrack.hints[value]).font(.system(size: 12)).foregroundStyle(Brand.muted).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.muted)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if value < vm.draftTrack.names.count - 1 { Divider().overlay(Brand.line).padding(.leading, 54) }
                }
            }
            .contentSurface(padding: 0, radius: 18)
        }
    }

    private var wordPicker: some View {
        let words = (vm.current?.text ?? "").split(separator: " ").map(String.init)
        return VStack(alignment: .leading, spacing: 16) {
            Toggle("连续选择多词短语", isOn: $vm.phraseMode)
                .tint(Brand.cyan)
                .onChange(of: vm.phraseMode) { _, _ in vm.selectedWords = [] }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84))], spacing: 8) {
                ForEach(words.indices, id: \.self) { value in
                    let isSelected = vm.selectedWords.contains(value)
                    Button(words[value]) {
                        if vm.phraseMode, let first = vm.selectedWords.first {
                            vm.selectedWords = Array(min(first, value)...max(first, value))
                        } else {
                            vm.selectedWords = [value]
                        }
                    }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isSelected ? Brand.onPrimary : Brand.ink)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(isSelected ? Brand.buttonFill : Brand.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(isSelected ? Color.clear : Brand.line, lineWidth: 0.75))
                }
            }
            Button(vm.selectedWords.count > 1 ? "收藏短语到本机" : "收藏单词到本机") {
                let text = vm.selectedWords.filter { words.indices.contains($0) }.map { words[$0] }.joined(separator: " ")
                vm.save(text: text, kind: vm.selectedWords.count > 1 ? .phrase : .word, translation: nil)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(vm.selectedWords.isEmpty)
            if let feedback = vm.collectionFeedback {
                Text(feedback).font(.system(size: 13, weight: .medium)).foregroundStyle(Brand.success)
            }
        }
    }

    private func sheetTitle(_ value: PracticeSheet) -> String {
        switch value {
        case .controls: return "训练控制"
        case .stages: return "切换阶段"
        case .words: return "选择单词 / 短语"
        case .glossary: return "点词词典"
        case .stageComplete: return "阶段完成"
        case .completion: return "训练完成"
        case .rules: return "训练规则"
        case .soe: return "发音分析"
        case .aiLesson: return "AI 句型精讲"
        }
    }
}
