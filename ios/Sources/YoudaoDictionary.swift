import Foundation

// MARK: - 有道词典公开 JSON API（查词详解：双语释义 + 音标 + 短语搭配 + 双语例句 + 同根词）

public struct YoudaoWordDetail: Codable, Sendable, Equatable {
    public struct Sense: Codable, Sendable, Equatable, Hashable {
        public var pos: String
        public var text: String
        public var source: String

        public init(pos: String = "", text: String, source: String = "有道") {
            self.pos = pos
            self.text = text
            self.source = source
        }
    }

    public struct Collocation: Codable, Sendable, Equatable, Hashable {
        public var phrase: String
        public var translation: String
        public var source: String

        public init(phrase: String, translation: String = "", source: String = "有道") {
            self.phrase = phrase
            self.translation = translation
            self.source = source
        }
    }

    public struct Example: Codable, Sendable, Equatable, Hashable {
        public var en: String
        public var zh: String
        public var source: String

        public init(en: String, zh: String = "", source: String = "有道") {
            self.en = en
            self.zh = zh
            self.source = source
        }
    }

    public struct Cognate: Codable, Sendable, Equatable, Hashable {
        public var pos: String
        public var word: String
        public var translation: String
        public var source: String

        public init(pos: String = "", word: String, translation: String = "", source: String = "有道") {
            self.pos = pos
            self.word = word
            self.translation = translation
            self.source = source
        }
    }

    public struct WordForm: Codable, Sendable, Equatable, Hashable {
        public var name: String
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    public struct SynonymGroup: Codable, Sendable, Equatable, Hashable {
        public var pos: String
        public var words: [String]
        public var translation: String

        public init(pos: String = "", words: [String], translation: String = "") {
            self.pos = pos
            self.words = words
            self.translation = translation
        }
    }

    public struct Etymology: Codable, Sendable, Equatable, Hashable {
        public var source: String
        public var text: String

        public init(source: String = "", text: String) {
            self.source = source
            self.text = text
        }
    }

    public var word: String
    public var phoneticUS: String?
    public var phoneticUK: String?
    public var primaryTranslationZH: String?
    public var definitions: [Sense]
    public var englishDefinitions: [Sense]
    public var collocations: [Collocation]
    public var examples: [Example]
    public var synonyms: [SynonymGroup]
    public var cognates: [Cognate]
    public var wordForms: [WordForm]
    public var etymologies: [Etymology]
    public var activeSources: [String]
    public var fetchedAt: Date

    public init(word: String,
                phoneticUS: String? = nil,
                phoneticUK: String? = nil,
                primaryTranslationZH: String? = nil,
                definitions: [Sense] = [],
                englishDefinitions: [Sense] = [],
                collocations: [Collocation] = [],
                examples: [Example] = [],
                synonyms: [SynonymGroup] = [],
                cognates: [Cognate] = [],
                wordForms: [WordForm] = [],
                etymologies: [Etymology] = [],
                activeSources: [String] = ["有道"],
                fetchedAt: Date = Date()) {
        self.word = word
        self.phoneticUS = phoneticUS
        self.phoneticUK = phoneticUK
        self.primaryTranslationZH = primaryTranslationZH
        self.definitions = definitions
        self.englishDefinitions = englishDefinitions
        self.collocations = collocations
        self.examples = examples
        self.synonyms = synonyms
        self.cognates = cognates
        self.wordForms = wordForms
        self.etymologies = etymologies
        self.activeSources = activeSources
        self.fetchedAt = fetchedAt
    }

    public var isEmpty: Bool {
        (primaryTranslationZH ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && definitions.isEmpty && englishDefinitions.isEmpty && collocations.isEmpty && examples.isEmpty
            && synonyms.isEmpty && cognates.isEmpty && wordForms.isEmpty && etymologies.isEmpty
    }
}

public enum YoudaoJSONParser {
    public static let endpoint = "https://dict.youdao.com/jsonapi"

    public static func requestURL(for word: String) -> URL? {
        var components = URLComponents(string: endpoint)
        components?.queryItems = [URLQueryItem(name: "q", value: word)]
        return components?.url
    }

    /// 解析 `https://dict.youdao.com/jsonapi?q=word` 响应。
    /// 结构与参考翻译软件一致：`ec` 释义与音标、`phrs` 短语搭配、`blng_sents_part` 双语例句、`rel_word` 同根词。
    public static func parseEnglish(_ data: Data, word: String) -> YoudaoWordDetail? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let normalizedWord = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var phoneticUS: String?
        var phoneticUK: String?
        var primaryZH: String?
        var definitions: [YoudaoWordDetail.Sense] = []
        var englishDefinitions: [YoudaoWordDetail.Sense] = []
        var collocations: [YoudaoWordDetail.Collocation] = []
        var examples: [YoudaoWordDetail.Example] = []
        var synonyms: [YoudaoWordDetail.SynonymGroup] = []
        var cognates: [YoudaoWordDetail.Cognate] = []
        var wordForms: [YoudaoWordDetail.WordForm] = []
        var etymologies: [YoudaoWordDetail.Etymology] = []
        var seenDefinitionTexts = Set<String>()
        var seenExampleTexts = Set<String>()

