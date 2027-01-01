import Foundation

// MARK: - 统一查词聚合（Anki 内置词库 + macOS 系统词典 + Google/DeepL + AI 分析）
//
// 编排思路迁移自本机 snapper（KaelTalk）`VocabularyLookupService`：
// 先给本机即时结果（Anki → 扩展词库 → 系统词典 → 词根引擎），在线翻译与 AI 分析按需补充，
// 任何一步不可用都保留已有结果，绝不让词卡空白。

public enum WordMeaningSource: String, Equatable, Sendable {
    case anki
    case supplemental
    case systemDictionary
    case google
    case deepl
    case ai
    case unavailable

    public var displayName: String {
        switch self {
        case .anki: return "Anki 内置词库"
        case .supplemental: return "扩展内置词库"
        case .systemDictionary: return "macOS 系统词典"
        case .google: return "Google 翻译"
        case .deepl: return "DeepL 翻译"
        case .ai: return "AI 分析"
        case .unavailable: return "待补充释义"
        }
    }
}

public enum OnlineTranslationProvider: String, CaseIterable, Codable, Sendable {
    case off
    case google
    case deepl

    public var displayName: String {
        switch self {
        case .off: return "关闭在线翻译"
        case .google: return "Google（免 Key）"
        case .deepl: return "DeepL（需 API Key）"
        }
    }

    public var meaningSource: WordMeaningSource {
        self == .deepl ? .deepl : .google
    }
}

public struct OnlineTranslation: Equatable, Sendable {
    public let provider: OnlineTranslationProvider
    public let text: String

    public init(provider: OnlineTranslationProvider, text: String) {
        self.provider = provider
        self.text = text
    }
}

public struct WordInsight {
    public var raw: String
    public var lemma: String
    public var deckInfo: WordInfo
    public var ipa: String
    public var primaryMeaning: String
    public var meaningSource: WordMeaningSource
    public var formatted: FormattedDictionaryEntry?
    public var morphology: WordMorphologyAnalysis?
    public var combinedMorphemes: [MorphemePart]
    public var relatedWords: [RelatedMorphologyWord]
    public var onlineTranslation: OnlineTranslation?

    /// 供「AI 深度解析」附带的词典与词根上下文，让 AI 基于真实词典而不是凭空讲解。
    public func aiContext() -> String {
        var lines: [String] = []
        if let formatted {
            if !formatted.conciseMeaning.isEmpty {
                lines.append("macOS 系统词典核心释义：\(formatted.conciseMeaning)")
            }
            let senses = formatted.senses.prefix(3).map { sense in
                let head = [sense.posSection, sense.badge].compactMap { $0 }.joined(separator: " ")
                return "\(head)：\(sense.coreMeaning)"
            }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if !senses.isEmpty {
                lines.append("系统词典义项：\n" + senses.joined(separator: "\n"))
            }
            if let phonetics = formatted.phonetics, !phonetics.isEmpty {
                lines.append("系统词典音标：\(phonetics)")
            }
        }
        if !combinedMorphemes.isEmpty {
            lines.append("词根词缀拆解：" + combinedMorphemes.map(\.formatted).joined(separator: " + "))
        }
        if let rootLabel = morphology?.rootLabel, !rootLabel.isEmpty {
            lines.append("词根家族：\(rootLabel)")
        }
        if !relatedWords.isEmpty {
            lines.append("同根/关联词：" + relatedWords.prefix(6).map(\.formattedSummary).joined(separator: "；"))
        }
        if let onlineTranslation, !onlineTranslation.text.isEmpty {
            lines.append("\(onlineTranslation.provider.meaningSource.displayName)：\(onlineTranslation.text)")
        }
        if primaryMeaning.isEmpty {
            lines.append("本机词库暂未收录该词中文释义，请结合上面的系统词典与语境补全，不要编造。")
        }
        return lines.joined(separator: "\n")
    }

    /// 合入在线翻译结果：本机已有权威释义时保留本机释义，在线结果单独展示并标注来源。
    public func applying(_ translation: OnlineTranslation) -> WordInsight {
        var copy = self
        copy.onlineTranslation = translation
        if copy.primaryMeaning.isEmpty, !translation.text.isEmpty {
            copy.primaryMeaning = translation.text
            copy.meaningSource = translation.provider.meaningSource
        }
        return copy
    }
}

