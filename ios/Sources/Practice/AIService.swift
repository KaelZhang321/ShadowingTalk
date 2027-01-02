import Foundation
import SwiftUI
import UIKit

struct AILessonEntry: Codable, Equatable {
    let key: String
    let kind: String // "sent" or "word"
    let sourceText: String
    let content: String
    let model: String
    let source: String // "bundled" | "llm"
    let createdAt: Double
}

@MainActor
final class AIService: ObservableObject {
    static let shared = AIService()

    @Published private(set) var loadingKey: String?
    @Published private(set) var lastError: String?
    @Published private(set) var needsLLMConfig = false
    @Published private(set) var cache: [String: AILessonEntry] = [:]

    private let fileURL: URL
    private let persistQueue = DispatchQueue(label: "com.shadowingtalk.ios.ai-cache", qos: .utility)

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = support.appendingPathComponent("ShadowingTalk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("ai_lessons_cache.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([String: AILessonEntry].self, from: data) {
            cache = decoded
        }
    }

    static func cacheKey(kind: String, text: String) -> String {
        "\(kind):\(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    func cachedEntry(kind: String, text: String, bundledNote: String? = nil) -> AILessonEntry? {
        let key = Self.cacheKey(kind: kind, text: text)
        if let hit = cache[key] { return hit }
        if let bundled = bundledNote?.trimmingCharacters(in: .whitespacesAndNewlines), !bundled.isEmpty {
            return AILessonEntry(
                key: key,
                kind: kind,
                sourceText: text,
                content: bundled,
                model: "随课精讲",
                source: "bundled",
                createdAt: Date().timeIntervalSince1970
            )
        }
        return nil
    }

    func clearCache() {
        cache = [:]
        persist()
    }

    /// Minimal real OpenAI `/chat/completions` ping used by LLMSettingsView's connectivity test.
    func testConnection() async throws -> (model: String, preview: String) {
        let cfg = LLMConfigStore.shared
        let key = cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw LLMConfigError.message("请先填写 API Key。")
        }
        let endpoint = try LLMProtocol.chatCompletionsURL(from: cfg.baseURL)
        let res = try await callOpenAICompatible(
            endpoint: endpoint,
            apiKey: key,
            model: cfg.model,
            systemPrompt: "Reply concisely.",
            userPrompt: "Reply with only: OK",
            maxTokens: 24,
            timeout: 25
        )
        let preview = String(res.text.prefix(40))
        return (res.model ?? cfg.model, preview)
    }

    func fetchLesson(
        kind: String,
        text: String,
        translation: String? = nil,
        bundledNote: String? = nil,
        baseURL: String = "",
        token: String? = nil,
        forceRefresh: Bool = false
    ) async -> AILessonEntry? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = Self.cacheKey(kind: kind, text: trimmed)

        if !forceRefresh, let hit = cachedEntry(kind: kind, text: trimmed, bundledNote: bundledNote) {
            lastError = nil
            needsLLMConfig = false
            return hit
        }

        loadingKey = key
        lastError = nil
        needsLLMConfig = false
        defer { if loadingKey == key { loadingKey = nil } }

        let cfg = LLMConfigStore.shared
        guard cfg.isConfigured else {
            needsLLMConfig = true
            lastError = "尚未配置 \(cfg.selectedProvider.displayName) API 密钥。请先前往「设置 → 大模型配置」填写密钥（默认支持 DeepSeek、千问、豆包及 OpenAI 协议接口）。"
            return nil
        }

        let systemPrompt = kind == "word" ? LLMProtocol.defaultWordSystemPrompt : cfg.activeSystemPromptForSentence
        let userPrompt = kind == "word"
            ? LLMProtocol.buildWordUserPrompt(word: trimmed, sentenceContext: translation)
            : LLMProtocol.buildSentenceUserPrompt(sentence: trimmed, translation: translation)

        do {
            let endpoint = try LLMProtocol.chatCompletionsURL(from: cfg.baseURL)
            let result = try await callOpenAICompatible(
                endpoint: endpoint,
                apiKey: cfg.apiKey,
                model: cfg.model,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                maxTokens: kind == "word" ? 650 : 1100,
                timeout: 60
            )
            let modelBadge = "\(cfg.selectedProvider.displayName) · \(result.model ?? cfg.model)"
            let entry = AILessonEntry(
                key: key,
                kind: kind,
                sourceText: trimmed,
                content: result.text,
                model: modelBadge,
                source: "llm",
                createdAt: Date().timeIntervalSince1970
            )
            cache[key] = entry
            persist()
            return entry
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    private func callOpenAICompatible(
        endpoint: URL,
        apiKey: String,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int,
        timeout: TimeInterval
    ) async throws -> (text: String, model: String?) {
        var req = URLRequest(url: endpoint, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")

        let bodyObj: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ],
            "temperature": 0.4,
            "max_tokens": maxTokens,
            "stream": false
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)

        let sessionCfg = URLSessionConfiguration.ephemeral
        sessionCfg.urlCache = nil
        sessionCfg.timeoutIntervalForRequest = timeout
        sessionCfg.timeoutIntervalForResource = timeout + 10
        let session = URLSession(configuration: sessionCfg, delegate: SameOriginDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let err as URLError where err.code == .notConnectedToInternet {
            throw LLMConfigError.message("当前无网络连接，离线时可查看已缓存与随课精讲。")
        } catch let err as URLError where err.code == .timedOut {
            throw LLMConfigError.message("大模型响应超时，请稍后重试或切换更快的模型。")
        } catch {
            throw LLMConfigError.message("连接大模型接口失败：\(error.localizedDescription)")
        }

        guard let http = response as? HTTPURLResponse else {
            throw LLMConfigError.message("未收到有效的远端模型响应。")
        }
        guard (200...299).contains(http.statusCode) else {
            throw LLMConfigError.message(LLMProtocol.extractErrorMessage(from: data, statusCode: http.statusCode))
        }
        return try LLMProtocol.extractAssistantContent(from: data)
    }

    private func persist() {
        if cache.count > 240 {
            let kept = cache.values.sorted { $0.createdAt > $1.createdAt }.prefix(240)
            cache = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0) })
        }
        let snapshot = cache
        let target = fileURL
        persistQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: target, options: .atomic)
            }
        }
    }
}

