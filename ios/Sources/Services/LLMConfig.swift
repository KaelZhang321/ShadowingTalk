import Combine
import Foundation
import Security

enum LLMProvider: String, CaseIterable, Identifiable, Codable {
    case deepseek
    case qwen
    case doubao
    case custom

    var id: String { rawValue }
    static let defaultProvider: LLMProvider = .deepseek

    var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .qwen: return "千问"
        case .doubao: return "豆包"
        case .custom: return "自定义 OpenAI"
        }
    }

    var subtitle: String {
        switch self {
        case .deepseek: return "默认推荐 · DeepSeek OpenAI 协议"
        case .qwen: return "阿里云百炼 DashScope 兼容模式"
        case .doubao: return "火山方舟 Ark OpenAI 协议"
        case .custom: return "任意标准 OpenAI 协议接口"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/v1"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .doubao: return "https://ark.cn-beijing.volces.com/api/v3"
        case .custom: return "https://api.openai.com/v1"
        }
    }

    var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .qwen: return "qwen-plus"
        case .doubao: return "doubao-1-5-pro-32k-250115"
        case .custom: return "gpt-4o-mini"
        }
    }

    var suggestedModels: [String] {
        switch self {
        case .deepseek: return ["deepseek-chat", "deepseek-reasoner"]
        case .qwen: return ["qwen-plus", "qwen-turbo", "qwen-max"]
        case .doubao: return ["doubao-1-5-pro-32k-250115", "doubao-1-5-lite-32k-250115", "doubao-seed-1-6-250615"]
        case .custom: return ["gpt-4o-mini", "gpt-4o"]
        }
    }

    var modelHint: String {
        switch self {
        case .deepseek: return "常用 deepseek-chat（快、准）或 deepseek-reasoner"
        case .qwen: return "阿里云百炼模型名，如 qwen-plus / qwen-turbo / qwen-max"
        case .doubao: return "可填官方模型 ID 或你在火山方舟创建的接入点 ID（ep-...）"
        case .custom: return "填写目标 OpenAI 兼容服务支持的 model 名称"
        }
    }
}

enum LLMConfigError: LocalizedError, Equatable {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

/// Pure Foundation OpenAI Chat Completions protocol helper (unit-tested in ios/Checks/main.swift).
enum LLMProtocol {
    static let defaultSentenceSystemPrompt = """
    你是一位资深英语口语与跟读教练，擅长把英文地道表达讲得简洁透彻、拿来就能说。
    请严格使用清晰的中文 Markdown 结构化输出，控制在 4 个小节内，不要废话寒暄：
    ### 1. 核心表达与词块
    提炼 2–4 个最值得记忆的高频词块/固定搭配，附中文含义。
    ### 2. 句型与语法拆解
    用一句话讲清句子主干与关键语法结构，点出容易理解错或用错的地方。
    ### 3. 连读、弱读与节奏提示
    标注最关键的连读、失去爆破、弱读和重读词，帮助用户跟读更自然地道。
    ### 4. 地道口语替换
    给出 1–2 句同场景下母语者常用的自然替换表达（附中文）。
    """

    static let defaultWordSystemPrompt = """
    你是一位资深英语口语词汇教练。请用简洁清晰的中文 Markdown 精讲用户选中的单词或短语，控制在 4 点内：
    1. **语境核心含义**：结合所在句子说明最贴切的词义与语气；
    2. **发音与连读注意**：重音位置或口语中的常见弱读/连读；
    3. **高频地道搭配**：给出 2–3 个实用短语搭配；
    4. **口语例句**：1 句自然生活例句（附中文）。
    """

    /// Validates & normalizes an OpenAI-compatible base URL into its `/chat/completions` endpoint.
    static func chatCompletionsURL(from rawBaseURL: String) throws -> URL {
        var trimmed = rawBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard !trimmed.isEmpty,
              let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              scheme == "https",
              let host = comps.host, !host.isEmpty,
              comps.user == nil, comps.password == nil,
              comps.query == nil, comps.fragment == nil,
              let url = comps.url else {
            throw LLMConfigError.message("接口地址必须是有效的 HTTPS 地址，且不能包含账号密码或查询参数。")
        }
        let lowerPath = comps.path.lowercased()
        if lowerPath.hasSuffix("/chat/completions") {
            return url
        }
        if comps.path.isEmpty || comps.path == "/" {
            return url.appendingPathComponent("v1").appendingPathComponent("chat").appendingPathComponent("completions")
        }
        return url.appendingPathComponent("chat").appendingPathComponent("completions")
    }

