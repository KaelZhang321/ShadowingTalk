import Foundation
import NaturalLanguage
import os
#if os(macOS)
import CoreServices
#endif

// MARK: - macOS 系统词典（Dictionary Services）与词形/词性分析
//
// 迁移自本机 snapper（KaelTalk）`VocabularyLookup.swift` 的 DCS 调用与 NLTagger 词形逻辑，
// 统一收口到这里供词卡、词根引擎与单测复用。全部本机完成，不联网、不调用 AI。

public enum SystemDictionary {
    private static let definitionCache = OSAllocatedUnfairLock(initialState: [String: String]())

    /// 返回 macOS 内置词典（如牛津英汉双解）的原始释义文本；未收录时返回 nil。
    public static func definition(for rawTerm: String) -> String? {
        #if os(macOS)
        let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty, term.count <= 64 else { return nil }
        if let cached = definitionCache.withLock({ $0[term] }) {
            return cached.isEmpty ? nil : cached
        }
        let range = CFRange(location: 0, length: (term as NSString).length)
        let resolved: String
        if let value = DCSCopyTextDefinition(nil, term as CFString, range)?.takeRetainedValue() {
            resolved = (value as String).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            resolved = ""
        }
        definitionCache.withLock { cache in
            if cache.count >= 512 { cache.removeAll(keepingCapacity: true) }
            cache[term] = resolved
        }
        return resolved.isEmpty ? nil : resolved
        #else
        return nil
        #endif
    }

    public static func hasDefinition(_ term: String) -> Bool {
        definition(for: term) != nil
    }

    /// 解析后的结构化词典条目（音标、词性分段、义项、双语例句）。
    public static func formattedEntry(for rawTerm: String) -> FormattedDictionaryEntry? {
        let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let raw = definition(for: term) ?? definition(for: lemma(of: term)) else { return nil }
        return DictionaryDefinitionFormatter.parse(raw)
    }

    /// NLTagger 词形还原，失败时回退到保守规则（与 snapper 一致，避免把不规则变化猜错）。
    public static func lemma(of rawTerm: String) -> String {
        let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty else { return term }
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = term
        tagger.setLanguage(.english, range: term.startIndex..<term.endIndex)
        if let lemma = tagger.tag(at: term.startIndex, unit: .word, scheme: .lemma).0?.rawValue.lowercased(),
           !lemma.isEmpty {
            return lemma
        }
        if term.count > 4, term.hasSuffix("ies") {
            return String(term.dropLast(3)) + "y"
        }
        if term.count > 4, term.hasSuffix("es"),
           term.hasSuffix("ses") || term.hasSuffix("xes") || term.hasSuffix("zes") ||
           term.hasSuffix("ches") || term.hasSuffix("shes") {
            return String(term.dropLast(2))
        }
        if term.count > 3, term.hasSuffix("s"), !term.hasSuffix("ss") {
            return String(term.dropLast())
        }
        return term
    }

    public static func lexicalClass(of term: String) -> String {
        guard !term.isEmpty else { return "" }
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = term
        switch tagger.tag(at: term.startIndex, unit: .word, scheme: .lexicalClass).0 {
        case .noun: return "noun"
        case .verb: return "verb"
        case .adjective: return "adjective"
        case .adverb: return "adverb"
        case .preposition: return "preposition"
        case .determiner: return "determiner"
        case .pronoun: return "pronoun"
        case .conjunction: return "conjunction"
        default: return term.contains(" ") ? "expression" : "word"
        }
    }

    static func containsHanScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }
}

// MARK: - 扩展内置词条（迁移自 snapper IPALexicon / miniGlossary）
//
// 只收录 snapper 中已人工核对的音标与中文释义；未覆盖的词不伪造音标或释义，
// 继续交给 Anki 词库、macOS 系统词典、在线翻译与 AI 分析。

public enum SupplementalLexicon {
    private static let ipaEntries: [String: String] = [
        "hesitate": "ˈhezɪteɪt", "yesterday": "ˈjestərdeɪ", "prioritize": "praɪˈɔːrətaɪz",
        "schedule": "ˈskedʒuːl", "project": "ˈprɑːdʒekt", "reservation": "ˌrezərˈveɪʃən",
        "available": "əˈveɪləbəl", "comfortable": "ˈkʌmftərbəl", "vocabulary": "voʊˈkæbjəleri",
        "pronunciation": "prəˌnʌnsiˈeɪʃən", "communicate": "kəˈmjuːnɪkeɪt", "development": "dɪˈveləpmənt",
        "experience": "ɪkˈspɪriəns", "interview": "ˈɪntərvjuː", "strength": "streŋθ",
        "opportunity": "ˌɑːpərˈtuːnəti", "recommend": "ˌrekəˈmend", "convenient": "kənˈviːniənt",
        "appointment": "əˈpɔɪntmənt", "passport": "ˈpæspɔːrt", "payment": "ˈpeɪmənt",
        "receipt": "rɪˈsiːt", "departure": "dɪˈpɑːrtʃər", "destination": "ˌdestɪˈneɪʃən",
        "insurance": "ɪnˈʃʊrəns", "luggage": "ˈlʌɡɪdʒ", "colleague": "ˈkɑːliːɡ",
        "deadline": "ˈdedlaɪn", "feedback": "ˈfiːdbæk", "improve": "ɪmˈpruːv",
        "clarify": "ˈklærəfaɪ", "emphasize": "ˈemfəsaɪz", "negotiate": "nɪˈɡoʊʃieɪt",
        "budget": "ˈbʌdʒɪt", "rental": "ˈrentəl", "aisle": "aɪl", "vegetarian": "ˌvedʒəˈteriən"
    ]

    private static let glossaryEntries: [String: (pos: String, zh: String)] = [
        "went": ("verb", "go 的过去式，表示“去了”"),
        "usually": ("adverb", "通常、一般"),
        "prioritize": ("verb", "按优先级排序、优先处理"),
        "consistent": ("adjective", "持之以恒的、一致的"),
        "blocker": ("noun", "阻碍进展的问题、卡点"),
        "wrap up": ("phrasal verb", "收尾、完成"),
        "trade-off": ("noun", "权衡、取舍"),
        "unwind": ("verb", "放松、舒缓压力"),
        "reservation": ("noun", "预订、预约"),
        "vibrant": ("adjective", "充满活力的"),
        "hesitate": ("verb", "犹豫、迟疑"),
        "latte": ("noun", "拿铁咖啡"),
        "oat milk": ("noun", "燕麦奶"),
        "medium": ("adjective", "中等的；饮品中指中杯"),
        "iced": ("adjective", "冰的、加冰的"),
        "recommend": ("verb", "推荐、建议"),
        "available": ("adjective", "可用的；有空的；可获得的"),
        "appointment": ("noun", "预约、约定"),
        "deadline": ("noun", "截止日期、最后期限"),
        "clarify": ("verb", "澄清、说明清楚"),
        "affordable": ("adjective", "价格合理的、负担得起的"),
        "convenient": ("adjective", "方便的、便利的")
    ]

    public static func ipa(for rawTerm: String) -> String? {
        let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ipaEntries[term] ?? ipaEntries[SystemDictionary.lemma(of: term)]
    }

    public static func gloss(for rawTerm: String) -> (pos: String, zh: String)? {
        let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return glossaryEntries[term] ?? glossaryEntries[SystemDictionary.lemma(of: term)]
    }

    public static var glossaryCount: Int { glossaryEntries.count }
    public static var ipaCount: Int { ipaEntries.count }
}
