import SwiftUI

struct ProfileView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var saved: SavedExpressionStore
    @EnvironmentObject private var account: AccountSession
    @Environment(\.appReduceMotion) private var reduceMotion
    @AppStorage("settings.largeText") private var large = false
    @AppStorage("settings.reduceMotion") private var motion = false
    @AppStorage("settings.appearance") private var appearance = "system"

    private var appearanceOptions: [(tag: String, title: String, icon: String)] {
        [
            ("system", "跟随系统", "circle.lefthalf.filled"),
            ("dark", "深色", "moon.fill"),
            ("light", "浅色", "sun.max.fill")
        ]
    }

    var body: some View {
        PageScroll(spacing: 22) {
            HStack(alignment: .center, spacing: 12) {
                Text("我的")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.ink)
                Spacer(minLength: 8)
                NavigationLink { AccountView() } label: { accountCapsule }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.96))
                    .accessibilityLabel(account.isLoggedIn ? "账号 \(account.accountLabel)" : "登录账号")
            }
            .padding(.top, 4)

            statsCard

            NavigationLink { AccountView() } label: { syncCard }
                .buttonStyle(PressScaleButtonStyle(scale: 0.98))
                .accessibilityLabel("同步")

            section("资料与连接") {
                VStack(spacing: 0) {
                    NavigationLink { ConnectionView() } label: {
                        profileRow(icon: "server.rack", title: "私人资料库",
                                   value: store.connected ? "已连接" : "配置与测试",
                                   subtitle: store.connectionError != nil ? "后台自动重连中" : "独立访问令牌",
                                   valueColor: store.connected ? Brand.green : Brand.amber)
                    }
                    rowDivider
                    NavigationLink { StorageView() } label: {
                        profileRow(icon: "internaldrive.fill", title: "存储与离线资料",
                                   value: ByteCountFormatter.string(fromByteCount: store.visibleOfflineBytes, countStyle: .file),
                                   subtitle: "\(store.visibleOffline.count) 份离线快照")
                    }
                    rowDivider
                    NavigationLink { SavedExpressionsView() } label: {
                        profileRow(icon: "bookmark.fill", title: "收藏与生词",
                                   value: "\(saved.count) 条", subtitle: "仅本机保存")
                    }
                    rowDivider
                    NavigationLink { UploadGuide() } label: {
                        profileRow(icon: "square.and.arrow.up.fill", title: "从 Mac 到 iPhone",
                                   value: "上传指南", subtitle: "")
                    }
                }
                .buttonStyle(.plain)
            }

            section("本地语音模型") { LocalSpeechModelSection() }
            section("外观与无障碍") {
                VStack(spacing: 0) {
                    appearanceSelector
                    rowDivider
                    settingsToggle(icon: "textformat.size", title: "大字号", subtitle: "使用更大的系统字号", isOn: $large)
                    rowDivider
                    settingsToggle(icon: "wand.and.stars", title: "减少动效", subtitle: "关闭界面过渡动画", isOn: $motion)
                }
            }

            section("关于") {
                NavigationLink { MacLinkageView() } label: {
                    HStack(spacing: 12) {
                        iconTile(icon: "info.circle.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("能力说明")
                                .font(.system(size: 16, weight: .medium)).foregroundStyle(Brand.ink)
                            Text("当前版本 0.11.2 · Nexus 预览")
                                .font(.caption).foregroundStyle(Brand.muted)
                        }
                        Spacer(minLength: 8)
                        Badge("本机模式", color: Brand.muted)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.muted)
                    }
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("我的")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var rowDivider: some View {
        Divider().overlay(Brand.line).padding(.leading, 52)
    }

    private var accountCapsule: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(Brand.green.opacity(0.14))
                if account.isLoggedIn {
                    Text(String(account.accountLabel.prefix(1)).uppercased())
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(Brand.green)
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Brand.green)
                }
            }
            .frame(width: 36, height: 36)
            Text(account.isLoggedIn ? account.accountLabel : "登录")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.ink).lineLimit(1)
        }
        .padding(.leading, 5).padding(.trailing, 14)
        .frame(minHeight: 46)
        .background(Brand.surface, in: Capsule())
        .overlay(Capsule().stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
        .shadow(color: Color.black.opacity(0.08), radius: 8, x: 0, y: 3)
    }

    private var statsCard: some View {
        HStack(spacing: 0) {
            statColumn(icon: "bookmark.fill", title: "表达收藏", value: "\(saved.count)", unit: "条")
            Rectangle().fill(Brand.line.opacity(0.8)).frame(width: AppMetrics.hairline, height: 42)
            statColumn(icon: "arrow.down.circle.fill", title: "离线课程", value: "\(store.visibleOffline.count)", unit: "门")
            Rectangle().fill(Brand.line.opacity(0.8)).frame(width: AppMetrics.hairline, height: 42)
            statColumn(icon: "books.vertical.fill", title: "云库课程", value: "\(store.materials.count)", unit: "门")
        }
        .padding(.vertical, 14).padding(.horizontal, 8)
        .background(
            LinearGradient(colors: [Brand.surface, Brand.surface2.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
        .shadow(color: Color.black.opacity(0.10), radius: 16, x: 0, y: 6)
    }

    private var syncCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Brand.green.opacity(0.12))
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Brand.green)
            }.frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("同步").font(.system(size: 16, weight: .semibold)).foregroundStyle(Brand.ink)
                Text(account.isLoggedIn ? "账号进度同步预留" : "登录账号后启用同步")
                    .font(.system(size: 12)).foregroundStyle(Brand.muted)
            }
            Spacer(minLength: 8)
            Text(account.isLoggedIn ? account.accountLabel : "未登录")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(account.isLoggedIn ? Brand.green : Brand.amber).lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.muted)
        }
        .padding(14)
        .background(
            LinearGradient(colors: [Brand.surface, Brand.surface2.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
        .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 5)
    }

    private var appearanceSelector: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("外观主题").font(.system(size: 15, weight: .medium)).foregroundStyle(Brand.ink)
            HStack(spacing: 8) {
                ForEach(appearanceOptions.indices, id: \.self) { idx in
                    let option = appearanceOptions[idx]
                    let selected = appearance == option.tag
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { appearance = option.tag }
                        Haptics.selection()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: option.icon).font(.system(size: 12, weight: .semibold))
                            Text(option.title).font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(selected ? Brand.green : Brand.muted)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(selected ? Brand.selection : Brand.surface2, in: Capsule())
                        .overlay(Capsule().stroke(selected ? Brand.green.opacity(0.5) : Brand.line.opacity(0.8), lineWidth: AppMetrics.hairline))
                    }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.96))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 12)
    }

    private func statColumn(icon: String, title: String, value: String, unit: String) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().fill(Brand.green.opacity(0.12))
                Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.green)
            }.frame(width: 30, height: 30)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Brand.ink)
                Text(unit).font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.muted)
            }
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Brand.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .semibold)).tracking(0.5)
                .foregroundStyle(Brand.muted).padding(.horizontal, 4)
            content()
                .padding(.horizontal, 14)
                .background(
                    LinearGradient(colors: [Brand.surface, Brand.surface2.opacity(0.45)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
                .shadow(color: Color.black.opacity(0.08), radius: 14, x: 0, y: 5)
        }
    }

    private func iconTile(icon: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.green.opacity(0.10))
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Brand.green)
        }.frame(width: 36, height: 36)
    }

    private func profileRow(icon: String, title: String, value: String, subtitle: String, valueColor: Color = Brand.green) -> some View {
        HStack(spacing: 12) {
            iconTile(icon: icon)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(Brand.ink)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Brand.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing).lineLimit(2)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Brand.muted)
        }
        .padding(.vertical, 13)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }

    private func settingsToggle(icon: String, title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            iconTile(icon: icon)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(Brand.ink)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Brand.muted)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn).labelsHidden().tint(Brand.green)
        }
        .padding(.vertical, 12)
        .frame(minHeight: 64)
    }
}