        if let ec = root["ec"] as? [String: Any],
           let words = ec["word"] as? [[String: Any]],
           let first = words.first {
            let us = (first["usphone"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let uk = (first["ukphone"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !us.isEmpty { phoneticUS = us }
            if !uk.isEmpty { phoneticUK = uk }
            if let wfs = first["wfs"] as? [[String: Any]] {
                for item in wfs {
                    guard let wf = item["wf"] as? [String: Any],
                          let name = (wf["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          let value = (wf["value"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !name.isEmpty, !value.isEmpty else { continue }
                    if !wordForms.contains(where: { $0.name == name && $0.value == value }) {
                        wordForms.append(YoudaoWordDetail.WordForm(name: name, value: value))
                    }
                }
            }
            if let trs = first["trs"] as? [[String: Any]] {
                for tr in trs {
                    guard let inner = tr["tr"] as? [[String: Any]],
                          let l = inner.first?["l"] as? [String: Any] else { continue }
                    var pos = ((l["pos"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let iArr = l["i"] as? [String], let rawText = iArr.first else { continue }
                    let cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleaned.isEmpty else { continue }
                    var body = cleaned
                    if pos.isEmpty, let split = splitLeadingPOS(cleaned) {
                        pos = split.pos
                        body = split.body
                    }
                    let parts = splitSenses(body)
                    for part in parts {
                        let key = part.lowercased()
                        guard !seenDefinitionTexts.contains(key) else { continue }
                        seenDefinitionTexts.insert(key)
                        if primaryZH == nil { primaryZH = part }
                        definitions.append(YoudaoWordDetail.Sense(pos: pos, text: part, source: "有道"))
                    }
                }
            }
        }

        // 英英释义（WordNet）：真实响应里 ee.word 为单个对象，也兼容数组形式
        if let ee = root["ee"] as? [String: Any] {
            let wordObjects: [[String: Any]]
            if let list = ee["word"] as? [[String: Any]] {
                wordObjects = list
            } else if let single = ee["word"] as? [String: Any] {
                wordObjects = [single]
            } else {
                wordObjects = []
            }
            for wordObj in wordObjects {
                guard let trs = wordObj["trs"] as? [[String: Any]] else { continue }
                for group in trs {
                    let pos = ((group["pos"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let tr = group["tr"] as? [[String: Any]] else { continue }
                    for item in tr {
                        guard let l = item["l"] as? [String: Any],
                              let text = (l["i"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !text.isEmpty else { continue }
                        if !englishDefinitions.contains(where: { $0.pos == pos && $0.text == text }) {
                            englishDefinitions.append(YoudaoWordDetail.Sense(pos: pos, text: text, source: "WordNet"))
                        }
                    }
                }
            }
        }

        if let phrs = root["phrs"] as? [String: Any],
           let list = phrs["phrs"] as? [[String: Any]] {
            for item in list.prefix(8) {
                guard let phr = item["phr"] as? [String: Any],
                      let head = (phr["headword"] as? [String: Any])?["l"] as? [String: Any],
                      let phrase = head["i"] as? String else { continue }
                let cleanedPhrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanedPhrase.isEmpty else { continue }
                var translation = ""
                if let trs = phr["trs"] as? [[String: Any]],
                   let tr = trs.first?["tr"] as? [String: Any],
                   let l = tr["l"] as? [String: Any],
                   let i = l["i"] as? String {
                    translation = i.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                collocations.append(YoudaoWordDetail.Collocation(phrase: cleanedPhrase, translation: translation, source: "有道"))
            }
        }

        if let blng = root["blng_sents_part"] as? [String: Any],
           let pairs = blng["sentence-pair"] as? [[String: Any]] {
            for pair in pairs {
                let en = ((pair["sentence"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let zh = ((pair["sentence-translation"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !en.isEmpty, !seenExampleTexts.contains(en) else { continue }
                seenExampleTexts.insert(en)
                examples.append(YoudaoWordDetail.Example(en: stripHTML(en), zh: stripHTML(zh), source: "有道"))
                if examples.count >= 4 { break }
            }
        }

        // 权威词典 / 真题例句（柯林斯、牛津、CET 等）
        if let expand = root["expand_ec"] as? [String: Any],
           let words = expand["word"] as? [[String: Any]] {
            outer: for wordObj in words {
                guard let transList = wordObj["transList"] as? [[String: Any]] else { continue }
                for trans in transList {
                    guard let content = trans["content"] as? [String: Any],
                          let sents = content["sents"] as? [[String: Any]] else { continue }
                    for sent in sents {
                        let en = stripHTML(((sent["sentOrig"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                        let zh = stripHTML(((sent["sentTrans"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
                        guard !en.isEmpty, !seenExampleTexts.contains(en) else { continue }
                        seenExampleTexts.insert(en)
                        let source = ((sent["source"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        examples.append(YoudaoWordDetail.Example(en: en, zh: zh, source: source.isEmpty ? "有道" : source))
                        if examples.count >= 10 { break outer }
                    }
                }
            }
        }

        // 近义词
        if let syno = root["syno"] as? [String: Any],
           let list = syno["synos"] as? [[String: Any]] {
            for item in list {
                guard let group = item["syno"] as? [String: Any],
                      let ws = group["ws"] as? [[String: Any]] else { continue }
                let words = ws.compactMap { ($0["w"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard !words.isEmpty else { continue }
                let pos = ((group["pos"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let tran = ((group["tran"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                synonyms.append(YoudaoWordDetail.SynonymGroup(pos: pos, words: words, translation: tran))
            }
        }

        // 词源
        if let etym = root["etym"] as? [String: Any],
           let etyms = etym["etyms"] as? [String: Any],
           let zh = etyms["zh"] as? [[String: Any]] {
            for item in zh {
                let value = ((item["value"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let desc = ((item["desc"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let source = ((item["source"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let text = [value, desc].filter { !$0.isEmpty }.joined(separator: "\n")
                guard !text.isEmpty, !etymologies.contains(where: { $0.text == text }) else { continue }
                etymologies.append(YoudaoWordDetail.Etymology(source: source, text: text))
                if etymologies.count >= 4 { break }
            }
        }

        if let relWord = root["rel_word"] as? [String: Any],
           let rels = relWord["rels"] as? [[String: Any]] {
            for item in rels {
                guard let rel = item["rel"] as? [String: Any],
                      let pos = rel["pos"] as? String,
                      let words = rel["words"] as? [[String: Any]] else { continue }
                for entry in words {
                    let wordValue = ((entry["word"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let translation = ((entry["tran"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !wordValue.isEmpty else { continue }
                    cognates.append(YoudaoWordDetail.Cognate(pos: pos.trimmingCharacters(in: .whitespacesAndNewlines),
                                                             word: wordValue, translation: translation, source: "有道"))
                    if cognates.count >= 12 { break }
                }
                if cognates.count >= 12 { break }
            }
        }

        let detail = YoudaoWordDetail(
            word: normalizedWord.isEmpty ? word : normalizedWord,
            phoneticUS: phoneticUS,
            phoneticUK: phoneticUK,
            primaryTranslationZH: primaryZH,
            definitions: definitions,
            englishDefinitions: englishDefinitions,
            collocations: collocations,
            examples: examples,
            synonyms: synonyms,
            cognates: cognates,
            wordForms: wordForms,
            etymologies: etymologies,
            activeSources: ["有道"]
        )
        return detail.isEmpty ? nil : detail
    }

    /// 从词典释义开头拆出词性（如 "n. （尤指学校）教育；…"），支持 "vt. & vi." 形式。
    static func splitLeadingPOS(_ text: String) -> (pos: String, body: String)? {
        let pattern = #"^([a-zA-Z]{1,5}\.(?:\s*&\s*[a-zA-Z]{1,5}\.)*)\s*"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else {
            return nil
        }
        let ns = text as NSString
        let pos = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        let body = ns.substring(from: match.range.location + match.range.length)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pos.isEmpty, !body.isEmpty else { return nil }
        return (pos, body)
    }

    /// 将一条含多个义项的释义按分号拆成多行；括号内的分号不拆。
    static func splitSenses(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var parenDepth = 0
        for ch in text {
            if ch == "（" || ch == "(" { parenDepth += 1 }
            if ch == "）" || ch == ")" { parenDepth = max(0, parenDepth - 1) }
            if (ch == "；" || ch == ";") && parenDepth == 0 {
                let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty { parts.append(piece) }
                current = ""
            } else {
                current.append(ch)
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(tail) }
        return parts.isEmpty ? [text.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty } : parts
    }

    static func stripHTML(_ text: String) -> String {
        guard text.contains("<") else { return text }
        let stripped = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return stripped
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 有道词典查词客户端（带内存缓存；查询失败时返回 nil，由调用方保留本地词典结果）。
public actor YoudaoDictionaryClient {
    public static let shared = YoudaoDictionaryClient()

    private var cache: [String: YoudaoWordDetail] = [:]
    private var order: [String] = []
    private let maxCacheEntries = 200
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
            "Accept": "application/json"
        ]
        session = URLSession(configuration: config)
    }

    public func cached(word: String) -> YoudaoWordDetail? {
        cache[Self.normalize(word)]
    }

    public func lookupEnglish(word: String) async -> YoudaoWordDetail? {
        let key = Self.normalize(word)
        guard !key.isEmpty else { return nil }
        if let hit = cache[key] { return hit }
        guard let url = YoudaoJSONParser.requestURL(for: key) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            guard let detail = YoudaoJSONParser.parseEnglish(data, word: key), !detail.isEmpty else { return nil }
            if cache.count >= maxCacheEntries, let oldest = order.first {
                cache.removeValue(forKey: oldest)
                order.removeFirst()
            }
            cache[key] = detail
            order.append(key)
            return detail
        } catch {
            return nil
        }
    }

    private static func normalize(_ word: String) -> String {
        word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
