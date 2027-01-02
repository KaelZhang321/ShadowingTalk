import SwiftUI

/// Parrot Shadowing 2.0 — Centralized Profile & Settings Center
struct ProfileView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var saved: SavedExpressionStore
    @EnvironmentObject private var account: AccountSession
    @EnvironmentObject private var sync: CloudSyncManager
    @EnvironmentObject private var srs: FSRS6Store
    @ObservedObject private var reminder = ReminderManager.shared
    @ObservedObject private var llmConfig = LLMConfigStore.shared
    @Environment(\.appReduceMotion) private var reduceMotion
    @Binding var tab: AppTab

    @AppStorage("settings.largeText") private var large = false
    @AppStorage("settings.reduceMotion") private var motion = false
    @AppStorage("settings.appearance") private var appearance = "system"
    @AppStorage("settings.dailyGoalMinutes") private var dailyGoalMinutes = 20
    @AppStorage("settings.defaultSpeed") private var defaultSpeed = 1.0

    private let dailyGoalOptions = [10, 20, 30, 45]
    private var appearanceOptions: [(tag: String, title: String, icon: String)] {
        [
            ("system", "跟随系统", "circle.lefthalf.filled"),
            ("dark", "深色", "moon.fill"),
            ("light", "浅色", "sun.max.fill")
        ]
    }

    var body: some View {
        PageScroll(spacing: 22) {
            profileHeader
            accountBanner
            overviewStrip

            groupSection("学习档案") {
                NavigationLink { ReviewView(tab: $tab) } label: {
                    settingsRow(
                        icon: "sparkles.rectangle.stack",
                        tint: Brand.cyan,
                        title: "FSRS-6 科学复习",
                        value: srs.dueCount > 0 ? "\(srs.dueCount) 待复习" : "\(saved.count) 条",
                        subtitle: "21 参数遗忘曲线排期 · 跨端同步",
                        valueColor: srs.dueCount > 0 ? Brand.cyan : Brand.muted
                    )
                }
                rowDivider
                NavigationLink { SavedExpressionsView() } label: {
                    settingsRow(icon: "bookmark.fill", tint: Brand.amber, title: "表达收藏与生词", value: "\(saved.count) 条", subtitle: account.isLoggedIn ? "已开启云端双向同步" : "登录后自动跨端同步")
                }
                rowDivider
                NavigationLink { StorageView() } label: {
                    settingsRow(icon: "arrow.down.circle.fill", tint: Brand.success, title: "离线课程与存储",
                                value: ByteCountFormatter.string(fromByteCount: store.visibleOfflineBytes, countStyle: .file),
                                subtitle: "\(store.visibleOffline.count) 份离线快照")
                }
                rowDivider
                NavigationLink { UploadGuide() } label: {
                    settingsRow(icon: "laptopcomputer.and.iphone", tint: Brand.violet, title: "从 Mac 同步课程", value: "指南", subtitle: "字幕、媒体与连读标注")
                }
            }

            groupSection("AI 精讲与语音") {
                NavigationLink { LLMSettingsView() } label: {
                    settingsRow(
                        icon: "sparkles",
                        tint: Brand.violet,
                        title: "大模型 AI 精讲配置",
                        value: llmConfig.summaryValue,
                        subtitle: "OpenAI 协议 · 支持 DeepSeek / 千问 / 豆包",
                        valueColor: llmConfig.isConfigured ? Brand.success : Brand.amber
                    )
                }
                rowDivider
                LocalSpeechModelSection()
            }

            groupSection("训练与外观") {
                dailyGoalSelector
                rowDivider
                dailyReminderSection
                rowDivider
                defaultSpeedSelector
                rowDivider
                appearanceSelector
                rowDivider
                settingsToggle(icon: "textformat.size", tint: Brand.cyan, title: "大字号", subtitle: "增强字幕与界面阅读舒适度", isOn: $large)
                rowDivider
                settingsToggle(icon: "wand.and.stars", tint: Brand.violet, title: "减少动效", subtitle: "关闭非必要的连续与过渡动画", isOn: $motion)
            }

            groupSection("关于") {
                NavigationLink { MacLinkageView() } label: {
                    HStack(spacing: 12) {
                        iconBadge(icon: "info.circle.fill", tint: Brand.muted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("鹦鹉跟读 iOS 2.4")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Brand.ink)
                            Text("版本 2.4.0 · 大模型 AI 精讲、跨端同步与 FSRS-6")
                                .font(.system(size: 12)).foregroundStyle(Brand.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.muted)
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
    }

    // MARK: - Header & Account Banner

    private var profileHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("PROFILE")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.8)
                .foregroundStyle(Brand.cyan)
            Text("我的")
                .pageTitle()
                .foregroundStyle(Brand.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    private var accountBanner: some View {
        NavigationLink { AccountView() } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [Brand.cyan.opacity(0.24), Brand.violet.opacity(0.22)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    if account.isLoggedIn {
                        Text(String(account.accountLabel.prefix(1)).uppercased())
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(Brand.ink)
                    } else {
                        Image(systemName: "person.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Brand.cyan)
                    }
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 4) {
                    Text(account.isLoggedIn ? account.accountLabel : "登录或注册账号")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                    Text(account.isLoggedIn ? "已自动绑定云端课程与独立访问凭据" : "登录后自动同步云端课程与评测能力")
                        .font(.system(size: 12))
                        .foregroundStyle(Brand.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Badge(account.isLoggedIn ? "已登录" : "未登录", color: account.isLoggedIn ? Brand.success : Brand.amber)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Brand.muted)
            }
            .floatingPanel(padding: 15, radius: 20)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.985))
    }

    private var overviewStrip: some View {
        HStack(spacing: 0) {
            overviewColumn(value: "\(store.studyStats.todaySeconds / 60)", unit: "分", label: "今日训练")
            Rectangle().fill(Brand.line).frame(width: AppMetrics.hairline, height: 34)
            overviewColumn(value: "\(store.visibleOffline.count)", unit: "门", label: "离线课程")
            Rectangle().fill(Brand.line).frame(width: AppMetrics.hairline, height: 34)
            overviewColumn(value: "\(saved.count)", unit: "条", label: "表达收藏")
        }
        .padding(.vertical, 14)
        .contentSurface(padding: 0, radius: 18)
    }

    private func overviewColumn(value: String, unit: String, label: String) -> some View {
        VStack(spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                RollingNumberText(text: value)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.ink)
                Text(unit)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.muted)
            }
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Brand.muted)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Selectors (Motion spring sliding indicator)

    private var dailyGoalSelector: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("每日训练目标")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                Spacer()
                RollingNumberText(text: "\(dailyGoalMinutes) 分钟")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Brand.cyan)
            }
            SlidingPillBar(
                items: dailyGoalOptions,
                selection: dailyGoalMinutes,
                activeFill: Brand.buttonFill,
                inactiveFill: Brand.surface2,
                scrollable: false,
                spacing: 8
            ) { mins in
                dailyGoalMinutes = mins
            } label: { mins, selected in
                Text("\(mins)m")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(selected ? Brand.onPrimary : Brand.muted)
                    .frame(minHeight: 38)
            }
        }
        .padding(.vertical, 12)
    }

    private var dailyReminderSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                iconBadge(icon: "bell.badge.fill", tint: Brand.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text("每日跟读与复习提醒")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                    Text("本地定时提醒；当日达标且无到期卡时自动跳过")
                        .font(.system(size: 12))
                        .foregroundStyle(Brand.muted)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { reminder.enabled },
                    set: { next in
                        Task {
                            await reminder.setEnabled(
                                next,
                                dueCount: srs.dueCount,
                                todaySeconds: store.studyStats.todaySeconds,
                                goalMinutes: dailyGoalMinutes
                            )
                        }
                    }
                ))
                .labelsHidden()
                .tint(Brand.cyan)
            }
            if reminder.enabled {
                HStack {
                    Text("提醒时间")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Brand.muted)
                    Spacer()
                    DatePicker(
                        "",
                        selection: Binding(
                            get: { reminder.reminderDate },
                            set: { date in
                                Task {
                                    await reminder.setTime(
                                        from: date,
                                        dueCount: srs.dueCount,
                                        todaySeconds: store.studyStats.todaySeconds,
                                        goalMinutes: dailyGoalMinutes
                                    )
                                }
                            }
                        ),
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                    .tint(Brand.cyan)
                }
                .padding(.leading, 46)
            }
            if let note = reminder.statusNote {
                HStack(spacing: 8) {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(Brand.amber)
                        .fixedSize(horizontal: false, vertical: true)
                    if reminder.authorizationStatus == .denied {
                        Button("去设置") { reminder.openSystemSettings() }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Brand.cyan)
                    }
                }
                .padding(.leading, 46)
            }
        }
        .padding(.vertical, 10)
        .task { await reminder.refreshAuthorizationStatus() }
    }

    private var defaultSpeedSelector: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("默认播放倍速")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                Spacer()
                RollingNumberText(text: defaultSpeed == 1.0 ? "1.0×" : String(format: "%.2g×", defaultSpeed))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Brand.cyan)
            }
            SlidingPillBar(
                items: PlayerModel.speeds,
                selection: PlayerModel.speeds.min(by: { abs($0 - defaultSpeed) < abs($1 - defaultSpeed) }) ?? 1.0,
                activeFill: Brand.buttonFill,
                inactiveFill: Brand.surface2,
                scrollable: true,
                spacing: 8
            ) { sp in
                defaultSpeed = sp
            } label: { sp, selected in
                Text(sp == 1.0 ? "1.0×" : String(format: "%.2g×", sp))
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(selected ? Brand.onPrimary : Brand.muted)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 36)
            }
        }
        .padding(.vertical, 12)
    }

    private var appearanceSelector: some View {
        let tags = appearanceOptions.map(\.tag)
        return VStack(alignment: .leading, spacing: 10) {
            Text("外观配色")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Brand.ink)
            SlidingPillBar(
                items: tags,
                selection: tags.contains(appearance) ? appearance : "system",
                activeFill: Brand.buttonFill,
                inactiveFill: Brand.surface2,
                scrollable: false,
                spacing: 8
            ) { tag in
                appearance = tag
            } label: { tag, selected in
                let option = appearanceOptions.first { $0.tag == tag } ?? ("system", "跟随系统", "circle.lefthalf.filled")
                HStack(spacing: 5) {
                    Image(systemName: option.icon).font(.system(size: 12, weight: .semibold))
                    Text(option.title).font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(selected ? Brand.onPrimary : Brand.muted)
                .frame(minHeight: 40)
            }
            Text(appearance == "light" ? "浅色主题 · 日间轻盈雾白与青绿焦点" : appearance == "dark" ? "深色主题 · 夜间沉浸空间感" : "跟随系统 · 自动切换日夜两套完整主题")
                .font(.system(size: 11))
                .foregroundStyle(Brand.tertiary)
        }
        .padding(.vertical, 12)
    }

    // MARK: - Group & Row Helpers

    private func groupSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(Brand.muted)
                .padding(.horizontal, 4)
            VStack(spacing: 0) { content() }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .contentSurface(padding: 0, radius: 18)
        }
    }

    private var rowDivider: some View {
        Divider().overlay(Brand.line).padding(.leading, 48)
    }

    private func iconBadge(icon: String, tint: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.14))
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
        }
        .frame(width: 34, height: 34)
    }

    private func settingsRow(icon: String, tint: Color, title: String, value: String, subtitle: String, valueColor: Color = Brand.muted) -> some View {
        HStack(spacing: 12) {
            iconBadge(icon: icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Brand.ink)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Brand.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(valueColor)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Brand.muted)
        }
        .padding(.vertical, 12)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
    }

    private func settingsToggle(icon: String, tint: Color, title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            iconBadge(icon: icon, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Brand.ink)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Brand.muted)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn).labelsHidden().tint(Brand.cyan)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 58)
    }
}