struct MacLinkageView: View {
    var body: some View {
        PageScroll(spacing: AppMetrics.section) {
            PaperCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("当前状态").sectionTitle()
                        Spacer(minLength: 8)
                        Badge("本机模式", color: Brand.muted)
                    }
                    LinkageStatusView(status: LinkageEnvironment.current, compact: false)
                    Text("当前版本的真实课程、字幕、词级时间与连读/弱读标注从 Mac 导出到私人云库；学习位置、复习与收藏仍只保存在本机。配对、进度续学与冲突选择、精讲随课、FSRS 复习同步等能力会按 P1/P2 阶段实现；实现之前界面不会显示“已同步”。")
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
            Notice(text: "状态文案遵循 03 规格 §7.4。没有实现的能力只显示“待开发”“在 Mac 使用”或“本机模式”。")
        }
        .navigationTitle("与 Mac 联动")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ConnectionView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var address = ""
    @State private var token = ""
    @State private var localHTTP = false
    @State private var loaded = false
    @State private var saved = false

    var body: some View {
        PageScroll(spacing: AppMetrics.section) {
            Text("服务根地址与访问令牌").sectionTitle()
            PaperCard {
                VStack(alignment: .leading, spacing: 14) {
                    fieldLabel("服务根地址")
                    TextField("https://your-library.example", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("服务根地址")
                        .fieldChrome()
                    fieldLabel("Bearer 访问令牌")
                    SecureField("Bearer 访问令牌", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("Bearer 访问令牌")
                        .fieldChrome()
                    HStack(spacing: 8) {
                        Button("填入服务器") { address = "https://152.136.109.23"; localHTTP = false }
                            .buttonStyle(GhostButtonStyle())
                        Button("填入局域网") { address = "http://192.168.1.9:8091"; localHTTP = true }
                            .buttonStyle(GhostButtonStyle())
                    }
                    Toggle("允许局域网 HTTP 开发连接", isOn: $localHTTP)
                        .tint(Brand.green).frame(minHeight: 44)
                    Notice(text: "默认 HTTPS，不带 /api 或子路径。HTTP 仅显式私网或回环 IP；不开放公网明文，不接受 localhost 或 .local。手机的 127.0.0.1 不是 Mac。")
                }
            }
            VStack(spacing: 10) {
                Button("保存配置与令牌") {
                    do { try apply(); saved = true } catch { store.error = error.localizedDescription }
                }
                .buttonStyle(SecondaryButtonStyle())
                Button {
                    do { try apply(); Task { await store.refresh() } } catch { store.error = error.localizedDescription }
                } label: {
                    HStack(spacing: 8) {
                        Text("保存并真实测试")
                        if store.loading { ProgressView().tint(.white) }
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(store.loading)
                Text(store.status).footnoteText().foregroundStyle(Brand.muted)
                if let error = store.connectionError {
                    Text(error).footnoteText().foregroundStyle(Brand.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Text("安全与边界").sectionTitle()
            PaperCard {
                Text("令牌存本机 Keychain，不写 manifest、媒体 URL 或日志。私人单库不是多用户登录系统。地址存偏好，本机媒体排除备份；更换服务后缓存按地址隔离。保存配置不代表连接成功。")
                    .footnoteText().foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(4)
            }
        }
        .navigationTitle("私人资料库")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            address = store.address; token = store.token; localHTTP = store.localHTTP
            if address.isEmpty { address = "https://152.136.109.23" }
        }
        .alert("已保存", isPresented: $saved) {
            Button("好", role: .cancel) {}
        } message: {
            Text("令牌已保存到 Keychain，请真实测试服务可达性。")
        }
    }

    private func fieldLabel(_ value: String) -> some View {
        Text(value).font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
    }

    private func apply() throws {
        _ = try CloudConfiguration(address: address, token: token, allowLocalHTTP: localHTTP)
        let oldAddress = store.address, oldToken = store.token, oldHTTP = store.localHTTP
        store.address = address; store.token = token; store.localHTTP = localHTTP
        do { try store.saveConnection() } catch {
            store.address = oldAddress; store.token = oldToken; store.localHTTP = oldHTTP
            throw error
        }
    }
}

private extension View {
    func fieldChrome() -> some View {
        self.textFieldStyle(.plain)
            .font(.body)
            .padding(.horizontal, 12).padding(.vertical, 11)
            .background(Brand.paper, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Brand.line, lineWidth: AppMetrics.hairline))
            .frame(minHeight: 44)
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
                    Text("\(store.visibleOffline.count) 份当前服务的本机快照").listSub().foregroundStyle(Brand.muted)
                }
            }
            if !store.downloads.isEmpty || !store.verifying.isEmpty {
                Notice(text: "有前台下载或校验进行中。请保持 App 打开；切出、锁屏或终止不保证继续，不提供后台下载承诺。")
            }
            Text("离线资料").sectionTitle()
            if store.visibleOffline.isEmpty {
                PaperCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(Brand.muted)
                        Text("还没有离线资料").listTitle()
                        Text("到课程详情下载并校验媒体；校验通过后可离线播放。").listSub().foregroundStyle(Brand.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(store.visibleOffline) { item in
                    PaperCard {
                        VStack(alignment: .leading, spacing: 8) {
                            NavigationLink { MaterialDetail(material: item.material) } label: {
                                HStack(alignment: .center, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.material.title).listTitle()
                                        Text("离线快照 v\(item.material.version) · \(ByteCountFormatter.string(fromByteCount: item.material.media?.bytes ?? 0, countStyle: .file))")
                                            .listSub().foregroundStyle(Brand.muted)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Brand.muted)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().overlay(Brand.line)
                            Button("移除本机下载", role: .destructive) { removal = item }
                                .font(.footnote.weight(.medium)).frame(minHeight: 44)
                        }
                    }
                }
            }
            PaperCard {
                Text("只移除手机上的文件，不删除服务器内容、文本收藏或学习位置。切回原服务地址可访问该服务仍保留的快照。")
                    .footnoteText().foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true).lineSpacing(4)
            }
        }
        .navigationTitle("存储与离线资料")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("移除这台设备的下载？", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })) {
            Button("移除本机下载", role: .destructive) { if let removal { store.remove(removal) }; removal = nil }
        } message: {
            Text("只移除手机上的文件，不影响 Mac 与云端。下次播放需重新下载。")
        }
    }
}

