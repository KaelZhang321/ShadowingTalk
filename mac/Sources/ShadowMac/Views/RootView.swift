import SwiftUI
import AppKit
import ShadowCore

struct RootView: View {
    @EnvironmentObject var app: AppState
    @State private var keyMonitor: Any?
    @State private var sidebarCollapsed: Bool = AppSettings.bool("shadow.sidebarCollapsed", default: false)

    // 对齐参考项目桌面端侧栏顺序（播放器为独立沉浸页，不占侧栏席位；设置固定右下角齿轮）
    private let navItems: [SidebarItem] = [.home, .shelf, .stats, .review, .phrases, .words, .lessons, .guide]

    private func toggleSidebar() {
        withAnimation(.easeInOut(duration: 0.2)) {
            sidebarCollapsed.toggle()
        }
        AppSettings.set(sidebarCollapsed, forKey: "shadow.sidebarCollapsed")
    }

    var body: some View {
        ZStack {
            ToyBackdrop()

            HStack(spacing: 0) {
                if app.selection != .practice {
                    if sidebarCollapsed {
                        collapsedSidebar
                            .transition(.opacity)
                    } else {
                        padSidebar
                            .transition(.opacity)
                    }
                }

                mainArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .animation(.easeInOut(duration: 0.2), value: sidebarCollapsed)
        }
        .preferredColorScheme(.light)
        .tint(Theme.brandGreen)
        .textSelection(.enabled)
        .task {
            if app.catalog.isEmpty { await app.refreshHealthAndCatalog() }
        }
        .onAppear {
            installKeyMonitor()
            UISnapshot.attachIfRequested(app: app)
        }
        .onDisappear { if let m = keyMonitor { NSEvent.removeMonitor(m) } }
        .sheet(item: $app.globalWordLookup) { ctx in
            WordCardSheet(ctx: ctx)
                .environmentObject(app)
        }
    }

    // MARK: - 浮动圆角 34 侧栏（对齐 pad_sidebar.dart）

    private var padSidebar: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                // 品牌头：吉祥物方块 + 品牌绿粗体标题 + 收起按钮
                HStack(spacing: 10) {
                    BrandLogoView(size: 42)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("ShadowingTalk")
                            .font(.system(size: 16, weight: .heavy))
                            .foregroundStyle(Theme.brandGreenDark)
                            .lineLimit(1)
                            .minimumScaleFactor(0.76)
                        Text("影子跟读 · 口语训练")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Button { toggleSidebar() } label: {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 28, height: 28)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.softGray.opacity(0.65)))
                    }
                    .buttonStyle(.plain)
                    .help("收起左侧菜单栏（⌘\\）")
                }
                .padding(.leading, 16)
                .padding(.trailing, 12)
                .padding(.top, 20)
                .padding(.bottom, 14)

                // 8 个绿色立体胶囊菜单项
                VStack(spacing: 10) {
                    ForEach(navItems) { item in
                        sideNavItem(item, badge: badgeCount(for: item))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)

                Spacer(minLength: 8)

                // 账号入口：登录 / 已登录状态，点击进入设置页账号与云同步
                Button {
                    app.selection = .settings
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: app.accountUser == nil ? "person.crop.circle.badge.plus" : "person.crop.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(app.accountUser == nil ? Theme.primaryBlueDark : Theme.brandGreenDark)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.accountUser == nil ? "登录 / 注册账号" : (app.accountUser?.username ?? "已登录"))
                                .font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                            Text(app.accountUser == nil ? "云同步 Mac 学习进度" : (app.accountUser?.email ?? "云同步已开启"))
                                .font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        }
                        Spacer(minLength: 2)
                        Image(systemName: app.accountSyncing ? "arrow.triangle.2.circlepath.circle" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface2))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.borderGray.opacity(0.7), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
                .help("账号登录 / 注册与学习进度云同步")

                // 底部等级卡：吉祥物 + Lv / 连续天数 XP + 小星星
                Button {
                    app.selection = .stats
                } label: {
                    HStack(alignment: .bottom, spacing: 4) {
                        ZStack {
                            Circle().fill(Theme.greenTint).frame(width: 44, height: 44).offset(y: -3)
                            MascotParrot(size: 56).offset(y: 2)
                        }
                        .frame(width: 52, height: 74)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Lv.\(app.growth.level) \(app.growth.profile.title)")
                                .font(.system(size: 11.5, weight: .heavy)).foregroundStyle(Theme.textPrimary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Text("连续 \(app.progress.streak()) 天 · \(app.growth.currentLevelXP)/\(app.growth.nextLevelXP) XP")
                                .font(.system(size: 9.5, weight: .medium)).foregroundStyle(Theme.textSecondary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            HStack(spacing: 4) {
                                Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Theme.yellow)
                                Text("今日 +\(app.growth.todayXP) XP")
                                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.brandGreenDark)
                            }
                        }
                        .padding(.bottom, 12)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 44)
                    .padding(.bottom, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("点击查看学习成长与等级路线")
            }

            // 右下角固定设置齿轮（参考 Positioned right:12 bottom:8）
            Button {
                app.selection = .settings
            } label: {
                Image(systemName: app.selection == .settings ? "gearshape.fill" : "gearshape")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(app.selection == .settings ? Theme.brandGreenDark : Theme.textSecondary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(app.selection == .settings ? Theme.brandGreen.opacity(0.14) : Color.clear))
            }
            .buttonStyle(.plain)
            .padding(.trailing, 12).padding(.bottom, 8)
            .help("设置")
        }
        .frame(width: 216)
        .background(Color.white.opacity(0.95))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.04), radius: 10, x: 0, y: 3)
        .padding(.leading, 14)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    // MARK: - 收起态精简图标侧栏（宽度 66pt，不遮挡主区标题且支持一键展开）

    private var collapsedSidebar: some View {
        VStack(spacing: 10) {
            Button { toggleSidebar() } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.brandGreenDark)
                    .frame(width: 42, height: 42)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.greenTint))
            }
            .buttonStyle(.plain)
            .help("展开左侧菜单栏（⌘\\）")
            .padding(.top, 16)

            Divider().padding(.horizontal, 12).padding(.vertical, 2)

            VStack(spacing: 8) {
                ForEach(navItems) { item in
                    let selected = app.selection == item
                    let badge = badgeCount(for: item)
                    Button {
                        if item == .shelf { app.detailCourse = nil }
                        app.selection = item
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.icon)
                                .font(.system(size: 19, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.white : Theme.textSecondary)
                                .frame(width: 42, height: 42)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(selected ? Theme.brandGreen : Color.clear)
                                )
                                .shadow(color: selected ? Theme.brandGreen.opacity(0.22) : .clear, radius: 4, x: 0, y: 2)
                            if badge > 0 {
                                Text(badge > 99 ? "99+" : "\(badge)")
                                    .font(.system(size: 9, weight: .heavy))
                                    .foregroundStyle(Theme.textPrimary)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(Capsule().fill(Theme.yellow))
                                    .offset(x: 4, y: -3)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(item.title)
                }
            }

            Spacer(minLength: 8)

            Button {
                app.selection = .settings
            } label: {
                Image(systemName: app.selection == .settings ? "gearshape.fill" : "gearshape")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(app.selection == .settings ? Theme.brandGreenDark : Theme.textSecondary)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(app.selection == .settings ? Theme.brandGreen.opacity(0.14) : Color.clear))
            }
            .buttonStyle(.plain)
            .help("设置")
            .padding(.bottom, 12)
        }
        .frame(width: 66)
        .background(Color.white.opacity(0.95))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.04), radius: 10, x: 0, y: 3)
        .padding(.leading, 12)
        .padding(.top, 12)
        .padding(.bottom, 14)
    }

    private func badgeCount(for item: SidebarItem) -> Int {
        switch item {
        case .phrases: return app.phraseBook.dueCount(Dates.today())
        case .review: return app.review.dueCount(Dates.today())
        default: return 0
        }
    }

    private func sideNavItem(_ item: SidebarItem, badge: Int) -> some View {
        let selected = app.selection == item
        return Button {
            if item == .shelf { app.detailCourse = nil }
            app.selection = item
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(selected ? Color.white : Color.clear)
                    Image(systemName: item.icon)
                        .font(.system(size: 21, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.brandGreenDark : Theme.textSecondary)
                }
                .frame(width: 40, height: 40)

                Text(item.title)
                    .font(.system(size: 15, weight: selected ? .heavy : .bold))
                    .foregroundStyle(selected ? Color.white : Theme.textPrimary)

                Spacer(minLength: 0)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(selected ? Theme.brandGreenDark : Theme.textPrimary)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(selected ? Color.white : Theme.yellow.opacity(0.85)))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Theme.brandGreen : Color.clear)
            )
            .shadow(color: selected ? Theme.brandGreen.opacity(0.2) : .clear, radius: 5, x: 0, y: 2)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 右侧主内容

    @ViewBuilder private var mainArea: some View {
        ZStack(alignment: .bottomTrailing) {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 参考 ContinueLearningButton 浮动继续学习胶囊（非工作台页显示）
            if app.selection != .practice && app.selection != .settings && (app.activePractice != nil || !app.progress.last.vid.isEmpty) {
                Button {
                    if app.activePractice != nil {
                        app.selection = .practice
                    } else {
                        Task { await app.resumeLast() }
                    }
                } label: {
                    Label("继续学习", systemImage: "play.circle.fill")
                }
                .toyPrimary(Theme.brandGreen, shadow: Theme.brandGreenDark, fontSize: 14)
                .padding(.trailing, 30)
                .padding(.bottom, 26)
            }

            if let toast = app.toast {
                HStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13, weight: .bold))
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(Capsule().fill(Theme.heading.opacity(0.92)))
                        .foregroundStyle(Color.white)
                        .shadow(color: Color.black.opacity(0.16), radius: 12, y: 4)
                    Spacer()
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 22)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
                .zIndex(100)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.toast != nil)
    }

    @ViewBuilder private var detailContent: some View {
        switch app.selection {
        case .home:
            HomeView()
        case .shelf:
            if app.detailCourse != nil || app.detailLoading {
                CourseDetailView()
            } else {
                ShelfView()
            }
        case .practice:
            if let session = app.activePractice {
                PracticeView(session: session)
                    .id(session.id)
            } else {
                EmptyStateView(icon: "waveform.circle", title: "还没有进行中的跟读练习",
                               subtitle: "去语料册挑一门课，或继续上次的学习进度",
                               primaryTitle: "去语料册选课", primaryAction: { app.selection = .shelf },
                               secondaryTitle: app.progress.last.vid.isEmpty ? nil : "继续上次练习",
                               secondaryAction: { Task { await app.resumeLast() } })
            }
        case .review:
            ReviewView()
        case .phrases:
            PhrasesView()
        case .words:
            VocabView()
        case .lessons:
            LessonLibraryView()
        case .stats:
            StatsView()
        case .guide:
            GuideView()
        case .settings:
            SettingsView()
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // 输入框聚焦时不拦截按键，保证搜索框与服务地址输入正常
            if let fr = event.window?.firstResponder, fr is NSTextView || fr is NSTextField { return event }
            // ⌘\ 快捷收起/展开左侧菜单栏（非跟读全屏练习页生效）
            if event.modifierFlags.contains(.command),
               !event.modifierFlags.contains(.option),
               !event.modifierFlags.contains(.control),
               event.charactersIgnoringModifiers == "\\",
               app.selection != .practice {
                toggleSidebar()
                return nil
            }
            if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) { return event }

            guard app.selection == .practice, let s = app.activePractice else { return event }
            if NSApp.modalWindow != nil || NSApp.windows.contains(where: { $0.isSheet && $0.isVisible }) { return event }
            if s.summaryOpen || s.selectedWord != nil || s.showLoopSheet || s.aiSheetOpen { return event }
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            switch event.keyCode {
            case 49: // Space
                s.handlePrimary(); return nil
            case 123: // Left
                s.prevSentence(); return nil
            case 124: // Right
                s.nextSentence(); return nil
            case 33: // [
                s.markPlayheadAsA(); return nil
            case 30: // ]
                s.markPlayheadAsB(); return nil
            case 43: // ,
                if ModePolicy.fineSeekAllowed(mode: s.mode, abLoopOn: s.abLoopOn) { s.fineSeek(byDeltaMs: -3000); return nil }
                return event
            case 47: // .
                if ModePolicy.fineSeekAllowed(mode: s.mode, abLoopOn: s.abLoopOn) { s.fineSeek(byDeltaMs: 3000); return nil }
                return event
            default:
                if chars == "r" { s.replay(); return nil }
                if chars == "s" { s.startShadowRecording(); return nil }
                if chars == "c" { s.toggleCc(); return nil }
                if chars == "g" { s.cycleSubtitleMode(); return nil }
                if chars == "a" { s.toggleABLoop(); return nil }
                if chars == "p" { s.openLessonForCurrent(); s.rightTab = 2; return nil }
                if chars == "l" {
                    if s.mode == .ls100 {
                        s.app.showToast("100LS 片段循环与盲跟目标遍数请在控制面板下拉菜单调整")
                    } else if s.mode == .freeListen || s.abLoopOn {
                        s.loopCurrentSentence.toggle()
                        if s.loopCurrentSentence { s.playFreeCurrent() } else { s.player.stopRepeat() }
                        s.app.showToast(s.loopCurrentSentence ? "单句循环已开启" : "单句循环已关闭")
                    } else if s.mode == .sevenStep {
                        s.showLoopSheet = true
                    } else {
                        s.app.showToast("100LS 遍数目标可在底部「目标遍数」下拉菜单调整")
                    }
                    return nil
                }
                return event
            }
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let subtitle: String
    var primaryTitle: String?
    var primaryAction: (() -> Void)?
    var secondaryTitle: String?
    var secondaryAction: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.skyLight).frame(width: 92, height: 92)
                Image(systemName: icon).font(.system(size: 38)).foregroundStyle(Theme.primaryBlueDark)
            }
            Text(title).font(.title3.weight(.heavy)).foregroundStyle(Theme.textPrimary)
            Text(subtitle).font(.callout).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            HStack(spacing: 14) {
                if let t = primaryTitle, let a = primaryAction {
                    Button(t, action: a).toyPrimary()
                }
                if let t = secondaryTitle, let a = secondaryAction {
                    Button(t, action: a).toyOutline(Theme.textPrimary)
                }
            }
            .padding(.top, 8)
        }
        .padding(36)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color(hex: 0xE5E7EB), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.06), radius: 18, y: 8)
        .padding(28)
    }
}