// MARK: - Subpages (Preserved & Styled in 2.0)

struct MacLinkageView: View {
    @EnvironmentObject private var sync: CloudSyncManager
    @EnvironmentObject private var account: AccountSession

    private var statusBadge: (text: String, color: Color) {
        switch sync.linkageStatus {
        case .synced: return ("已同步", Brand.success)
        case .syncing: return ("同步中", Brand.cyan)
        case .conflict: return ("有差异", Brand.amber)
        case .pending, .offline: return ("待同步", Brand.amber)
        default: return ("本机模式", Brand.muted)
        }
    }

    var body: some View {
        PageScroll(spacing: AppMetrics.section) {
            PaperCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("当前状态").sectionTitle()
                        Spacer(minLength: 8)
                        Badge(statusBadge.text, color: statusBadge.color)
                    }
                    LinkageStatusView(status: sync.linkageStatus, compact: false)
                    Text("真实课程、字幕、词级时间与连读/弱读标注从 Mac 导出到私人云库；登录账号后，学习进度、100LS 累计遍数、课程收藏与生词表达会自动双向同步，并保留跨设备冲突选择与删除传播。")
                        .footnoteText().foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true).lineSpacing(4)
                }
            }
            Text("联动能力与阶段").sectionTitle()
            PaperCard {
                VStack(spacing: 0) {
                    ForEach(Array(LinkageCapability.allCases.enumerated()), id: \.offset) { index, capability in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top, spacing: 10) {
                                Text(capability.title).listTitle()
                                Spacer(minLength: 8)
                                Text(capability.stateLabel)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(capability.color)
                                    .multilineTextAlignment(.trailing)
                            }
                            Text(capability.detail).listSub().foregroundStyle(Brand.muted)
                                .fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                        }
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if index < LinkageCapability.allCases.count - 1 {
                            Divider().overlay(Brand.line)
                        }
                    }
                }
            }
            NavigationLink { UploadGuide() } label: {
                Label("如何把课程放到手机", systemImage: "arrow.up.circle").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(GhostButtonStyle())
        }
        .navigationTitle("关于与能力说明")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct StorageView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var removal: OfflineItem?

    var body: some View {
        PageScroll(spacing: AppMetrics.section) {
            PaperCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("本机占用").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
                    Text(ByteCountFormatter.string(fromByteCount: store.visibleOfflineBytes, countStyle: .file))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold))
                        .monospacedDigit()
                    Text("\(store.visibleOffline.count) 份当前服务的离线快照").listSub().foregroundStyle(Brand.muted)
                }
            }
            if !store.downloads.isEmpty || !store.verifying.isEmpty {
                Notice(text: "支持后台下载与断点续传；下载完成后将自动执行字节长度与 SHA-256 校验。")
            }
            Text("离线课程").sectionTitle()
            if store.visibleOffline.isEmpty {
                PaperCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(Brand.muted)
                        Text("还没有离线资料").listTitle()
                        Text("在课程详情页下载并校验后，可完全离线播放。").listSub().foregroundStyle(Brand.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(store.visibleOffline) { item in
                    PaperCard {
                        VStack(alignment: .leading, spacing: 10) {
                            NavigationLink { MaterialDetail(material: item.material) } label: {
                                HStack(spacing: 12) {
                                    CourseArtwork(title: item.material.title, seed: item.material.id, accent: Brand.cyan, size: CGSize(width: 44, height: 44), cornerRadius: 10)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.material.title).listTitle().foregroundStyle(Brand.ink)
                                        Text("v\(item.material.version) · \(ByteCountFormatter.string(fromByteCount: item.material.media?.bytes ?? 0, countStyle: .file))")
                                            .font(.system(size: 12)).foregroundStyle(Brand.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Brand.muted)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().overlay(Brand.line)
                            Button("移除本机下载", role: .destructive) { removal = item }
                                .font(.footnote.weight(.semibold)).frame(minHeight: 36)
                        }
                    }
                }
            }
        }
        .navigationTitle("离线存储")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("移除这台设备的下载？", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })) {
            Button("移除本机下载", role: .destructive) { if let removal { store.remove(removal) }; removal = nil }
        } message: {
            Text("只移除手机上的文件，不影响 Mac 与云端。")
        }
    }
}

