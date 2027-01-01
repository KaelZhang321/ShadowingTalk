import Foundation
import Security
import ShadowCore

/// 账号登录令牌只写入 macOS 钥匙串，不落在 SQLite 或日志中。
enum AccountKeychain {
    private static let service = "com.fubao.shadow.mac.secrets"
    private static let account = "account.sessionToken"

    static func save(_ token: String) {
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemUpdate(query as CFDictionary,
                                   [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            _ = SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
extension AppState {
    // MARK: - 会话载入与持久化

    func loadStoredAccountSession() {
        accountServerBase = AppSettings.string("shadow.accountSyncBase", default: AppDefaults.defaultBase)
        guard let token = AccountKeychain.load(), !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let email = AppSettings.string("shadow.accountEmail", default: "")
        guard !email.isEmpty else { return }
        accountToken = token
        accountUser = AccountUser(
            id: AppSettings.string("shadow.accountUserId", default: ""),
            email: email,
            username: AppSettings.string("shadow.accountUsername", default: String(email.split(separator: "@").first ?? "")),
            createdAt: AppSettings.double("shadow.accountCreatedAt", default: 0)
        )
        accountLastSyncStatus = AppSettings.string("shadow.accountLastSyncStatus", default: "")
        accountLastSyncAt = AppSettings.double("shadow.accountLastSyncAt", default: 0)
    }

    func setAccountServerBase(_ url: String) {
        let u = APIClient.shared.normalizeBase(url.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !u.isEmpty else { return }
        accountServerBase = u
        AppSettings.set(u, forKey: "shadow.accountSyncBase")
    }

    private func storeAccountSession(token: String, user: AccountUser) {
        accountToken = token
        accountUser = user
        AccountKeychain.save(token)
        AppSettings.set(user.id, forKey: "shadow.accountUserId")
        AppSettings.set(user.email, forKey: "shadow.accountEmail")
        AppSettings.set(user.username, forKey: "shadow.accountUsername")
        AppSettings.set(user.createdAt ?? 0, forKey: "shadow.accountCreatedAt")
        AppSettings.set(accountServerBase, forKey: "shadow.accountSyncBase")
    }

    func clearAccountSession() {
        accountSyncTask?.cancel()
        accountSyncTask = nil
        accountToken = ""
        accountUser = nil
        AccountKeychain.delete()
        AppSettings.remove("shadow.accountEmail")
        AppSettings.remove("shadow.accountUsername")
        AppSettings.remove("shadow.accountUserId")
        AppSettings.remove("shadow.accountCreatedAt")
        accountLastSyncStatus = ""
        accountLastSyncAt = 0
    }

    // MARK: - 注册 / 登录 / 退出

    /// 返回 nil 表示成功；否则返回可展示错误文案。
    func accountRegister(email: String, password: String, username: String) async -> String? {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEmail.isEmpty, !password.isEmpty else { return "请输入邮箱和密码" }
        if password.count < 6 { return "密码至少 6 位" }
        do {
            let res = try await APIClient.shared.accountRegister(base: accountServerBase, email: cleanEmail, password: password, username: cleanName)
            storeAccountSession(token: res.token, user: res.user)
            accountLastSyncStatus = "已注册并登录"
            await accountSyncNow(showToast: false)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// 返回 nil 表示成功；否则返回可展示错误文案。
    func accountLogin(email: String, password: String) async -> String? {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEmail.isEmpty, !password.isEmpty else { return "请输入邮箱和密码" }
        do {
            let res = try await APIClient.shared.accountLogin(base: accountServerBase, email: cleanEmail, password: password)
            storeAccountSession(token: res.token, user: res.user)
            await accountAdoptOrPushAfterLogin()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func accountLogout() async {
        let token = accountToken
        let base = accountServerBase
        if !token.isEmpty { await APIClient.shared.accountLogout(base: base, token: token) }
        clearAccountSession()
        showToast("已退出账号（本机学习进度保留）")
    }

    func refreshAccountSession() async {
        guard !accountToken.isEmpty else { return }
        do {
            let user = try await APIClient.shared.accountMe(base: accountServerBase, token: accountToken)
            accountUser = user
            AppSettings.set(user.username, forKey: "shadow.accountUsername")
        } catch APIError.http(let code, _) where code == 401 {
            clearAccountSession()
            showToast("账号登录已失效，请重新登录")
        } catch {
            // 离线时保留本地登录态
        }
    }

    private func localProgressLooksEmpty() -> Bool {
        progress.scores.isEmpty && progress.focus.isEmpty && progress.done.isEmpty
            && vocab.size == 0 && srsDeck.size == 0 && phraseBook.size == 0
            && attemptLog.count == 0 && courseLibrary.entries.isEmpty
    }

    private func accountAdoptOrPushAfterLogin() async {
        do {
            let remote = try await APIClient.shared.accountSyncPull(base: accountServerBase, token: accountToken)
            if remote.hasData, let snap = remote.payload, localProgressLooksEmpty() {
                applyLearningProgressSnapshot(snap)
                accountLastSyncAt = Date().timeIntervalSince1970
                accountLastSyncStatus = "已从云端恢复学习进度（rev \(remote.revision)）"
                AppSettings.set(accountLastSyncStatus, forKey: "shadow.accountLastSyncStatus")
                AppSettings.set(accountLastSyncAt, forKey: "shadow.accountLastSyncAt")
                showToast("已从云端恢复学习进度")
                return
            }
            await accountSyncNow(showToast: false)
        } catch {
            await accountSyncNow(showToast: false)
        }
    }

    // MARK: - 学习进度快照与同步

    func buildLearningProgressSnapshot() -> LearningProgressSnapshot {
        LearningProgressSnapshot(
            device: "mac", platform: "macOS", updatedAt: Date().timeIntervalSince1970,
            progress: progress, courseLibrary: courseLibrary, growth: growthLedger,
            ls100: ls100Archive, vocab: vocab.items,
            phrases: PhraseSyncBundle(order: phraseBook.order, items: phraseBook.items),
            review: review.all, srs: srsDeck.all, attempts: attemptLog.records,
            lessons: lessonStore.lessons)
    }

    func applyLearningProgressSnapshot(_ snap: LearningProgressSnapshot) {
        accountRestoreInProgress = true
        defer { accountRestoreInProgress = false }
        progress = snap.progress
        courseLibrary = snap.courseLibrary
        growthLedger = snap.growth
        ls100Archive = snap.ls100
        vocab.replaceAll(snap.vocab)
        phraseBook.replaceAll(order: snap.phrases.order, items: snap.phrases.items)
        review.replaceAll(snap.review)
        var dict: [String: SrsCard] = [:]
        for c in snap.srs { dict[c.id] = c }
        srsDeck.replaceAll(order: snap.srs.map { $0.id }, items: dict)
        attemptLog.replaceAll(snap.attempts)
        lessonStore.replaceAll(snap.lessons)
        saveStudyNow()
        objectWillChange.send()
    }

    /// 本地学习数据变化后延迟自动上传，避免频繁请求。
    func scheduleAccountSync() {
        guard accountAutoSyncReady, !accountToken.isEmpty, !accountRestoreInProgress else { return }
        accountSyncTask?.cancel()
        accountSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.accountSyncNow(showToast: false)
        }
    }

    func accountSyncNow(showToast notify: Bool = true) async {
        guard !accountToken.isEmpty else {
            if notify { showToast("请先登录账号") }
            return
        }
        guard !accountSyncing else { return }
        accountSyncing = true
        defer { accountSyncing = false }
        let snapshot = buildLearningProgressSnapshot()
        do {
            let res = try await APIClient.shared.accountSyncPush(base: accountServerBase, token: accountToken, snapshot: snapshot)
            let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
            if res.accepted {
                accountLastSyncAt = Date().timeIntervalSince1970
                accountLastSyncStatus = "已同步 \(df.string(from: Date())) · rev \(res.revision)"
                AppSettings.set(accountLastSyncStatus, forKey: "shadow.accountLastSyncStatus")
                AppSettings.set(accountLastSyncAt, forKey: "shadow.accountLastSyncAt")
                if notify { showToast("学习进度已同步到云端") }
            } else {
                accountLastSyncStatus = "云端有更新版本（rev \(res.revision)），可点「从云端恢复」"
                if notify { showToast(accountLastSyncStatus) }
            }
        } catch APIError.http(let code, let detail) where code == 401 {
            clearAccountSession()
            accountLastSyncStatus = "登录已失效，请重新登录"
            if notify { showToast("登录已失效，请重新登录") }
        } catch {
            accountLastSyncStatus = "同步失败：\(error.localizedDescription)（本地数据完好）"
            if notify { showToast("同步未完成：\(error.localizedDescription)") }
        }
    }

    /// 用云端最新进度覆盖本机（换机/重装恢复）；返回 nil 表示成功。
    func accountRestoreFromCloud() async -> String? {
        guard !accountToken.isEmpty else { return "请先登录账号" }
        do {
            let remote = try await APIClient.shared.accountSyncPull(base: accountServerBase, token: accountToken)
            guard remote.hasData, let snap = remote.payload else { return "云端还没有可恢复的学习进度" }
            applyLearningProgressSnapshot(snap)
            accountLastSyncAt = Date().timeIntervalSince1970
            accountLastSyncStatus = "已从云端恢复 · rev \(remote.revision)"
            AppSettings.set(accountLastSyncStatus, forKey: "shadow.accountLastSyncStatus")
            AppSettings.set(accountLastSyncAt, forKey: "shadow.accountLastSyncAt")
            showToast("已从云端恢复学习进度")
            return nil
        } catch APIError.http(let code, let detail) where code == 401 {
            clearAccountSession()
            return "登录已失效，请重新登录"
        } catch {
            return "恢复失败：\(error.localizedDescription)"
        }
    }
}