public enum WordInsightBuilder {
    public static func build(
        deck: Deck,
        raw: String,
        savedVocabulary: [SavedGloss] = []
    ) -> WordInsight {
        let info = WordResolver.resolve(deck, raw)
        let term = info.raw.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : info.raw
        let lemma = info.key ?? SystemDictionary.lemma(of: term)
        let formatted = SystemDictionary.formattedEntry(for: term)
        let morphology = WordMorphologyEngine.analyze(term, lemma: lemma, savedVocabulary: savedVocabulary)

        // 1) 释义优先级：Anki 内置词库 → snapper 扩展词库 → 系统词典中文义项。
        var meaning = info.e?.zh ?? ""
        var source: WordMeaningSource = meaning.isEmpty ? .unavailable : .anki
        if meaning.isEmpty, let gloss = SupplementalLexicon.gloss(for: term) {
            meaning = gloss.zh
            source = .supplemental
        }
        if meaning.isEmpty, let concise = formatted?.conciseMeaning,
           !concise.isEmpty, SystemDictionary.containsHanScript(concise) {
            meaning = concise
            source = .systemDictionary
        }

        // 2) 音标：Anki → snapper 扩展 IPA → 系统词典音标。
        var ipa = info.e?.p ?? ""
        if ipa.isEmpty { ipa = SupplementalLexicon.ipa(for: term) ?? "" }
        if ipa.isEmpty { ipa = formatted?.phonetics ?? "" }

        // 3) 词根：snapper 词根族引擎优先，Anki 词条自带拆解兜底（避免重复展示两套）。
        var morphemes = morphology?.parts ?? []
        if morphemes.isEmpty, let roots = info.e?.r, !roots.isEmpty {
            morphemes = roots.map { part in
                let kind: MorphemeKind
                if part.kind.contains("前") || (part.part.hasSuffix("-") && !part.part.hasPrefix("-")) {
                    kind = .prefix
                } else if part.gloss.contains("后缀") || part.part.hasPrefix("-") {
                    kind = .suffix
                } else {
                    kind = .root
                }
                return MorphemePart(kind: kind, text: part.part, meaning: part.gloss)
            }
        }

        // 4) 关联词：词根族同根词 + Anki 同根/形近词，去重后最多 8 个。
        var related = morphology?.relatedWords ?? []
        var seen = Set(related.map(\.word))
        seen.insert(term)
        seen.insert(lemma)
        if let sameRoot = info.e?.s {
            for word in sameRoot {
                let key = deck.idx[word] ?? word
                guard !seen.contains(word), !seen.contains(key) else { continue }
                seen.insert(word)
                let zh = deck.words[key].map { WordResolver.zhShort($0) } ?? ""
                related.append(RelatedMorphologyWord(word: word, meaning: zh, breakdown: "Anki 同根/形近"))
                if related.count >= 8 { break }
            }
        }

        return WordInsight(
            raw: term,
            lemma: lemma,
            deckInfo: info,
            ipa: ipa,
            primaryMeaning: meaning,
            meaningSource: source,
            formatted: formatted,
            morphology: morphology,
            combinedMorphemes: morphemes,
            relatedWords: Array(related.prefix(8)),
            onlineTranslation: nil
        )
    }
}

// MARK: - DeepL / Google 在线翻译（请求构建与响应解析保持纯函数，便于无网络单测）

public enum DeepLTranslator {
    /// DeepL 免费版 Key 以 `:fx` 结尾；免费与付费端点不能混用。
    public static func endpoint(forAPIKey key: String) -> String {
        key.hasSuffix(":fx") ? "https://api-free.deepl.com/v2/translate" : "https://api.deepl.com/v2/translate"
    }

    public static func makeRequest(text: String, apiKey: String, sourceLang: String = "EN", targetLang: String = "ZH") throws -> URLRequest {
        guard let url = URL(string: endpoint(forAPIKey: apiKey)) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var components = URLComponents()
        var items = [
            URLQueryItem(name: "auth_key", value: apiKey),
            URLQueryItem(name: "text", value: text),
            URLQueryItem(name: "target_lang", value: targetLang)
        ]
        if !sourceLang.isEmpty { items.insert(URLQueryItem(name: "source_lang", value: sourceLang), at: 2) }
        components.queryItems = items
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        return request
    }

    public static func parse(_ data: Data) throws -> String {
        struct Response: Decodable {
            struct Translation: Decodable { let text: String }
            let translations: [Translation]?
            let message: String?
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        if let text = decoded.translations?.first?.text.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return text
        }
        throw NSError(domain: "ShadowingTalk.DeepL", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: decoded.message ?? "DeepL 未返回译文"])
    }
}

public extension LanguagePair {
    /// Google 使用 "zh-CN" / "en"；DeepL 使用 "ZH" / "EN-US"（或 "EN"）。
    var googleSource: String { source.hasPrefix("zh") ? "zh-CN" : "en" }
    var googleTarget: String { target.hasPrefix("zh") ? "zh-CN" : "en" }
    var deepLSource: String { source.hasPrefix("zh") ? "ZH" : "EN" }
    var deepLTarget: String { target.hasPrefix("zh") ? "ZH" : "EN-US" }
}

public enum GoogleTranslator {
    public static func makeRequest(text: String, sourceLanguage: String = "en", targetLanguage: String = "zh-CN") throws -> URLRequest {
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: sourceLanguage),
            URLQueryItem(name: "tl", value: targetLanguage),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        return URLRequest(url: url, timeoutInterval: 15)
    }

    /// 返回形如 `[[["译文","原文",null,null,10],...],null,"en",...]` 的嵌套数组，逐段拼接第一句译文。
    public static func parse(_ data: Data) throws -> String {
        let root = try JSONSerialization.jsonObject(with: data)
        guard let outer = root as? [Any], let segments = outer.first as? [Any] else {
            throw NSError(domain: "ShadowingTalk.Google", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Google 翻译响应格式异常"])
        }
        let text = segments.compactMap { item -> String? in
            guard let pair = item as? [Any], let translated = pair.first as? String else { return nil }
            return translated
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw NSError(domain: "ShadowingTalk.Google", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Google 未返回译文"])
        }
        return text
    }
}
