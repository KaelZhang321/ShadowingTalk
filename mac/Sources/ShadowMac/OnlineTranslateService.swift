import Foundation
import Security
import ShadowCore

// MARK: - DeepL Key 安全存储（迁移自 snapper KeychainStore，仅保留本项目所需能力）
//
// DeepL API Key 只写 macOS 钥匙串，不进 UserDefaults、不写日志、不进入 AI 上下文。

public enum DeepLKeyStore {
    private static let service = "com.fubao.shadow.mac.secrets"
    private static let account = "deepl.apiKey"

    public static func save(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else { return }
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
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainFailure(addStatus) }
        } else if status != errSecSuccess {
            throw KeychainFailure(status)
        }
    }

    public static func load() -> String? {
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

    public static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    public static var hasKey: Bool {
        !(load()?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    public struct KeychainFailure: Error, LocalizedError {
        let status: OSStatus
        init(_ status: OSStatus) { self.status = status }
        public var errorDescription: String? { "钥匙串读写失败（\(status)）" }
    }
}

// MARK: - 在线翻译提供方偏好与调用

public enum TranslationPreferences {
    public static let providerKey = "shadow.translationProvider"

    public static var provider: OnlineTranslationProvider {
        get {
            let raw = AppSettings.string(providerKey, default: OnlineTranslationProvider.google.rawValue)
            return OnlineTranslationProvider(rawValue: raw) ?? .google
        }
        set { AppSettings.set(newValue.rawValue, forKey: providerKey) }
    }
}

public enum OnlineTranslateService {
    public enum TranslateError: LocalizedError {
        case disabled
        case missingDeepLKey

        public var errorDescription: String? {
            switch self {
            case .disabled: return "已在设置中关闭在线翻译，可改用本机词典或 AI 深度解析。"
            case .missingDeepLKey: return "尚未配置 DeepL API Key：请到「设置 → 词典与翻译」粘贴 Key（仅存钥匙串），或改用 Google 免费翻译。"
            }
        }
    }

    public static func translate(_ text: String, provider: OnlineTranslationProvider, pair: LanguagePair = .enToZh) async throws -> OnlineTranslation {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard provider != .off else { throw TranslateError.disabled }
        let request: URLRequest
        switch provider {
        case .off:
            throw TranslateError.disabled
        case .google:
            request = try GoogleTranslator.makeRequest(text: trimmed, sourceLanguage: pair.googleSource, targetLanguage: pair.googleTarget)
        case .deepl:
            guard let key = DeepLKeyStore.load(), !key.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw TranslateError.missingDeepLKey
            }
            request = try DeepLTranslator.makeRequest(text: trimmed, apiKey: key, sourceLang: pair.deepLSource, targetLang: pair.deepLTarget)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "ShadowingTalk.Translate", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "\(provider.meaningSource.displayName) 返回 HTTP \(http.statusCode)"])
        }
        let translated = provider == .deepl ? try DeepLTranslator.parse(data) : try GoogleTranslator.parse(data)
        return OnlineTranslation(provider: provider, text: translated)
    }
}