struct SavedExpressionsView: View {
    @EnvironmentObject private var saved: SavedExpressionStore
    @State private var removal: SavedExpression?
    @State private var kindFilter: SavedExpression.Kind? = nil
    private let speechOwner = UUID()

    private var filteredItems: [SavedExpression] {
        guard let kindFilter else { return saved.items }
        return saved.items.filter { $0.kind == kindFilter }
    }

    var body: some View {
        PageScroll(spacing: 14) {
            if !saved.items.isEmpty {
                let tags: [String] = ["__all__"] + SavedExpression.Kind.allCases.map(\.rawValue)
                let currentTag = kindFilter?.rawValue ?? "__all__"
                SlidingPillBar(
                    items: tags,
                    selection: currentTag,
                    activeFill: Brand.buttonFill,
                    inactiveFill: Brand.surface,
                    showInactiveBorder: true,
                    scrollable: true,
                    spacing: 8
                ) { tag in
                    kindFilter = tag == "__all__" ? nil : SavedExpression.Kind(rawValue: tag)
                } label: { tag, selected in
                    let title: String = {
                        if tag == "__all__" { return "全部 (\(saved.items.count))" }
                        if let kind = SavedExpression.Kind(rawValue: tag) {
                            let count = saved.items.filter { $0.kind == kind }.count
                            return "\(kind.title) (\(count))"
                        }
                        return tag
                    }()
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? Brand.onPrimary : Brand.secondaryInk)
                        .padding(.horizontal, 13)
                        .frame(minHeight: 34)
                }
            }

            if filteredItems.isEmpty {
                PaperCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "bookmark").font(.title2).foregroundStyle(Brand.muted)
                        Text(saved.items.isEmpty ? "还没有文本收藏" : "该分类下暂无收藏").listTitle()
                        Text(saved.items.isEmpty ? "训练时点击单词、选择短语或收藏整句，就会保存在这里。" : "切换到「全部」或其他分类查看。").listSub().foregroundStyle(Brand.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(filteredItems) { item in
                    PaperCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Badge(item.kind.title, color: Brand.cyan)
                                Spacer()
                                if let source = item.sourceTitle {
                                    Text(source).font(.system(size: 11)).foregroundStyle(Brand.muted).lineLimit(1)
                                }
                                Button {
                                    NaturalSpeechService.shared.speak(item.text, language: "en-US", owner: speechOwner)
                                    Haptics.selection()
                                } label: {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Brand.cyan)
                                        .frame(width: 34, height: 34)
                                        .background(Brand.selection, in: Circle())
                                }
                                .buttonStyle(PressScaleButtonStyle(scale: 0.94))
                                .accessibilityLabel("朗读 \(item.text)")
                            }
                            Text(item.text)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(Brand.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                            if let translation = item.translation, !translation.isEmpty {
                                Text(translation).chineseTranslation().foregroundStyle(Brand.muted)
                            }
                            Divider().overlay(Brand.line)
                            Button("删除收藏", role: .destructive) { removal = item }
                                .font(.footnote.weight(.semibold)).frame(minHeight: 36)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contextMenu {
                        Button {
                            NaturalSpeechService.shared.speak(item.text, language: "en-US", owner: speechOwner)
                            Haptics.selection()
                        } label: {
                            Label("朗读发音", systemImage: "speaker.wave.2.fill")
                        }
                        Button {
                            UIPasteboard.general.string = item.text
                            Haptics.selection()
                        } label: {
                            Label("复制英文", systemImage: "doc.on.doc")
                        }
                        Button(role: .destructive) {
                            removal = item
                        } label: {
                            Label("删除收藏", systemImage: "trash")
                        }
                    }
                }
            }
            Notice(text: "登录账号后，收藏的单词、短语与整句及删除记录会自动跨设备同步。")
        }
        .navigationTitle("表达收藏")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { NaturalSpeechService.shared.stop(owner: speechOwner) }
        .confirmationDialog("删除这条收藏？", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })) {
            Button("删除收藏", role: .destructive) { if let removal { saved.remove(removal) }; removal = nil }
        }
    }
}