/// Renders Markdown-formatted AI lesson output cleanly into structured blocks.
struct AILessonMarkdownBody: View {
    let content: String

    private var lines: [String] {
        content.components(separatedBy: .newlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, raw in
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    Spacer().frame(height: 2)
                } else if trimmed.hasPrefix("### ") {
                    Text(inlineMarkdown(String(trimmed.dropFirst(4))))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Brand.violet)
                        .padding(.top, 4)
                } else if trimmed.hasPrefix("## ") {
                    Text(inlineMarkdown(String(trimmed.dropFirst(3))))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Brand.violet)
                        .padding(.top, 4)
                } else if trimmed.hasPrefix("# ") {
                    Text(inlineMarkdown(String(trimmed.dropFirst(2))))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Brand.ink)
                        .padding(.top, 4)
                } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(Brand.cyan)
                            .frame(width: 5, height: 5)
                            .padding(.top, 7)
                        Text(inlineMarkdown(String(trimmed.dropFirst(2))))
                            .font(.system(size: 14.5))
                            .foregroundStyle(Brand.ink)
                            .lineSpacing(5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(inlineMarkdown(trimmed))
                        .font(.system(size: 14.5))
                        .foregroundStyle(Brand.ink)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func inlineMarkdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// Interactive AI Sentence / Word Deep-Dive Sheet
struct AILessonSheetView: View {
    @ObservedObject private var service = AIService.shared
    @ObservedObject private var llmConfig = LLMConfigStore.shared
    @EnvironmentObject private var account: AccountSession

    let kind: String
    let sourceText: String
    let translation: String?
    let bundledNote: String?
    let onSpeak: (String, String) -> Void

    @State private var entry: AILessonEntry?
    @State private var copied = false

    private var cacheKey: String { AIService.cacheKey(kind: kind, text: sourceText) }
    private var isLoading: Bool { service.loadingKey == cacheKey }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Source Quote Card
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Badge(kind == "word" ? "单词精讲" : "本句 AI 精讲", color: Brand.violet)
                    if let entry {
                        Badge(entry.source == "bundled" ? "随课离线" : entry.model, color: Brand.cyan)
                    } else {
                        Badge(llmConfig.selectedProvider.displayName, color: Brand.cyan)
                    }
                    Spacer()
                    NavigationLink {
                        LLMSettingsView {
                            Task { await load(force: true) }
                        }
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Brand.muted)
                            .frame(width: 34, height: 34)
                            .background(Brand.surface2, in: Circle())
                    }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.94))
                    .accessibilityLabel("大模型配置")

                    Button {
                        onSpeak(sourceText, "en-US")
                        Haptics.selection()
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Brand.cyan)
                            .frame(width: 34, height: 34)
                            .background(Brand.selection, in: Circle())
                    }
                    .buttonStyle(PressScaleButtonStyle(scale: 0.94))
                    .accessibilityLabel("朗读原句")
                }
                Text(sourceText)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let translation, !translation.isEmpty {
                    Text(translation)
                        .chineseTranslation()
                        .foregroundStyle(Brand.muted)
                }
            }
            .contentSurface(padding: 16, radius: 18)

            // AI Result / Loading / Config Prompt / Error
            if isLoading {
                VStack(spacing: 12) {
                    ProgressView().tint(Brand.violet)
                    Text("正在调用 \(llmConfig.selectedProvider.displayName)（\(llmConfig.model)）生成口语精讲…")
                        .font(.system(size: 13))
                        .foregroundStyle(Brand.muted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 150)
                .contentSurface(padding: 18, radius: 18)
            } else if let entry {
                VStack(alignment: .leading, spacing: 14) {
                    AILessonMarkdownBody(content: entry.content)
                    Divider().overlay(Brand.line)
                    HStack(spacing: 10) {
                        Text(entry.source == "bundled" ? "来自随课预置精讲（离线可用）" : "已缓存至本机，离线可随时回看")
                            .font(.system(size: 11))
                            .foregroundStyle(Brand.muted)
                            .lineLimit(1)
                        Spacer()
                        Button(copied ? "已复制" : "复制") {
                            UIPasteboard.general.string = entry.content
                            copied = true
                            Haptics.selection()
                            Task {
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                copied = false
                            }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.muted)

                        Button("重新生成") {
                            Task { await load(force: true) }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Brand.cyan)
                    }
                }
                .contentSurface(padding: 16, radius: 18)
            } else if let error = service.lastError {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: service.needsLLMConfig ? "key.fill" : "sparkles.slash")
                            .foregroundStyle(service.needsLLMConfig ? Brand.violet : Brand.amber)
                        Text(service.needsLLMConfig ? "需要配置大模型密钥" : "暂未获取到 AI 精讲")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Brand.ink)
                    }
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Brand.muted)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)

                    NavigationLink {
                        LLMSettingsView {
                            Task { await load(force: true) }
                        }
                    } label: {
                        Text(service.needsLLMConfig ? "前往配置大模型密钥（DeepSeek / 千问 / 豆包）" : "检查大模型配置与密钥")
                    }
                    .buttonStyle(PrimaryButtonStyle(accent: Brand.violet))

                    if !service.needsLLMConfig {
                        Button("重试生成精讲") {
                            Task { await load(force: true) }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .contentSurface(padding: 16, radius: 18)
            }
        }
        .task(id: cacheKey) {
            await load(force: false)
        }
    }

    private func load(force: Bool) async {
        if !force, let cached = service.cachedEntry(kind: kind, text: sourceText, bundledNote: bundledNote) {
            entry = cached
            return
        }
        entry = await service.fetchLesson(
            kind: kind,
            text: sourceText,
            translation: translation,
            bundledNote: bundledNote,
            baseURL: account.baseURL,
            token: account.token,
            forceRefresh: force
        )
    }
}
