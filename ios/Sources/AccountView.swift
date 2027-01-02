import SwiftUI

struct AccountView: View {
    @EnvironmentObject private var account: AccountSession
    @State private var mode = 0
    @State private var email = ""
    @State private var password = ""
    @State private var username = ""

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
            Text("登录后可跨设备同步学习进度与收藏；同步功能将在后续版本启用。")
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
                Text("同步").sectionTitle().foregroundStyle(Brand.ink)
                PaperCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("云端进度接口已就绪，本机学习进度的字段映射将在后续版本接入。")
                            .listSub().foregroundStyle(Brand.muted)
                            .fixedSize(horizontal: false, vertical: true).lineSpacing(4)
                        if let info = account.cloudInfo {
                            Text(info).font(.footnote.weight(.medium)).foregroundStyle(Brand.success)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button {
                            Task { await account.checkCloudProgress() }
                        } label: {
                            HStack(spacing: 8) {
                                if account.loading { ProgressView().controlSize(.small).tint(Brand.green) }
                                Text("检查云端进度")
                            }
                        }.buttonStyle(SecondaryButtonStyle()).disabled(account.loading)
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