struct SavedExpressionsView: View {
    @EnvironmentObject private var saved: SavedExpressionStore
    @State private var removal: SavedExpression?

    var body: some View {
        PageScroll(spacing: AppMetrics.section) {
            if saved.items.isEmpty {
                PaperCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "bookmark").font(.title2).foregroundStyle(Brand.muted)
                        Text("还没有文本收藏").listTitle()
                        Text("练习时留下单词、短语或整句，之后在本机回顾。").listSub().foregroundStyle(Brand.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(saved.items) { item in
                    PaperCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Badge(item.kind.title)
                            Text(item.text)
                                .scaledFont(size: 20, weight: .regular, design: .serif, relativeTo: .title3)
                                .foregroundStyle(Brand.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .lineSpacing(5)
                                .textSelection(.enabled)
                            if let translation = item.translation {
                                Text(translation).chineseTranslation().foregroundStyle(Brand.muted)
                            }
                            if let source = item.sourceTitle {
                                Text(source).footnoteText().foregroundStyle(Brand.muted)
                            }
                            Divider().overlay(Brand.line)
                            Button("删除收藏", role: .destructive) { removal = item }
                                .font(.footnote.weight(.medium)).frame(minHeight: 44)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Notice(text: "仅保存在本机，不生成 FSRS 排期，也不会同步到 Mac。")
        }
        .navigationTitle("收藏与生词")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("删除这条本机收藏？", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })) {
            Button("删除收藏", role: .destructive) { if let removal { saved.remove(removal) }; removal = nil }
        }
    }
}

struct UploadGuide: View {
    var body: some View {
        PageScroll(spacing: AppMetrics.section) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "laptopcomputer.and.iphone").font(.title).foregroundStyle(Brand.green)
                Text("Mac 上传一次，\n手机独立学习。").pageTitle()
            }
            PaperCard {
                VStack(alignment: .leading, spacing: 18) {
                    guide("01", "部署私人资料服务", "按 server/cloud/README.md 部署独立 Cloud v1，配置 SHADOW_CLOUD_TOKEN。不是多用户账户系统。")
                    Divider().overlay(Brand.line)
                    guide("02", "上传有权使用的资料", "使用 tools/cloud_upload.py 上传字幕与原始媒体，具体参数以工具帮助为准。媒体上传完成后才会进入云库列表。")
                    Divider().overlay(Brand.line)
                    guide("03", "手机下载，再断网学习", "在“我的 → 私人资料库”填写 HTTPS 根地址与令牌，真实测试后下载课程。长度与 SHA-256 校验成功后，本机播放不再依赖 Mac 在线。")
                }
            }
            Notice(text: "手机不运行 Python、yt-dlp 或 deno，不调用 Mac 专用导入接口。课程上传与下载当前可用；进度/SRS 同步、配对与录音上传仍待开发。")
            NavigationLink { MacLinkageView() } label: {
                Label("查看联动能力与阶段", systemImage: "info.circle").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(GhostButtonStyle())
        }
        .navigationTitle("上传指南")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func guide(_ index: String, _ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(index).scaledFont(size: 20, weight: .regular, design: .serif, relativeTo: .title3).foregroundStyle(Brand.green)
            Text(title).listTitle()
            Text(text).listSub().foregroundStyle(Brand.muted).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
