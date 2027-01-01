import Foundation

/// 句子分析：重点词汇提取与轻量语法/结构/语气提示（纯本地规则，不依赖 AI 或网络）。
public struct SentenceKeyword: Sendable, Equatable, Identifiable, Codable {
    public var id: String { word }
    public var word: String
    public var meaning: String?

    public init(word: String, meaning: String? = nil) {
        self.word = word
        self.meaning = meaning
    }
}

public struct SentenceStructureNote: Sendable, Equatable, Identifiable, Codable {
    public var id: String { title }
    public var title: String
    public var detail: String

    public init(title: String, detail: String) {
        self.title = title
        self.detail = detail
    }
}

public struct SentenceAnalysis: Sendable, Equatable, Codable {
    public var keywords: [SentenceKeyword]
    public var structures: [SentenceStructureNote]
    public var tone: String
    public var wordCount: Int
    public var clauseHint: String

    public init(keywords: [SentenceKeyword] = [], structures: [SentenceStructureNote] = [],
                tone: String = "", wordCount: Int = 0, clauseHint: String = "") {
        self.keywords = keywords
        self.structures = structures
        self.tone = tone
        self.wordCount = wordCount
        self.clauseHint = clauseHint
    }
}

public enum SentenceAnalyzer {
    private static let stopwords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "if", "of", "to", "in", "on", "at", "for", "with",
        "from", "by", "as", "is", "are", "was", "were", "be", "been", "being", "am", "do", "does",
        "did", "have", "has", "had", "will", "would", "shall", "should", "can", "could", "may",
        "might", "must", "this", "that", "these", "those", "it", "its", "he", "she", "they", "them",
        "his", "her", "their", "our", "your", "my", "we", "you", "i", "me", "us", "him", "who",
        "whom", "whose", "which", "what", "when", "where", "why", "how", "there", "here", "not",
        "no", "nor", "so", "than", "then", "too", "very", "just", "also", "into", "over", "under",
        "about", "after", "before", "between", "through", "during", "without", "within", "while",
        "because", "although", "though", "since", "until", "unless", "whether", "some", "any",
        "all", "each", "every", "both", "few", "many", "much", "more", "most", "other", "such",
        "only", "own", "same", "up", "down", "out", "off", "again", "once", "ever", "never"
    ]

    private static let passiveAuxiliaries: Set<String> = ["is", "are", "was", "were", "be", "been", "being"]
    private static let irregularParticiples: Set<String> = [
        "done", "made", "given", "taken", "seen", "known", "written", "spoken", "broken", "built",
        "sent", "found", "held", "kept", "left", "told", "brought", "bought", "caught", "taught",
        "thought", "paid", "said", "read", "put", "cut", "set", "run", "won", "shown", "grown"
    ]

    public static func analyze(sentence: String, meaningLookup: (String) -> String? = { _ in nil }) -> SentenceAnalysis {
        let trimmed = sentence.trimmed
        guard !trimmed.isEmpty else {
            return SentenceAnalysis()
        }
        let lower = trimmed.lowercased()
        let words = tokenize(trimmed)
        let wordCount = words.count

        // Keywords: keep content words in appearance order, dedupe, then rank by length.
        var seen = Set<String>()
        var candidates: [String] = []
        for token in words {
            let lowerToken = token.lowercased()
            guard lowerToken.count >= 4,
                  !stopwords.contains(lowerToken),
                  !seen.contains(lowerToken),
                  lowerToken.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" }) else { continue }
            seen.insert(lowerToken)
            candidates.append(lowerToken)
        }
        let ranked = candidates.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return (lower.range(of: lhs)?.lowerBound ?? lower.startIndex) < (lower.range(of: rhs)?.lowerBound ?? lower.startIndex)
        }
        let keywordWords = Array(ranked.prefix(6))
        let keywords = keywordWords.map { word in
            SentenceKeyword(word: word, meaning: meaningLookup(word))
        }

        var structures: [SentenceStructureNote] = []

        // Sentence type
        if trimmed.hasSuffix("?") {
            structures.append(SentenceStructureNote(title: "句式", detail: "疑问句：句末问号；注意助动词/疑问词的位置与语序。"))
        } else if trimmed.hasSuffix("!") {
            structures.append(SentenceStructureNote(title: "句式", detail: "感叹/祈使句：句末感叹号；关注语气强弱与动词形式。"))
        } else {
            structures.append(SentenceStructureNote(title: "句式", detail: "陈述句：主语 + 谓语 +（宾语/表语/状语）的常规语序。"))
        }

        let hasIf = containsWord("if", in: lower)
        let hasConditionalPerfect = hasIf && (lower.contains("would have") || lower.contains("could have") || lower.contains("should have"))
        if hasConditionalPerfect {
            structures.append(SentenceStructureNote(title: "虚拟语气（过去）", detail: "if 从句使用 had + 过去分词，主句使用 would/could/should have + 过去分词，表示与过去事实相反的假设。"))
        } else if hasIf {
            structures.append(SentenceStructureNote(title: "条件从句", detail: "if 引导条件状语从句；注意主从句时态搭配（主将从现 / 虚拟语气）。"))
        }

        let subordinators: [(String, String, String)] = [
            ("although|though|even though", "让步状语从句", "although / though / even though 引导让步状语从句，表示“虽然/尽管”，主句不再加 but。"),
            ("because|since|as ", "原因状语从句", "because / since / as 引导原因状语从句，说明主句动作或状态的原因。"),
            ("when|while|after|before|until|once", "时间/伴随从句", "when / while / after / before / until 等引导时间状语从句或伴随结构，注意动作先后关系。"),
            ("which|that|who|whom|whose|where", "从句/修饰结构", "which / that / who 等可能引导定语从句，修饰前面的名词；阅读时先找到先行词。")
        ]
        for (pattern, title, detail) in subordinators {
            if lower.range(of: "\\b(\(pattern))\\b", options: .regularExpression) != nil,
               !structures.contains(where: { $0.title == title }) {
                structures.append(SentenceStructureNote(title: title, detail: detail))
            }
        }

        // Passive voice heuristic: auxiliary followed by -ed or irregular participle.
        if hasPassiveVoice(words: words) {
            structures.append(SentenceStructureNote(title: "被动语态", detail: "be + 过去分词结构，强调动作的承受者；可翻译为“被……”或根据中文习惯转为主动表达。"))
        }

        if lower.range(of: "\\bto\\s+[a-z]{2,}", options: .regularExpression) != nil {
            structures.append(SentenceStructureNote(title: "不定式结构", detail: "to + 动词原形可作主语、宾语、定语或目的状语；注意 to 在句中的功能。"))
        }
        if lower.range(of: "\\b[a-z]{3,}ing\\b", options: .regularExpression) != nil {
            structures.append(SentenceStructureNote(title: "动名词/现在分词", detail: "-ing 形式可能作动名词（作主语/宾语）或现在分词（作定语/状语/进行时）。"))
        }
        if lower.range(of: "\\b(not only|both|either|neither)\\b", options: .regularExpression) != nil {
            structures.append(SentenceStructureNote(title: "并列结构", detail: "both…and / either…or / neither…nor / not only…but also 等并列结构，注意就近一致或对应搭配。"))
        }

        let commaCount = trimmed.filter { $0 == "," }.count
        let clauseHint: String
        if commaCount >= 2 || wordCount >= 22 {
            clauseHint = "复合长句：包含多个逗号分隔成分，建议按连接词与标点先切分意群再整体理解。"
        } else if wordCount >= 10 {
            clauseHint = "中等长度句子：先找主谓宾主干，再看修饰成分。"
        } else {
            clauseHint = "较短句子：结构相对简单，可直接按意群理解。"
        }

        let formalMarkers = ["however", "therefore", "furthermore", "moreover", "regarding", "pursuant", "hereby", "herein", "please find", "kindly"]
        let casualMarkers = ["gonna", "wanna", "gotta", "yeah", "guys", "stuff", "kind of", "sort of", "hey"]
        let tone: String
        if formalMarkers.contains(where: { lower.contains($0) }) {
            tone = "语气偏正式 / 商务或学术：翻译时保持书面、客观的措辞。"
        } else if casualMarkers.contains(where: { lower.contains($0) }) {
            tone = "语气偏口语：翻译时可自然、简洁，不必过度书面化。"
        } else if wordCount >= 25 {
            tone = "书面表达：句子较长，翻译时注意逻辑连接与中文断句。"
        } else {
            tone = "中性表达：适用于日常阅读与交流。"
        }

        return SentenceAnalysis(
            keywords: keywords,
            structures: structures,
            tone: tone,
            wordCount: wordCount,
            clauseHint: clauseHint
        )
    }

    public static func tokenize(_ sentence: String) -> [String] {
        var results: [String] = []
        let pattern = "[A-Za-z]+(?:['’][A-Za-z]+)?"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return results }
        let ns = sentence as NSString
        let matches = regex.matches(in: sentence, range: NSRange(location: 0, length: ns.length))
        for match in matches {
            results.append(ns.substring(with: match.range))
        }
        return results
    }

    private static func containsWord(_ word: String, in lower: String) -> Bool {
        lower.range(of: "\\b\(word)\\b", options: .regularExpression) != nil
    }

    private static func hasPassiveVoice(words: [String]) -> Bool {
        for (index, token) in words.enumerated() {
            let lower = token.lowercased()
            guard passiveAuxiliaries.contains(lower), index + 1 < words.count else { continue }
            let next = words[index + 1].lowercased()
            if next.hasSuffix("ed") || irregularParticiples.contains(next) {
                return true
            }
        }
        return false
    }
}