    static func buildSentenceUserPrompt(sentence: String, translation: String?) -> String {
        let zh = (translation ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if zh.isEmpty {
            return "请精讲下面这句英文跟读素材：\n英文：\(sentence)"
        }
        return "请精讲下面这句英文跟读素材：\n英文：\(sentence)\n参考译文：\(zh)"
    }

    static func buildWordUserPrompt(word: String, sentenceContext: String?) -> String {
        let ctx = (sentenceContext ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if ctx.isEmpty {
            return "请精讲单词/短语：\(word)"
        }
        return "请精讲单词/短语「\(word)」，它出现在以下句子语境中：\n\(ctx)"
    }

    /// Parses standard OpenAI `/chat/completions` JSON response (string or content-part array) and strips `<think>` tags.
    static func extractAssistantContent(from data: Data) throws -> (text: String, model: String?) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMConfigError.message("大模型返回内容不是有效的 JSON。")
        }
        if let err = root["error"] as? [String: Any] {
            let msg = (err["message"] as? String) ?? (err["code"] as? String) ?? "上游模型返回错误"
            throw LLMConfigError.message(msg)
        }
        let model = root["model"] as? String
        guard let choices = root["choices"] as? [[String: Any]], let first = choices.first else {
            throw LLMConfigError.message("大模型未返回有效的 choices 内容。")
        }
        let message = first["message"] as? [String: Any]
        var rawText = ""
        if let s = message?["content"] as? String {
            rawText = s
        } else if let parts = message?["content"] as? [[String: Any]] {
            rawText = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        } else if let s = first["text"] as? String {
            rawText = s
        }
        let cleaned = stripThinkBlocks(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw LLMConfigError.message("大模型返回了空内容，请检查模型名称或稍后重试。")
        }
        return (cleaned, model)
    }

    static func extractErrorMessage(from data: Data, statusCode: Int) -> String {
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = root["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
                return msg
            }
            if let msg = root["message"] as? String, !msg.isEmpty {
                return msg
            }
            if let detail = root["detail"] as? String, !detail.isEmpty {
                return detail
            }
        }
        switch statusCode {
        case 401: return "API 密钥无效或已过期（HTTP 401），请检查密钥。"
        case 402: return "账户余额不足或额度已用尽（HTTP 402）。"
        case 403: return "当前密钥无权访问该模型（HTTP 403）。"
        case 404: return "接口路径或模型名称不存在（HTTP 404），请检查 Base URL 与模型 ID。"
        case 429: return "请求过于频繁或触发限流（HTTP 429），请稍后重试。"
        default: return "大模型接口返回 HTTP \(statusCode)，请检查配置后重试。"
        }
    }

    static func stripThinkBlocks(_ input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<think>[\\s\\S]*?</think>", options: [.caseInsensitive]) else {
            return input
        }
        let range = NSRange(input.startIndex..., in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: "")
    }
}

/// Keychain storage strictly for per-provider LLM API keys (device-only, never synced or logged).
enum LLMKeychain {
    private static let service = "com.kael.shadowingtalk.ios.llm"

