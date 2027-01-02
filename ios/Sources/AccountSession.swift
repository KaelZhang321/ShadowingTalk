import Combine
import Foundation
import Security
import UIKit

enum AccountTokenVault {
    private static let service = "com.kael.shadowingtalk.ios.account"
    private static let account = "access-token"
    private static let cloudAccount = "cloud-token"

    private static func query(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
    }

    private static func readKey(_ key: String) -> String? {
        var item: CFTypeRef?
        var q = query(for: key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private static func saveKey(_ key: String, value: String?) -> Bool {
        let deleteStatus = SecItemDelete(query(for: key) as CFDictionary)
        guard let value, !value.isEmpty else {
            return deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound
        }
        var q = query(for: key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func read() -> String? { readKey(account) }
    @discardableResult static func save(_ token: String?) -> Bool { saveKey(account, value: token) }

    static func readCloudToken() -> String? { readKey(cloudAccount) }
    @discardableResult static func saveCloudToken(_ token: String?) -> Bool { saveKey(cloudAccount, value: token) }
}

/// Reserved iOS account session. Login/register and account API checks work
/// against docs/ACCOUNT_SYNC_API.md; local progress mapping to the shared
/// snapshot is intentionally left for a later version.
@MainActor
final class AccountSession: ObservableObject {
    static let defaultBaseURL = AccountClient.defaultBaseURL

    @Published var baseURL: String
    @Published private(set) var token: String?
    @Published private(set) var cloudToken: String?
    @Published private(set) var user: AccountUser?
    @Published var loading = false
    @Published var error: String?
    @Published var cloudInfo: String?
    @Published private(set) var lastPull: AccountSyncPullResponse?
    @Published private(set) var sessions: [AccountDeviceSession] = []
    @Published private(set) var sessionsLoading = false
    @Published var securityMessage: String?

    private let defaults = UserDefaults.standard
    private let baseKey = "account.baseURL"
    private let userKey = "account.user"
    private static let syncDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    init() {
        let saved = defaults.string(forKey: baseKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        baseURL = saved.isEmpty ? Self.defaultBaseURL : saved
        token = AccountTokenVault.read()
        cloudToken = AccountTokenVault.readCloudToken()
        if let data = defaults.data(forKey: userKey) {
            user = try? JSONDecoder().decode(AccountUser.self, from: data)
        }
    }

    var isLoggedIn: Bool { token != nil }
    /// Automatic per-user cloud access token bound to the logged-in account.
    var activeCloudToken: String? {
        if let cloudToken, !cloudToken.isEmpty { return cloudToken }
        if let token, !token.isEmpty { return token }
        return nil
    }
    var accountLabel: String {
        guard let user else { return "未登录" }
        return user.username.isEmpty ? user.email : user.username
    }

    func setBaseURL(_ value: String) {
        let normalized = AccountClient.normalizeBase(value)
        baseURL = normalized
        defaults.set(normalized, forKey: baseKey)
    }

    func clearError() { error = nil }

    func register(email: String, password: String, username: String) async {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty else { error = "请输入邮箱地址。"; return }
        guard password.count >= 6 else { error = "密码至少 6 位。"; return }
        setBaseURL(baseURL)
        loading = true
        error = nil
        defer { loading = false }
        do {
            let response = try await AccountClient(baseURL: baseURL).register(
                email: trimmedEmail,
                password: password,
                username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                platform: "ios",
                device: UIDevice.current.model
            )
            apply(response)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func login(email: String, password: String) async {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty, !password.isEmpty else { error = "请输入邮箱和密码。"; return }
        setBaseURL(baseURL)
        loading = true
        error = nil
        defer { loading = false }
        do {
            let response = try await AccountClient(baseURL: baseURL).login(
                email: trimmedEmail,
                password: password,
                platform: "ios",
                device: UIDevice.current.model
            )
            apply(response)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func logout() async {
        loading = true
        if let token {
            await AccountClient(baseURL: baseURL).logout(token: token)
        }
        token = nil
        cloudToken = nil
        user = nil
        lastPull = nil
        cloudInfo = nil
        sessions = []
        securityMessage = nil
        error = nil
        AccountTokenVault.save(nil)
        AccountTokenVault.saveCloudToken(nil)
        defaults.removeObject(forKey: userKey)
        loading = false
    }

    func ensureCloudToken() async {
        guard let token else { return }
        if let existing = cloudToken, !existing.isEmpty { return }
        do {
            let response = try await AccountClient(baseURL: baseURL).meSession(token: token)
            cacheUser(response.user)
            if let ct = response.cloudToken, !ct.isEmpty {
                cloudToken = ct
                AccountTokenVault.saveCloudToken(ct)
            }
        } catch {
            // Keep existing session token as fallback; background reconnect handles transient offline state.
        }
    }

    func refreshMe() async {
        guard let token else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let response = try await AccountClient(baseURL: baseURL).meSession(token: token)
            cacheUser(response.user)
            if let ct = response.cloudToken, !ct.isEmpty {
                cloudToken = ct
                AccountTokenVault.saveCloudToken(ct)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func checkCloudProgress() async {
        guard let token else { error = "请先登录账号。"; return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let response = try await AccountClient(baseURL: baseURL).pullProgress(token: token)
            lastPull = response
            if response.hasData {
                let date = Date(timeIntervalSince1970: response.updatedAt)
                let platform = (response.platform?.isEmpty == false ? response.platform : nil) ?? "未知设备"
                cloudInfo = "云端已有学习进度快照 · revision \(response.revision) · \(platform) · \(Self.syncDateFormatter.string(from: date))"
            } else {
                cloudInfo = "云端暂无学习进度快照。"
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Reserved for the next phase: upload a snapshot built from iOS progress.
    @discardableResult
    func pushSnapshot(_ snapshot: LearningProgressSnapshot, force: Bool = false) async -> AccountSyncPushResponse? {
        guard let token else { error = "请先登录账号。"; return nil }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let response = try await AccountClient(baseURL: baseURL).pushProgress(token: token, snapshot: snapshot, force: force)
            if response.accepted {
                cloudInfo = "进度快照已上传 · revision \(response.revision)"
            } else {
                cloudInfo = "云端已有更新的进度（revision \(response.revision)），本次未覆盖。"
            }
            return response
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func loadSessions() async {
        guard let token else { return }
        sessionsLoading = true
        defer { sessionsLoading = false }
        do {
            sessions = try await AccountClient(baseURL: baseURL).sessions(token: token)
        } catch {
            securityMessage = error.localizedDescription
        }
    }

    func revokeSession(id: String? = nil, othersOnly: Bool = false) async {
        guard let token else { return }
        sessionsLoading = true
        securityMessage = nil
        defer { sessionsLoading = false }
        do {
            let res = try await AccountClient(baseURL: baseURL).revokeSession(token: token, sessionId: id, othersOnly: othersOnly)
            sessions = res.items
            securityMessage = othersOnly
                ? (res.revoked > 0 ? "已下线 \(res.revoked) 台其他设备。" : "当前没有其他已登录设备。")
                : (res.revoked > 0 ? "该设备会话已下线。" : "未找到该会话。")
        } catch {
            securityMessage = error.localizedDescription
        }
    }

    func rotateCloudToken() async {
        guard let token else { return }
        sessionsLoading = true
        securityMessage = nil
        defer { sessionsLoading = false }
        do {
            let newCT = try await AccountClient(baseURL: baseURL).rotateCloudToken(token: token)
            cloudToken = newCT
            let ok = AccountTokenVault.saveCloudToken(newCT)
            securityMessage = ok ? "已轮换个人云端访问令牌，旧令牌已立即失效。" : "云端令牌已轮换，但钥匙串写入失败。"
        } catch {
            securityMessage = error.localizedDescription
        }
    }

    private func apply(_ response: AccountAuthResponse) {
        token = response.token
        let saved = AccountTokenVault.save(response.token)
        if let ct = response.cloudToken, !ct.isEmpty {
            cloudToken = ct
            AccountTokenVault.saveCloudToken(ct)
        } else {
            cloudToken = nil
            AccountTokenVault.saveCloudToken(nil)
        }
        cacheUser(response.user)
        error = saved ? nil : "登录成功，但令牌未能保存到钥匙串，重启后需要重新登录。"
        cloudInfo = nil
    }

    private func cacheUser(_ value: AccountUser) {
        user = value
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: userKey)
        }
    }
}