struct UploadGuide: View {
    var body: some View {
        PageScroll(spacing: AppMetrics.section) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "laptopcomputer.and.iphone").font(.title).foregroundStyle(Brand.cyan)
                Text("Mac 上传一次，\n手机独立学习。").pageTitle()
            }
            PaperCard {
                VStack(alignment: .leading, spacing: 18) {
                    guide("01", "登录同一账号", "在 iPhone 与 Mac 登录同一个鹦鹉跟读账号，系统会自动分配专属访问凭据，无需手动填写服务器或令牌。")
                    Divider().overlay(Brand.line)
                    guide("02", "从 Mac 上传课程", "在 Mac 端导入或发送课程后，字幕、音视频与连读标注会自动同步到你的云端学习库。")
                    Divider().overlay(Brand.line)
                    guide("03", "手机下载并离线训练", "在学习库打开课程并下载到本地，通过长度与 SHA-256 校验后即可随时离线跟读。")
                }
            }
            NavigationLink { MacLinkageView() } label: {
                Label("查看联动能力与阶段", systemImage: "info.circle").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(GhostButtonStyle())
        }
        .navigationTitle("上传指南")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func guide(_ index: String, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(index).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(Brand.cyan)
            Text(title).listTitle()
            Text(text).listSub().foregroundStyle(Brand.muted).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
