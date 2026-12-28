import SwiftUI
import AppKit
import ShadowCore

struct RootView: View {
    @EnvironmentObject var app: AppState
    @State private var keyMonitor: Any?

    var body: some View {
        NavigationSplitView {
            List(selection: $app.selection) {
                Section("学习") {
                    sideRow(.home)
                    sideRow(.shelf)
                    sideRow(.practice)
                    sideRow(.review, badge: app.review.dueCount(Dates.today()))
                }
                Section("词句积累") {
                    sideRow(.phrases, badge: app.phraseBook.dueCount(Dates.today()))
                    sideRow(.words, badge: app.vocab.size)
                    sideRow(.lessons, badge: app.lessonStore.count)
                }
                Section("成长与工具") {
                    sideRow(.stats)
                    sideRow(.guide)
                    sideRow(.settings)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 196, ideal: 214, max: 250)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()
                    Button {
                        app.selection = .stats
                    } label: {
                        let g = app.growth
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text("Lv.\(g.level)").font(.caption.weight(.bold)).foregroundStyle(Theme.orangeDeep)
                                Text(g.profile.title).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                                Spacer()
                                Text("\(g.totalXP) XP").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            ProgressView(value: g.levelProgress).tint(Theme.orange).controlSize(.small)
                            Text(g.level == 10 ? "已满级 · 继续稳步积累" : "距下一级还差 \(g.remainingXP) XP · 今日 +\(g.todayXP)")
                                .font(.system(size: 10)).foregroundStyle(.tertiary)
                        }
                    }.buttonStyle(.plain).help("点击查看成长之旅与成就徽章")

                    HStack(spacing: 6) {
                        Circle()
                            .fill(app.health != nil ? Theme.teal : (app.healthLoading ? Theme.amber : Theme.red))
                            .frame(width: 8, height: 8)
                        Text(app.health != nil ? "云端已连接" : (app.healthLoading ? "正在连接…" : "未连接服务"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        Spacer()
                        Text(APIClient.shared.normalizeBase(app.baseURL).replacingOccurrences(of: "http://", with: ""))
                            .font(.system(size: 9, design: .monospaced)).foregroundStyle(.tertiary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 10).padding(.top, 4)
            }
        } detail: {
            ZStack(alignment: .bottom) {
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let toast = app.toast {
                    Text(toast)
                        .font(.callout)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Capsule().fill(Color.black.opacity(0.78)))
                        .foregroundStyle(Color.white)
                        .padding(.bottom, 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .zIndex(100)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: app.toast != nil)
        }
        .task {
            if app.catalog.isEmpty { await app.refreshHealthAndCatalog() }
        }
        .onAppear {
            installKeyMonitor()
            UISnapshot.attachIfRequested(app: app)
        }
        .onDisappear { if let m = keyMonitor { NSEvent.removeMonitor(m) } }
    }

    @ViewBuilder private func sideRow(_ item: SidebarItem, badge: Int = 0) -> some View {
        Label {
            HStack {
                Text(item.title)
                Spacer()
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Theme.orange.opacity(0.2)))
                        .foregroundStyle(Theme.orangeDeep)
                }
            }
        } icon: {
            Image(systemName: item.icon).foregroundStyle(item == .practice ? Theme.orange : (item == .lessons ? Theme.violet : Theme.teal))
        }
        .tag(item)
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
            if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control) { return event }

            guard app.selection == .practice, let s = app.activePractice else { return event }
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
                if s.mode == .freeListen { s.markPlayheadAsA(); return nil }
                return event
            case 30: // ]
                if s.mode == .freeListen { s.markPlayheadAsB(); return nil }
                return event
            case 43: // ,
                if s.mode == .freeListen { s.fineSeek(byDeltaMs: -3000); return nil }
                return event
            case 47: // .
                if s.mode == .freeListen { s.fineSeek(byDeltaMs: 3000); return nil }
                return event
            default:
                if chars == "r" { s.replay(); return nil }
                if chars == "s" { s.startShadowRecording(); return nil }
                if chars == "c" { s.toggleCc(); return nil }
                if chars == "g" { s.cycleSubtitleMode(); return nil }
                if chars == "a" { s.toggleABLoop(); return nil }
                if chars == "p" { s.openLessonForCurrent(); return nil }
                if chars == "l" {
                    if s.mode == .freeListen {
                        s.loopCurrentSentence.toggle()
                        if s.loopCurrentSentence { s.playFreeCurrent() } else { s.player.stopRepeat() }
                        s.app.showToast(s.loopCurrentSentence ? "单句循环已开启" : "单句循环已关闭")
                    } else {
                        s.showLoopSheet = true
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
            Image(systemName: icon).font(.system(size: 46)).foregroundStyle(Theme.teal)
            Text(title).font(.title3.weight(.semibold))
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                if let t = primaryTitle, let a = primaryAction {
                    Button(t, action: a).buttonStyle(.borderedProminent).tint(Theme.orange).controlSize(.large)
                }
                if let t = secondaryTitle, let a = secondaryAction {
                    Button(t, action: a).buttonStyle(.bordered).controlSize(.large)
                }
            }
            .padding(.top, 6)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
