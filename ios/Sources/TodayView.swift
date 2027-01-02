import SwiftUI

/// Parrot Shadowing 2.0 — Editorial Non-Card-Stack Dynamic Learning Center (Today)
struct TodayView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var saved: SavedExpressionStore
    @EnvironmentObject private var account: AccountSession
    @EnvironmentObject private var sync: CloudSyncManager
    @EnvironmentObject private var srs: FSRS6Store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appReduceMotion) private var reduceMotion
    @AppStorage("settings.dailyGoalMinutes") private var dailyGoalMinutes = 20
    @Binding var tab: AppTab
    @Binding var filter: CourseFilter

    private static let kickerFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE · HH:mm"
        return f
    }()

    @State private var showReview = false
    @State private var animateRing = false
    @State private var ringBreathe = false
    @State private var isVisible = false
    @State private var quickStartTrack: LearningTrack?
    @State private var quickStartMaterial: Material?

    private var continuation: Material? { store.lastMaterial ?? store.visibleOffline.first?.material }
    private var allCourses: [Material] {
        var ids = Set<String>()
        return (store.materials + store.visibleOffline.map(\.material))
            .filter { ids.insert($0.id).inserted }
            .sorted { $0.updatedAt > $1.updatedAt }
    }
    private var recent: [Material] { Array(allCourses.prefix(3)) }
    private var downloadedCount: Int {
        store.visibleOffline.filter { store.availability(for: $0.material).isUsable }.count
    }

    private func studyMaterial(_ material: Material) -> Material {
        if case .stale = store.availability(for: material) { return store.snapshot(for: material)?.material ?? material }
        return material
    }

    private var goalSeconds: Int { max(5, dailyGoalMinutes) * 60 }
    private var todaySeconds: Int { store.studyStats.todaySeconds }
    private var goalProgress: Double { min(1.0, Double(todaySeconds) / Double(goalSeconds)) }
    private var formattedTodayTime: String {
        String(format: "%02d:%02d", todaySeconds / 60, todaySeconds % 60)
    }

    private var headerCopy: (kicker: String, line1: String, line2: String) {
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        let kicker = "PARROT · " + Self.kickerFormatter.string(from: now).uppercased()
        switch hour {
        case 5..<12: return (kicker, "Good morning.", "Keep speaking.")
        case 12..<18: return (kicker, "Keep speaking.", "Keep growing.")
        default: return (kicker, "Good evening.", "Keep speaking.")
        }
    }

    private var shouldBreatheRing: Bool {
        isVisible && tab == .today && scenePhase == .active && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    var body: some View {
        PageScroll(spacing: 28) {
            editorialHeader
                .staggeredEntrance(0)
            standaloneProgressRingHero
                .staggeredEntrance(1)
            if let conflict = sync.conflicts.first {
                syncConflictBanner(conflict)
                    .staggeredEntrance(2)
            }
            if let material = continuation {
                continueLearningHero(material)
                    .staggeredEntrance(2)
            } else {
                emptyHeroCard
                    .staggeredEntrance(2)
            }
            quickStartSection
                .staggeredEntrance(3)
            weeklyTrendSection
                .staggeredEntrance(4)
            recentSection
                .staggeredEntrance(5)
        }
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            if store.configured { await store.refresh() }
            if account.isLoggedIn { await sync.syncNow(trigger: "pull-refresh") }
        }
        .navigationDestination(isPresented: $showReview) { ReviewView(tab: $tab) }
        .navigationDestination(item: $quickStartMaterial) { material in
            let chosen = studyMaterial(material)
            if store.availability(for: material) != .textOnly && store.availability(for: material).isUsable {
                PracticeView(material: chosen, section: nil, initialTrack: quickStartTrack ?? .seven)
            } else {
                MaterialDetail(material: material)
            }
        }
        .task {
            if store.configured && !store.loading && store.materials.isEmpty { await store.refresh() }
        }
        .onAppear {
            isVisible = true
            if !animateRing {
                withAnimation(reduceMotion ? nil : .spring(response: 0.85, dampingFraction: 0.82)) {
                    animateRing = true
                }
            }
            if shouldBreatheRing && !ringBreathe {
                withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) {
                    ringBreathe = true
                }
            }
        }
        .onDisappear { isVisible = false }
        .onChange(of: shouldBreatheRing) { _, active in
            if active {
                withAnimation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true)) {
                    ringBreathe = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { ringBreathe = false }
            }
        }
    }

    // MARK: - 1. Editorial Header

    private var editorialHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(headerCopy.kicker)
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(Brand.cyan)
                Text(headerCopy.line1)
                    .heroTitle()
                    .foregroundStyle(Brand.ink)
                Text(headerCopy.line2)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.tertiary)
            }
            Spacer(minLength: 8)
            NavigationLink { AccountView() } label: {
                ZStack {
                    Circle()
                        .fill(Brand.surface)
                        .overlay(Circle().stroke(Brand.cardLine, lineWidth: 0.75))
                        .shadow(color: Brand.cardShadow, radius: 10, y: 3)
                    if account.isLoggedIn {
                        Text(String(account.accountLabel.prefix(1)).uppercased())
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                            .foregroundStyle(Brand.cyan)
                    } else {
                        Image(systemName: "person.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Brand.cyan)
                    }
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(PressScaleButtonStyle(scale: 0.94))
            .accessibilityLabel(account.isLoggedIn ? "账号 \(account.accountLabel)" : "登录账号")
        }
        .padding(.top, 4)
    }

    // MARK: - 2. Standalone Large Centered Progress Ring + Borderless Typographic Metrics (PRD §4.1 & §4.3)

    private var standaloneProgressRingHero: some View {
        let remainMins = max(0, dailyGoalMinutes - (todaySeconds / 60))
        let ringAccent = goalProgress >= 1 ? Brand.success : Brand.cyan

        return VStack(spacing: 22) {
            ZStack {
                // Soft ambient ring halo
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [ringAccent.opacity(scheme == .dark ? 0.16 : 0.11), .clear],
                            center: .center,
                            startRadius: 34,
                            endRadius: 118
                        )
                    )
                    .frame(width: 224, height: 224)
                    .scaleEffect(shouldBreatheRing && ringBreathe ? 1.04 : 0.96)

                CircularProgressRing(
                    progress: animateRing ? goalProgress : 0,
                    lineWidth: 13,
                    accent: ringAccent,
                    secondaryAccent: Brand.violet,
                    showGlow: true
                )
                .frame(width: 184, height: 184)

                VStack(spacing: 4) {
                    Text("TODAY'S TIME")
                        .font(.system(size: 10, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(Brand.tertiary)
                    RollingNumberText(text: animateRing ? formattedTodayTime : "00:00")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(Brand.ink)
                    RollingNumberText(text: "OF \(dailyGoalMinutes) MIN · \(animateRing ? Int((goalProgress * 100).rounded()) : 0)%")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(ringAccent)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("今日已训练 \(todaySeconds / 60) 分钟，目标 \(dailyGoalMinutes) 分钟，完成 \(Int((goalProgress * 100).rounded()))%")

            Text(goalProgress >= 1 ? "今日目标已达成，保持语感" : "距离今日目标还差 \(remainMins) 分钟")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Brand.muted)

            // Borderless typographic metrics row (no stacked boxes!)
            HStack(spacing: 0) {
                openMetric(value: String(format: "%02d", store.studyStats.todaySentences), label: "今日句数", tint: Brand.cyan) {
                    tab = .practice
                }
                Rectangle().fill(Brand.line).frame(width: 1, height: 32)
                openMetric(value: String(format: "%02d", downloadedCount), label: "离线课程", tint: Brand.violet) {
                    filter = .downloaded; tab = .courses
                }
                Rectangle().fill(Brand.line).frame(width: 1, height: 32)
                openMetric(
                    value: String(format: "%02d", srs.dueCount > 0 ? srs.dueCount : saved.count),
                    label: srs.dueCount > 0 ? "今日待复习" : "表达收藏",
                    tint: Brand.amber
                ) {
                    showReview = true
                }
            }
            .padding(.horizontal, 6)
        }
    }

    private func openMetric(value: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                RollingNumberText(text: animateRing ? value : "00")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.ink)
                HStack(spacing: 4) {
                    Circle().fill(tint).frame(width: 5, height: 5)
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Brand.tertiary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.95))
    }

    private func syncConflictBanner(_ conflict: SyncConflict) -> some View {
        PaperCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Brand.amber)
                    Text("发现跨设备学习进度差异")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Brand.ink)
                    Spacer()
                    Badge(conflict.remoteDevice, color: Brand.amber)
                }
                Text("「\(conflict.materialTitle)」在 \(conflict.remoteDevice) 上学到了第 \(conflict.remoteProgress.sentence + 1) 句（本机第 \(conflict.localProgress.sentence + 1) 句），100LS 累计遍数已自动合并保留最大值。")
                    .font(.system(size: 12))
                    .foregroundStyle(Brand.muted)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button {
                        sync.resolveConflict(conflict, useRemote: true)
                    } label: {
                        Text("从 \(conflict.remoteDevice) 继续")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Brand.onPrimary)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(Brand.buttonFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.97))

                    Button {
                        sync.resolveConflict(conflict, useRemote: false)
                    } label: {
                        Text("保留本机进度")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Brand.ink)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(Brand.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.97))
                }
            }
        }
    }

    // MARK: - 3. Continue Learning Media Hero Card

    private func continueLearningHero(_ material: Material) -> some View {
        let study = studyMaterial(material)
        let progress = store.progress[store.progressKey(study, scope: "__full__")] ?? LocalProgress()
        let step = min(max(0, progress.step), progress.track.names.count - 1)
        let available = store.availability(for: material)
        let track = progress.track
        let usable = available != .textOnly && available.isUsable
        let ratio = Double(step + 1) / Double(max(track.names.count, 1))

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("CONTINUE LEARNING")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(track.color)
                Spacer()
                Badge("\(track.title) · \(step + 1)/\(track.names.count)", color: track.color)
            }

            HStack(spacing: 14) {
                CourseArtwork(
                    title: material.title,
                    seed: material.id,
                    accent: track.color,
                    size: CGSize(width: 74, height: 74),
                    cornerRadius: 18
                )
                VStack(alignment: .leading, spacing: 6) {
                    Text(material.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Brand.ink)
                        .lineLimit(2)
                    Text("第 \(step + 1) 阶段 · \(track.names[step])")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Brand.secondaryInk)
                        .lineLimit(1)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Brand.surface.opacity(scheme == .dark ? 0.25 : 0.85))
                            Capsule().fill(track.color)
                                .frame(width: max(8, ratio * geo.size.width))
                        }
                    }
                    .frame(height: 5)
                }
            }

            if usable {
                NavigationLink {
                    PracticeView(material: study, section: nil, initialTrack: track)
                } label: {
                    HStack(spacing: 8) {
                        Text("继续训练")
                        Image(systemName: "arrow.right").font(.system(size: 14, weight: .bold))
                    }
                }
                .buttonStyle(PrimaryButtonStyle(accent: track == .hundred ? Brand.violet : nil))
            } else {
                NavigationLink {
                    MaterialDetail(material: material)
                } label: {
                    Text(material.media == nil ? "阅读与阶段预览" : "下载并开始训练")
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .tintedSurface(padding: 18, radius: 22, tint: track.softSurface)
    }

    // MARK: - 4. Quick Start (Live Mini Soundwave Cards)

    private var quickStartSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("QUICK START")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(Brand.tertiary)
            HStack(spacing: 12) {
                quickTrackCard(.seven)
                quickTrackCard(.hundred)
            }
        }
    }

    private func quickTrackCard(_ track: LearningTrack) -> some View {
        Button {
            Haptics.selection()
            if let material = continuation {
                quickStartTrack = track
                quickStartMaterial = material
            } else {
                tab = .courses
            }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SphericalWaveView(
                        accent: track.color,
                        secondary: track == .seven ? Brand.success : Brand.cyan,
                        active: isVisible && tab == .today,
                        particleRings: 2
                    )
                    .frame(width: 48, height: 48)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(track.color)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.englishTag)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(Brand.ink)
                    Text(track.shortDesc)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Brand.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .tintedSurface(padding: 15, radius: 20, tint: track.softSurface)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.96))
    }

    // MARK: - 5. 7-Day Real Study Trend (PRD §3.1)

    private var weeklyTrendSection: some View {
        let points = store.studyStats.last7Days()
        let maxSec = max(goalSeconds, points.map(\.seconds).max() ?? 1)
        let weekMins = points.reduce(0) { $0 + $1.seconds } / 60

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("WEEKLY TREND")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(Brand.tertiary)
                Spacer()
                Text("近 7 天累计 \(weekMins) 分钟 · 连续 \(store.studyStats.streakDays) 天")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Brand.muted)
            }

            HStack(alignment: .bottom, spacing: 10) {
                ForEach(points) { pt in
                    let ratio = pt.seconds > 0 ? max(0.14, min(1.0, Double(pt.seconds) / Double(maxSec))) : 0.08
                    VStack(spacing: 6) {
                        ZStack(alignment: .bottom) {
                            Capsule()
                                .fill(Brand.surface2)
                                .frame(height: 62)
                            Capsule()
                                .fill(pt.isToday ? Brand.cyan : (pt.seconds > 0 ? Brand.cyan.opacity(0.55) : Brand.line))
                                .frame(height: max(6, ratio * 62))
                                .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.82), value: ratio)
                        }
                        .frame(maxWidth: 18)

                        Text(pt.label)
                            .font(.system(size: 10, weight: pt.isToday ? .bold : .medium))
                            .foregroundStyle(pt.isToday ? Brand.cyan : Brand.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(pt.label)：\(pt.seconds / 60) 分钟")
                }
            }
            .contentSurface(padding: 14, radius: 18)
        }
    }

    // MARK: - 6. Recent Practice

    @ViewBuilder private var recentSection: some View {
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("RECENT PRACTICE")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.6)
                        .foregroundStyle(Brand.tertiary)
                    Spacer()
                    Button {
                        filter = .all; tab = .courses
                    } label: {
                        HStack(spacing: 3) {
                            Text("查看全部")
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Brand.cyan)
                        .frame(minHeight: 36)
                    }
                    .buttonStyle(PressScaleButtonStyle())
                }

                VStack(spacing: 10) {
                    ForEach(recent) { material in
                        NavigationLink { MaterialDetail(material: material) } label: {
                            recentRow(material)
                        }
                        .buttonStyle(PressScaleButtonStyle(scale: 0.98))
                    }
                }
            }
        }
    }

    private func recentRow(_ material: Material) -> some View {
        let track = store.preferredTrack(for: material) ?? .seven
        let available = store.availability(for: material)
        let dotColor: Color = available == .ready ? Brand.success : (available.offlineVersion != nil ? Brand.amber : Brand.tertiary)

        return HStack(spacing: 14) {
            CourseArtwork(
                title: material.title,
                seed: material.id,
                accent: track.color,
                size: CGSize(width: 56, height: 56),
                cornerRadius: 14
            )
            VStack(alignment: .leading, spacing: 4) {
                Text(material.title)
                    .listTitle()
                    .foregroundStyle(Brand.ink)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(dotColor).frame(width: 6, height: 6)
                    Text("\(material.sentences.count) 句 · \(material.durationLabel)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Brand.muted)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Brand.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentSurface(padding: 12, radius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Empty Hero State

    private var emptyHeroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("准备开始第一段跟读")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Brand.ink)
            Text("去学习库下载课程，或先用原创文本体验完整跟读流程。")
                .font(.system(size: 13))
                .foregroundStyle(Brand.muted)
            Button("浏览学习库") { tab = .courses }
                .buttonStyle(PrimaryButtonStyle())
            HStack(spacing: 10) {
                NavigationLink { MaterialDetail(material: .demo) } label: {
                    Label("原创预览", systemImage: "text.book.closed")
                }
                .buttonStyle(SecondaryButtonStyle())
                NavigationLink { AccountView() } label: {
                    Label("登录账号", systemImage: "person.crop.circle")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
        .tintedSurface(padding: 20, radius: 22, tint: Brand.highlightSurface)
    }
}