    private static func query(for provider: LLMProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "api-key.\(provider.rawValue)"
        ]
    }

    static func read(for provider: LLMProvider) -> String {
        var item: CFTypeRef?
        var q = query(for: provider)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let text = String(data: data, encoding: .utf8) else {
            return ""
        }
        return text
    }

    @discardableResult
    static func save(_ key: String, for provider: LLMProvider) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let del = SecItemDelete(query(for: provider) as CFDictionary)
        guard !trimmed.isEmpty else {
            return del == errSecSuccess || del == errSecItemNotFound
        }
        var q = query(for: provider)
        q[kSecValueData as String] = Data(trimmed.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

/// Persistent user configuration for OpenAI-compatible remote LLM providers (default: DeepSeek).
@MainActor
final class LLMConfigStore: ObservableObject {
    static let shared = LLMConfigStore()

    @Published var selectedProvider: LLMProvider
    @Published var baseURL: String
    @Published var model: String
    @Published var apiKey: String
    @Published var customSystemPrompt: String

    private let defaults = UserDefaults.standard
    private let providerKey = "llm.selectedProvider"
    private let promptKey = "llm.customSystemPrompt"

    private init() {
        let raw = defaults.string(forKey: providerKey) ?? LLMProvider.defaultProvider.rawValue
        let provider = LLMProvider(rawValue: raw) ?? .deepseek
        selectedProvider = provider
        baseURL = defaults.string(forKey: Self.baseURLKey(provider)) ?? provider.defaultBaseURL
        model = defaults.string(forKey: Self.modelKey(provider)) ?? provider.defaultModel
        apiKey = LLMKeychain.read(for: provider)
        customSystemPrompt = defaults.string(forKey: promptKey) ?? ""
    }

    private static func baseURLKey(_ p: LLMProvider) -> String { "llm.\(p.rawValue).baseURL" }
    private static func modelKey(_ p: LLMProvider) -> String { "llm.\(p.rawValue).model" }

    var isConfigured: Bool {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedKey.isEmpty && !trimmedModel.isEmpty && (try? LLMProtocol.chatCompletionsURL(from: baseURL)) != nil
    }

    func hasKey(for provider: LLMProvider) -> Bool {
        if provider == selectedProvider {
            return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !LLMKeychain.read(for: provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var summaryValue: String {
        isConfigured ? "\(selectedProvider.displayName) · 已配置" : "\(selectedProvider.displayName) · 未配置密钥"
    }

    var activeSystemPromptForSentence: String {
        let custom = customSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return custom.isEmpty ? LLMProtocol.defaultSentenceSystemPrompt : custom
    }

    func selectProvider(_ next: LLMProvider) {
        guard next != selectedProvider else { return }
        selectedProvider = next
        defaults.set(next.rawValue, forKey: providerKey)
        baseURL = defaults.string(forKey: Self.baseURLKey(next)) ?? next.defaultBaseURL
        model = defaults.string(forKey: Self.modelKey(next)) ?? next.defaultModel
        apiKey = LLMKeychain.read(for: next)
    }

    @discardableResult
    func save(baseURL: String, model: String, apiKey: String, customSystemPrompt: String) throws -> URL {
        let cleanBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrompt = customSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)

        let endpoint = try LLMProtocol.chatCompletionsURL(from: cleanBase)
        guard !cleanModel.isEmpty else {
            throw LLMConfigError.message("请输入模型名称（例如 \(selectedProvider.defaultModel)）。")
        }

        self.baseURL = cleanBase
        self.model = cleanModel
        self.apiKey = cleanKey
        self.customSystemPrompt = cleanPrompt

        defaults.set(selectedProvider.rawValue, forKey: providerKey)
        defaults.set(cleanBase, forKey: Self.baseURLKey(selectedProvider))
        defaults.set(cleanModel, forKey: Self.modelKey(selectedProvider))
        defaults.set(cleanPrompt, forKey: promptKey)
        let keychainOK = LLMKeychain.save(cleanKey, for: selectedProvider)
        if !keychainOK && !cleanKey.isEmpty {
            throw LLMConfigError.message("密钥未能保存到钥匙串，请重试。")
        }
        return endpoint
    }

    func resetProviderDefaults() {
        baseURL = selectedProvider.defaultBaseURL
        model = selectedProvider.defaultModel
        defaults.set(baseURL, forKey: Self.baseURLKey(selectedProvider))
        defaults.set(model, forKey: Self.modelKey(selectedProvider))
    }

    func clearCurrentAPIKey() {
        apiKey = ""
        LLMKeychain.save("", for: selectedProvider)
    }
}
