import SwiftUI

struct AccountView: View {
    @EnvironmentObject private var account: AccountSession
    @EnvironmentObject private var sync: CloudSyncManager
    @State private var mode = 0
    @State private var email = ""
    @State private var password = ""
    @State private var username = ""
    @State private var confirmRotateToken = false

    var body: some View {
        PageScroll(spacing: 20) {
            Text(account.isLoggedIn ? "账号" : "登录")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(Brand.ink)
            if let user = account.user, account.isLoggedIn {
                loggedInContent(user)
            } else {
                loggedOutContent
            }
        }
        .navigationTitle("账号")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .refreshable {
            if account.isLoggedIn {
                await account.loadSessions()
                await sync.syncNow(trigger: "pull-refresh")
            }
        }
        .task(id: account.isLoggedIn) {
            if account.isLoggedIn {
                await account.loadSessions()
            }
        }
        .confirmationDialog("轮换个人云端访问令牌？", isPresented: $confirmRotateToken) {
            Button("立即轮换", role: .destructive) {
                Task { await account.rotateCloudToken() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("轮换后将生成新的专属云端访问令牌，旧令牌立即失效；其他已登录设备将在下次启动时自动刷新。")
        }
    }

    private var loggedOutContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("账号方式", selection: $mode) {
                Text("登录").tag(0)
                Text("注册").tag(1)
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { _, _ in account.clearError() }
            PaperCard {
                VStack(spacing: 12) {
                    if mode == 1 {
                        field(TextField("用户名（可选）", text: $username))
                    }
                    field(
                        TextField("邮箱", text: $email)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    )
                    field(SecureField("密码（至少 6 位）", text: $password))
                }
            }
            if let error = account.error {
                Text(error).font(.footnote).foregroundStyle(Brand.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                Task {
                    if mode == 0 {
                        await account.login(email: email, password: password)
                    } else {
                        await account.register(email: email, password: password, username: username)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if account.loading { ProgressView().controlSize(.small).tint(Brand.onPrimary) }
                    Text(account.loading ? "请稍候…" : (mode == 0 ? "登录" : "创建账号"))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(account.loading || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
            Text("登录后自动开启学习进度、表达收藏与课程收藏的跨设备双向同步。")
                .footnoteText().foregroundStyle(Brand.muted)
                .fixedSize(horizontal: false, vertical: true).lineSpacing(4)
        }
    }

    private func loggedInContent(_ user: AccountUser) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            PaperCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(Brand.cyan.opacity(0.14))
                            Text(String((user.username.isEmpty ? user.email : user.username).prefix(1)).uppercased())
                                .font(.system(size: 20, weight: .bold, design: .rounded))
                                .foregroundStyle(Brand.cyan)
                        }.frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(user.username.isEmpty ? user.email : user.username)
                                .font(.headline).foregroundStyle(Brand.ink)
                            Text(user.email).font(.footnote).foregroundStyle(Brand.muted)
                        }
                        Spacer(minLength: 8)
                        Badge("已登录", color: Brand.success)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("跨端双向同步").sectionTitle().foregroundStyle(Brand.ink)
                PaperCard {
                    VStack(alignment: .leading, spacing: 12) {
                        LinkageStatusView(status: sync.linkageStatus, compact: false)
                        if sync.lastSyncedRevision > 0 || sync.lastSyncedAt > 0 {
                            HStack(spacing: 12) {
                                Text("云端版本 v\(sync.lastSyncedRevision)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Brand.cyan)
                                if sync.lastSyncedAt > 0 {
                                    Text(Date(timeIntervalSince1970: sync.lastSyncedAt).formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(Brand.muted)
                                }
                            }
                        } else {
                            Text("已接入跨设备双向同步：课程进度、100LS 累计遍数、今日统计、课程收藏与生词表达会自动合并并保留删除记录。")
                                .listSub().foregroundStyle(Brand.muted)
                                .fixedSize(horizontal: false, vertical: true).lineSpacing(4)
                        }
                        if let syncErr = sync.lastError {
                            Text(syncErr).font(.footnote).foregroundStyle(Brand.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !sync.conflicts.isEmpty {
                            Divider().overlay(Brand.line)
                            ForEach(sync.conflicts) { conflict in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("进度差异：\(conflict.materialTitle)")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Brand.ink)
                                    Text("\(conflict.remoteDevice) 第 \(conflict.remoteProgress.sentence + 1) 句 · 本机第 \(conflict.localProgress.sentence + 1) 句")
                                        .font(.caption)
                                        .foregroundStyle(Brand.muted)
                                    HStack(spacing: 8) {
                                        Button("使用远端进度") {
                                            sync.resolveConflict(conflict, useRemote: true)
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Brand.onPrimary)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background(Brand.buttonFill, in: Capsule())

                                        Button("保留本机进度") {
                                            sync.resolveConflict(conflict, useRemote: false)
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Brand.ink)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background(Brand.surface2, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        Button {
                            Task { await sync.syncNow(forcePush: false, trigger: "manual") }
                        } label: {
                            HStack(spacing: 8) {
                                if sync.isSyncing { ProgressView().controlSize(.small).tint(Brand.cyan) }
                                Text(sync.isSyncing ? "正在同步…" : "立即双向同步")
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(sync.isSyncing || account.loading)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("已登录设备与安全").sectionTitle().foregroundStyle(Brand.ink)
                    Spacer()
                    Button {
                        Task { await account.loadSessions() }
                    } label: {
                        Text(account.sessionsLoading ? "刷新中…" : "刷新")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Brand.cyan)
                    }
                    .disabled(account.sessionsLoading)
                }
                PaperCard {
                    VStack(alignment: .leading, spacing: 12) {
                        if account.sessions.isEmpty {
                            Text(account.sessionsLoading ? "正在读取已登录设备…" : "暂无设备会话记录，点右上角刷新。")
                                .font(.footnote)
                                .foregroundStyle(Brand.muted)
                        } else {
                            ForEach(Array(account.sessions.enumerated()), id: \.element.id) { idx, item in
                                HStack(spacing: 10) {
                                    Image(systemName: item.platform.lowercased().contains("mac") ? "laptopcomputer" : "iphone")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(item.current ? Brand.cyan : Brand.muted)
                                        .frame(width: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(item.device.isEmpty ? item.platform : item.device)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(Brand.ink)
                                            if item.current {
                                                Badge("本机", color: Brand.cyan)
                                            }
                                        }
                                        Text("\(item.platform.isEmpty ? "设备" : item.platform) · 最近活跃 \(Date(timeIntervalSince1970: item.lastSeenAt).formatted(date: .abbreviated, time: .shortened))")
                                            .font(.caption)
                                            .foregroundStyle(Brand.muted)
                                    }
                                    Spacer()
                                    if !item.current {
                                        Button("下线") {
                                            Task { await account.revokeSession(id: item.id) }
                                        }
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Brand.red)
                                        .padding(.horizontal, 10)
                                        .frame(minHeight: 30)
                                        .background(Brand.red.opacity(0.10), in: Capsule())
                                        .buttonStyle(.plain)
                                        .disabled(account.sessionsLoading)
                                    }
                                }
                                if idx < account.sessions.count - 1 {
                                    Divider().overlay(Brand.line)
                                }
                            }
                        }
                        if let note = account.securityMessage {
                            Text(note)
                                .font(.footnote)
                                .foregroundStyle(Brand.cyan)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Divider().overlay(Brand.line)
                        HStack(spacing: 10) {
                            Button("下线其他设备") {
                                Task { await account.revokeSession(othersOnly: true) }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Brand.ink)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(Brand.surface2, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .buttonStyle(PressScaleButtonStyle(scale: 0.97))
                            .disabled(account.sessionsLoading || account.sessions.filter { !$0.current }.isEmpty)

                            Button("轮换云端令牌") {
                                confirmRotateToken = true
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Brand.cyan)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(Brand.selection, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .buttonStyle(PressScaleButtonStyle(scale: 0.97))
                            .disabled(account.sessionsLoading)
                        }
                    }
                }
            }
            if let error = account.error {
                Text(error).font(.footnote).foregroundStyle(Brand.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                Task { await account.logout() }
            } label: {
                Text("退出登录")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.red)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Brand.red.opacity(0.10), in: RoundedRectangle(cornerRadius: AppMetrics.radiusButton, style: .continuous))
            }
            .buttonStyle(.plain).disabled(account.loading)
        }
    }

    private func field<Content: View>(_ content: Content) -> some View {
        content
            .font(.system(size: 15))
            .foregroundStyle(Brand.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(Brand.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Brand.line.opacity(0.9), lineWidth: AppMetrics.hairline))
    }
}
