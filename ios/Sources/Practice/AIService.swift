import Foundation
import SwiftUI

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

    func fetchLesson(
        kind: String,
        text: String,
        translation: String? = nil,
        bundledNote: String? = nil,
        baseURL: String,
        token: String?,
        forceRefresh: Bool = false
    ) async -> AILessonEntry? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = Self.cacheKey(kind: kind, text: trimmed)

        if !forceRefresh, let hit = cachedEntry(kind: kind, text: trimmed, bundledNote: bundledNote) {
            lastError = nil
            return hit
        }

        loadingKey = key
        lastError = nil
        defer { if loadingKey == key { loadingKey = nil } }

        let prompt: String
        if kind == "word" {
            let ctx = (translation ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            prompt = """
            请用简洁清晰的中文精讲英语单词/短语「\(trimmed)」\(ctx.isEmpty ? "" : "（语境：\(ctx)）")：
            1. 核心含义与语境用法
            2. 发音与连读注意
            3. 常见地道搭配（2-3个）
            4. 一句口语例句（附中文）
            """
        } else {
            let zh = (translation ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            prompt = """
            请作为资深英语口语教练，用清晰简洁的中文精讲下面这句英文跟读素材：
            英文：\(trimmed)
            \(zh.isEmpty ? "" : "参考译文：\(zh)")
            请按 4 个小节输出：
            1. 核心表达与高频词块
            2. 句型与语法拆解
            3. 口语连读/弱读/重音节奏提示
            4. 地道替换表达（1-2句）
            """
        }

        guard let cleanBase = URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              cleanBase.scheme?.lowercased() == "https" else {
            lastError = "AI 精讲服务仅支持 HTTPS 安全连接。"
            return nil
        }
        let endpoint = cleanBase.appendingPathComponent("api").appendingPathComponent("ai")
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 50
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let payload: [String: Any] = [
            "kind": kind,
            "prompt": prompt,
            "maxTokens": kind == "word" ? 600 : 900
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            lastError = "无法构造精讲请求。"
            return nil
        }
        req.httpBody = body

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: SameOriginDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                lastError = "未收到服务端响应，请检查网络。"
                return nil
            }
            struct AIReply: Decodable {
                let ok: Bool?
                let text: String?
                let model: String?
                let error: String?
                let detail: String?
            }
            let decoded = try? JSONDecoder().decode(AIReply.self, from: data)
            if (200...299).contains(http.statusCode), let content = decoded?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !content.isEmpty {
                let entry = AILessonEntry(
                    key: key,
                    kind: kind,
                    sourceText: trimmed,
                    content: content,
                    model: decoded?.model ?? "AI 教练",
                    source: "llm",
                    createdAt: Date().timeIntervalSince1970
                )
                cache[key] = entry
                persist()
                return entry
            }
            switch http.statusCode {
            case 401, 403:
                lastError = "请先登录账号后再使用在线 AI 精讲。"
            case 503:
                lastError = decoded?.detail ?? "服务端暂未配置大模型 API Key（本地已缓存或随课精讲仍可离线查看）。"
            case 404:
                lastError = "当前云端网关尚未开启 /api/ai 转发，随课预置精讲与词典仍可正常离线使用。"
            default:
                lastError = decoded?.detail ?? "AI 精讲请求失败（HTTP \(http.statusCode)），请稍后重试。"
            }
            return nil
        } catch let err as URLError where err.code == .notConnectedToInternet || err.code == .timedOut {
            lastError = "当前网络不可用或请求超时，离线时可查看已缓存与随课精讲。"
            return nil
        } catch {
            lastError = "AI 精讲连接失败：\(error.localizedDescription)"
            return nil
        }
    }

    private func persist() {
        // Cap cache at 240 most recent entries to keep disk footprint tiny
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

/// Interactive AI Sentence / Word Deep-Dive Sheet
struct AILessonSheetView: View {
    @ObservedObject private var service = AIService.shared
    @EnvironmentObject private var account: AccountSession

    let kind: String
    let sourceText: String
    let translation: String?
    let bundledNote: String?
    let onSpeak: (String, String) -> Void

    @State private var entry: AILessonEntry?

    private var cacheKey: String { AIService.cacheKey(kind: kind, text: sourceText) }
    private var isLoading: Bool { service.loadingKey == cacheKey }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Source Quote Card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Badge(kind == "word" ? "单词精讲" : "本句 AI 精讲", color: Brand.violet)
                    if let entry {
                        Badge(entry.source == "bundled" ? "随课离线" : entry.model, color: Brand.cyan)
                    }
                    Spacer()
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

            // AI Result / Loading / Error
            if isLoading {
                VStack(spacing: 12) {
                    ProgressView().tint(Brand.violet)
                    Text("正在生成口语精讲与连读拆解…")
                        .font(.system(size: 13))
                        .foregroundStyle(Brand.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 140)
                .contentSurface(padding: 18, radius: 18)
            } else if let entry {
                VStack(alignment: .leading, spacing: 12) {
                    Text(entry.content)
                        .font(.system(size: 15))
                        .foregroundStyle(Brand.ink)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Divider().overlay(Brand.line)
                    HStack {
                        Text(entry.source == "bundled" ? "来自随课预置精讲（离线可用）" : "已缓存至本机，离线可随时回看")
                            .font(.system(size: 11))
                            .foregroundStyle(Brand.muted)
                        Spacer()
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
                        Image(systemName: "sparkles.slash")
                            .foregroundStyle(Brand.amber)
                        Text("暂未获取到在线精讲")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Brand.ink)
                    }
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Brand.muted)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("重试在线精讲") {
                        Task { await load(force: true) }
                    }
                    .buttonStyle(SecondaryButtonStyle())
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
