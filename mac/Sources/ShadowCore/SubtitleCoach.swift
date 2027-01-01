import Foundation

// MARK: - 字幕连读标注与「精讲三块」（重点单词 / 整句语法 / 连读）纯逻辑模型
// 参考配色图例：绿色加浪线 = 辅音+元音连读；紫色下划线 = 连读变音/同化/闪音；
// 红色尾字母 = 不完全爆破（只做口型不发音）；绿色单词 = 核心重读实词；青绿小字 = 词下中文短释义。

public enum LiaisonMarkKind: String, Equatable {
    case linking       // 辅音 + 元音连读（绿浪线）
    case assimilation  // 连读变音 / 同化 / 闪音 / 缩略（紫线）
    case unreleased    // 不完全爆破 / 失去爆破（红尾字母）
    case weakForm      // 弱读 / h 脱落（浅琥珀小标）

    public var badgeTitle: String {
        switch self {
        case .linking: return "辅音连元音"
        case .assimilation: return "连读变音"
        case .unreleased: return "不完全爆破"
        case .weakForm: return "弱读吞音"
        }
    }

    public var colorHex: UInt32 {
        switch self {
        case .linking: return 0x1F9D55
        case .assimilation: return 0x7C5CBF
        case .unreleased: return 0xE5484D
        case .weakForm: return 0xC98A12
        }
    }
}

public struct LiaisonSpan: Equatable, Identifiable {
    public var kind: LiaisonMarkKind
    public var startWord: Int
    public var endWord: Int
    public var fromText: String
    public var tip: String
    public var howTo: String
    /// 可信度：0.72 仅音系规则；0.95 语音时长紧连确认；0.85 时长弱读确认
    public var confidence: Double = 0.72
    /// 语音证据（词间间隙/时长），无词级时间时为空
    public var evidence: String = ""

    public var id: String { "\(kind.rawValue)-\(startWord)-\(endWord)" }
}

public struct WordLiaisonStyle: Equatable {
    public var wordIndex: Int
    public var cleanWord: String
    public var isKeyWord: Bool
    public var unreleasedSuffixLen: Int
    /// 需标红的不完全爆破字母序号（仅统计单词内字母，跳过标点；如 like → 标红 k 而非哑音 e）
    public var unreleasedLetterIndices: [Int] = []
    public var linkUnderline: Bool
    public var purpleUnderline: Bool
    public var weakUnderline: Bool
    public var chunkUnderline: Bool
    public var gloss: String
    public var tip: String
    /// 与后一词之间存在可确认的明显停顿（仅当词级结束时间 e 存在时可信）
    public var pauseAfter: Bool = false
    /// 与后一词之间的静音间隔 ms（仅当 e 存在时计算）
    public var gapAfterMs: Int? = nil
    /// 该词在音频中的实际时长 ms（仅当 e 存在时计算）
    public var speechDurMs: Int? = nil
    /// 语音证据说明（紧连 / 停顿 / 时长弱读）
    public var audioEvidence: String = ""
}

public struct LiaisonLegendItem: Equatable, Identifiable {
    public var title: String
    public var colorHex: UInt32
    public var sample: String
    public var lineStyle: String // wave / straight / redLetter / greenWord / gloss
    public var detail: String
    public var id: String { title }
}

public struct LiaisonAnalysis: Equatable {
    public var words: [WordLiaisonStyle]
    public var spans: [LiaisonSpan]
    public var legend: [LiaisonLegendItem]
    /// 是否用到了逐词时长证据（Sentence.words 带 e）
    public var audioCalibrated: Bool = false
    /// 检测到的明显停顿边界数（已抑制跨停顿的连读/失爆误标）
    public var pauseCount: Int = 0
    /// 确认紧连的边界数
    public var tightLinkCount: Int = 0
}

public struct KeyWordLesson: Equatable, Identifiable {
    public var token: String      // 原句中的词形（供定位与点词卡）
    public var word: String       // 词库主词形或清洗后词形
    public var wordIdx: Int
    public var phonetic: String
    public var pos: String
    public var meaning: String
    public var glossShort: String
    public var weakForm: String
    public var rootText: String
    public var syllables: String
    public var inflectNote: String
    public var examTag: String
    public var examples: [LessonExample]
    public var inDeck: Bool

    public var id: String { "\(wordIdx)-\(token)" }
}

public struct ChunkLessonItem: Equatable, Identifiable {
    public var text: String
    public var gloss: String
    public var id: String { text }
}

public struct GrammarLesson: Equatable {
    public var translation: String
    public var isFullTranslation: Bool
    public var glossLine: String
    public var chunks: [ChunkLessonItem]
    public var lines: [String]
}

public struct LiaisonLesson: Equatable {
    public var analysis: LiaisonAnalysis
    public var legend: [LiaisonLegendItem]
    public var spans: [LiaisonSpan]
    public var weakNotes: [String]
}

public enum SubtitleCoach {
    private static let stopWords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "if", "or", "of", "to", "in", "on", "at", "for", "with", "by", "from",
        "as", "is", "are", "was", "were", "be", "been", "being", "am", "do", "does", "did", "done", "have", "has", "had",
        "will", "would", "can", "could", "shall", "should", "may", "might", "must", "i", "you", "he", "she", "it", "we",
        "they", "me", "him", "her", "us", "them", "my", "your", "his", "its", "our", "their", "this", "that", "these",
        "those", "what", "who", "whom", "when", "where", "which", "how", "why", "there", "here", "not", "no", "so",
        "than", "then", "very", "just", "also", "too", "about", "into", "over", "up", "out", "off", "down", "s", "t", "re"
    ]


    private static let vowelStartExceptions: Set<String> = ["hour", "hourly", "honest", "honor", "honour", "heir", "heirloom"]
    private static let stopConsonants: Set<Character> = ["p", "b", "t", "d", "k", "g"]

    private static func norm(_ w: String) -> String {
        WordResolver.normWord(w)
    }

    private static func cleanLetters(_ w: String) -> String {
        w.lowercased().filter { $0.isLetter }
    }

    private static func containsFlapT(_ raw: String) -> Bool {
        let arr = Array(cleanLetters(raw))
        guard arr.count >= 3 else { return false }
        var i = 1
        while i < arr.count - 1 {
            if arr[i] == "t" && "aeiou".contains(arr[i - 1]) {
                var next = i + 1
                if next < arr.count - 1 && arr[next] == "t" { next += 1 }
                if next < arr.count && "aeiou".contains(arr[next]) { return true }
            }
            i += 1
        }
        return false
    }

    private static func startsVowelSound(_ raw: String) -> Bool {
        let c = cleanLetters(raw)
        guard let f = c.first else { return false }
        if vowelStartExceptions.contains(c) { return true }
        return "aeiou".contains(f)
    }

    /// 判断词尾是否为辅音音（处理哑 e：take→k、live→v；y/w 结尾视作元音音）
    private static func endsConsonantSound(_ raw: String) -> Character? {
        let c = cleanLetters(raw)
        guard !c.isEmpty else { return nil }
        if c.last == "e" && c.count >= 3 {
            let prev = Array(c)[c.count - 2]
            if !"aeiouwy".contains(prev) { return prev }
            return nil
        }
        guard let last = c.last, !"aeiouwy".contains(last) else { return nil }
        return last
    }

    // MARK: - 基于 CMU 音素词典的连读/同化/失爆音系判断

    private static let vowelPhones: Set<String> = [
        "AA", "AE", "AH", "AO", "AW", "AY", "EH", "ER", "EY", "IH", "IY", "OW", "OY", "UH", "UW"
    ]
    private static let stopPhones: Set<String> = ["P", "B", "T", "D", "K", "G"]
    private static let phoneDisplay: [String: String] = [
        "P": "p", "B": "b", "T": "t", "D": "d", "K": "k", "G": "g",
        "F": "f", "V": "v", "TH": "θ", "DH": "ð", "S": "s", "Z": "z",
        "SH": "ʃ", "ZH": "ʒ", "CH": "tʃ", "JH": "dʒ", "M": "m", "N": "n", "NG": "ŋ",
        "L": "l", "R": "r", "W": "w", "Y": "j", "HH": "h"
    ]

    private static func basePhone(_ phone: String) -> String {
        EnglishPronunciationLexicon.basePhone(phone)
    }

    private static func isVowelPhone(_ phone: String) -> Bool {
        vowelPhones.contains(basePhone(phone))
    }

    private static func startsVowelSound(_ raw: String, phones: [String]?) -> Bool {
        if let first = phones?.first { return isVowelPhone(first) }
        return startsVowelSoundFallback(raw)
    }

    private static func startsYGlideSound(_ raw: String, phones: [String]?) -> Bool {
        if let first = phones?.first { return basePhone(first) == "Y" }
        let c = cleanLetters(raw)
        if c.hasPrefix("y") { return true }
        if c.hasPrefix("eu") || c.hasPrefix("ew") { return true }
        let yGlideWords: Set<String> = [
            "use", "used", "useful", "useless", "user", "users", "using", "usual", "usually", "unusual",
            "union", "unique", "unit", "united", "unite", "unity", "universe", "university", "uniform",
            "utility", "utensil", "utopia", "europe", "european", "euro", "ewe", "ukulele"
        ]
        return yGlideWords.contains(c)
    }

    /// 可跨词连到后词元音的末尾辅音音素；美式 ER 自带卷舌 r，可像 /r/ 一样连读（predator~and）。
    private static func finalLinkingConsonant(_ raw: String, phones: [String]?) -> String? {
        if let last = phones?.last {
            let b = basePhone(last)
            if b == "ER" { return "R" }
            return vowelPhones.contains(b) ? nil : b
        }
        if let c = endsConsonantSoundFallback(raw) { return String(c).uppercased() }
        return nil
    }

    private static func finalStopPhone(phones: [String]?) -> String? {
        guard let last = phones?.last else { return nil }
        let b = basePhone(last)
        return stopPhones.contains(b) ? b : nil
    }

    private static func startsVowelSoundFallback(_ raw: String) -> Bool {
        let c = cleanLetters(raw)
        guard let f = c.first else { return false }
        if vowelStartExceptions.contains(c) { return true }
        if startsYGlideSoundFallback(c) { return false }
        return "aeiou".contains(f)
    }

    private static func startsYGlideSoundFallback(_ c: String) -> Bool {
        if c.hasPrefix("y") || c.hasPrefix("eu") || c.hasPrefix("ew") { return true }
        let words: Set<String> = ["use", "used", "useful", "useless", "user", "using", "usual", "usually",
                                  "union", "unique", "unit", "united", "unite", "unity", "universe", "university",
                                  "utility", "utensil", "europe", "european", "euro", "ewe", "ukulele"]
        return words.contains(c)
    }

    private static func endsConsonantSoundFallback(_ raw: String) -> Character? {
        let c = cleanLetters(raw)
        guard !c.isEmpty else { return nil }
        let vowelEndWords: Set<String> = ["the", "she", "he", "be", "me", "we", "recipe", "simile", "epitome",
                                          "apostrophe", "catastrophe", "finale", "cafe", "resume"]
        if vowelEndWords.contains(c) { return nil }
        if c.hasSuffix("ng") { return "ŋ" }
        if c.hasSuffix("ge") || c.hasSuffix("dge") { return "ʤ" }
        if c.hasSuffix("ght") { return "t" }
        if c.hasSuffix("gh") {
            let fWords: Set<String> = ["laugh", "cough", "rough", "tough", "enough", "laughs", "coughs"]
            return fWords.contains(c) ? "f" : nil
        }
        if c.hasSuffix("mb") { return "m" }
        if c.hasSuffix("h") && ["high", "though", "through", "although", "dough", "weigh", "weighs", "sigh", "thigh", "neighbor"].contains(c) {
            return nil
        }
        if c.last == "e" && c.count >= 3 {
            let prev = Array(c)[c.count - 2]
            if !"aeiouwy".contains(prev) { return prev }
            return nil
        }
        guard let last = c.last, !"aeiouwy".contains(last) else { return nil }
        return last
    }

    /// 词尾需要标红的不完全爆破字母（按单词字母序号，0 起，跳过标点）；如 like → 2（k），and → 2（d）
    private static func unreleasedLetterOrdinal(raw: String, phone: String) -> Int? {
        let letters = Array(cleanLetters(raw))
        guard !letters.isEmpty else { return nil }
        let phone = basePhone(phone)
        let targets: [Character]
        switch phone {
        case "P": targets = ["p"]
        case "B": targets = ["b"]
        case "T": targets = ["t", "d"]
        case "D": targets = ["d"]
        case "K": targets = ["k", "c", "q"]
        case "G": targets = ["g"]
        default: return max(0, letters.count - 1)
        }
        var idx = letters.count - 1
        while idx >= 0 {
            if targets.contains(letters[idx]) { return idx }
            idx -= 1
        }
        return max(0, letters.count - 1)
    }

    private static func defaultUnreleasedOrdinal(raw: String) -> Int {
        max(0, cleanLetters(raw).count - 1)
    }

    private static func containsFlapT(_ raw: String, phones: [String]?) -> Bool {
        if let phones, phoneCount(phones) > 0 {
            let bases = phones.map { basePhone($0) }
            guard bases.count >= 3 else { return false }
            for i in 1..<(bases.count - 1) {
                guard bases[i] == "T", vowelPhones.contains(bases[i - 1]), vowelPhones.contains(bases[i + 1]) else { continue }
                // 美式闪音：T 前后均为元音，且后一元音非重读（CMU 重音 0）
                let next = phones[i + 1]
                if next.contains("0") { return true }
            }
            return false
        }
        return containsFlapTFallback(raw)
    }

    private static func phoneCount(_ phones: [String]) -> Int { phones.count }

    /// 兼容旧拼写判断（仅用于 CMU 未收录的人名/生僻词）
    private static func containsFlapTFallback(_ raw: String) -> Bool {
        let arr = Array(cleanLetters(raw))
        guard arr.count >= 3 else { return false }
        var i = 1
        while i < arr.count - 1 {
            if arr[i] == "t" && "aeiou".contains(arr[i - 1]) {
                var next = i + 1
                if next < arr.count - 1 && arr[next] == "t" { next += 1 }
                if next < arr.count && "aeiou".contains(arr[next]) { return true }
            }
            i += 1
        }
        return false
    }

    public static func shortGloss(deck: Deck, token: String) -> String {
        WordGlossEngine.shortGloss(deck: deck, token: token)
    }

    private static func matchTokens(_ tokens: [String], phrase: String, from start: Int = 0) -> ClosedRange<Int>? {
        let parts = phrase.components(separatedBy: .whitespaces).map { norm($0) }.filter { !$0.isEmpty }
        guard !parts.isEmpty, tokens.count >= parts.count else { return nil }
        let hiBound = tokens.count - parts.count
        if hiBound < 0 { return nil }
        for i in max(0, start)...hiBound {
            if Array(tokens[i..<(i + parts.count)]) == parts {
                return i...(i + parts.count - 1)
            }
        }
        return nil
    }

    public static func legend() -> [LiaisonLegendItem] {
        [
            LiaisonLegendItem(title: "辅音+元音连读", colorHex: 0x1F9D55, sample: "predator and",
                              lineStyle: "wave", detail: "绿浪线：前词尾辅音直接滑向后词首元音，中间不要断开（predator~and）。"),
            LiaisonLegendItem(title: "连读变音/同化", colorHex: 0x7C5CBF, sample: "did you",
                              lineStyle: "straight", detail: "紫线：相邻音碰在一起变成新音（如 did you → didja，want you → wanchu，闪音 t→d）。"),
            LiaisonLegendItem(title: "不完全爆破", colorHex: 0xE5484D, sample: "and（d红）",
                              lineStyle: "redLetter", detail: "红字母：词尾 p/b/t/d/k/g 紧跟另一个辅音时只做口型憋住气、不爆出来（and prey 的 d 只做口型）。"),
            LiaisonLegendItem(title: "核心重读词", colorHex: 0x1B8A3E, sample: "harmony",
                              lineStyle: "greenWord", detail: "绿字：承载句意的核心实词要读重读清；虚词（冠词/介词/助动词）轻读带过。"),
            LiaisonLegendItem(title: "词下中文", colorHex: 0x0E8C8C, sample: "和谐地",
                              lineStyle: "gloss", detail: "词下青绿小字是对应单词的中文短释义，眼睛不用来回扫整行翻译。"),
            LiaisonLegendItem(title: "语音停顿断连", colorHex: 0x64748B, sample: "an ‖ hour",
                              lineStyle: "pause", detail: "灰色竖线：音频中两词之间有明显停顿（约 ≥120ms），跨停顿不连读/不失去爆破；仅在原声带逐词结束时间时自动校准。"),
        ]
    }

    public static func analyze(s: Sentence, deck: Deck) -> LiaisonAnalysis {
        let rawTokens: [String] = s.words.isEmpty
            ? s.text.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            : s.words.map { $0.w }
        let norms = rawTokens.map { norm($0) }
        let sounds: [[String]?] = rawTokens.map { EnglishPronunciationLexicon.phonemes(for: $0) }
        let n = rawTokens.count

        // ===== 语音时长证据：优先使用 ASR / 强制对齐给出的逐词结束时间 e =====
        // 没有 e 的旧语料/云端语料全部回退到纯音系规则，绝不因缺少时间戳而抑制标注。
        let gapAfter: [Int?] = (0..<max(0, n - 1)).map { i in
            guard s.words.count == n, i + 1 < s.words.count else { return nil }
            let cur = s.words[i], nxt = s.words[i + 1]
            guard let e = cur.e, e > cur.t, nxt.t > cur.t else { return nil }
            let rawGap = nxt.t - e
            // 对齐异常（大幅重叠或异常空档）不采信，避免误抑制
            guard rawGap > -400, rawGap <= 4000 else { return nil }
            return max(0, rawGap)
        }
        let wordDur: [Int?] = (0..<n).map { i in
            guard s.words.count == n, i < s.words.count else { return nil }
            let w = s.words[i]
            guard let e = w.e, e > w.t else { return nil }
            let d = e - w.t
            return d > 0 && d <= 8000 ? d : nil
        }
        let tightGapMs = 50
        let pauseGapMs = 120
        let pausedBoundary: Set<Int> = Set((0..<max(0, n - 1)).filter { (gapAfter[$0] ?? 0) >= pauseGapMs })
        let hasAudioTiming = gapAfter.contains { $0 != nil } || wordDur.contains { $0 != nil }

        func boundaryHasPause(_ lo: Int, _ hi: Int) -> Bool {
            guard hi > lo else { return false }
            for k in lo..<hi where pausedBoundary.contains(k) { return true }
            return false
        }

        var linkSet = Set<Int>()
        var purpleSet = Set<Int>()
        var weakSet = Set<Int>()
        var chunkSet = Set<Int>()
        var unreleased: [Int: [Int]] = [:]
        var tips: [Int: [String]] = [:]
        var audioNotes: [Int: [String]] = [:]
        var spans: [LiaisonSpan] = []
        var coveredPair = Set<Int>() // startWord index of pair already given a primary mark

        func addTip(_ lo: Int, _ hi: Int, _ t: String) {
            for i in lo...min(hi, n - 1) where i >= 0 {
                tips[i, default: []].append(t)
            }
        }
        func addAudio(_ lo: Int, _ hi: Int, _ note: String) {
            guard !note.isEmpty else { return }
            for i in lo...min(hi, n - 1) where i >= 0 {
                if audioNotes[i]?.contains(note) == true { continue }
                audioNotes[i, default: []].append(note)
            }
        }
        func pairEvidence(_ i: Int) -> (text: String, confidence: Double) {
            guard i >= 0, i < gapAfter.count, let g = gapAfter[i] else {
                return ("音系规则（无词级时长）", 0.72)
            }
            if g <= tightGapMs { return ("语音紧连：词间间隙 \(g)ms", 0.95) }
            return ("语音间隔 \(g)ms（无停顿）", 0.82)
        }

        // A. 语料自带 changes 标签精确映射到词下标
        for ch in s.changes where n > 0 {
            guard let r = matchTokens(norms, phrase: ch.from) else { continue }
            let fromText = rawTokens[r].joined(separator: " ")
            let hint = ch.hint.isEmpty ? ch.type : ch.hint
            switch ch.type {
            case "连读":
                // 语音证据：词间有明显停顿时，实际没有连读，抑制语料标签
                guard !boundaryHasPause(r.lowerBound, r.upperBound) else { continue }
                let ev = pairEvidence(r.lowerBound)
                for i in r { linkSet.insert(i) }
                if r.count >= 2 { coveredPair.insert(r.lowerBound) }
                addAudio(r.lowerBound, r.upperBound, ev.text)
                spans.append(LiaisonSpan(kind: .linking, startWord: r.lowerBound, endWord: r.upperBound,
                                         fromText: fromText, tip: hint,
                                         howTo: "把「\(rawTokens[r.lowerBound])」词尾辅音不停顿地滑进「\(rawTokens[r.upperBound])」开头元音，像读一个长单词。",
                                         confidence: ev.confidence, evidence: ev.text))
                addTip(r.lowerBound, r.upperBound, "辅音连元音：\(fromText)（\(hint)）")
            case "同化", "连读变音", "闪音", "缩略":
                guard !boundaryHasPause(r.lowerBound, r.upperBound) else { continue }
                let ev = pairEvidence(r.lowerBound)
                for i in r { purpleSet.insert(i) }
                if r.count >= 2 { coveredPair.insert(r.lowerBound) }
                addAudio(r.lowerBound, r.upperBound, ev.text)
                spans.append(LiaisonSpan(kind: .assimilation, startWord: r.lowerBound, endWord: r.upperBound,
                                         fromText: fromText, tip: hint,
                                         howTo: "整块按变音后的声音记，不要按字母逐个拼：\(hint)。",
                                         confidence: ev.confidence, evidence: ev.text))
                addTip(r.lowerBound, r.upperBound, "连读变音：\(hint)")
            case "失去爆破", "不完全爆破":
                let hiIdx = r.lowerBound
                guard !pausedBoundary.contains(hiIdx) else { continue }
                let ev = pairEvidence(hiIdx)
                unreleased[hiIdx] = [defaultUnreleasedOrdinal(raw: rawTokens[hiIdx])]
                if r.count >= 2 { coveredPair.insert(hiIdx) }
                addAudio(hiIdx, min(hiIdx + 1, n - 1), ev.text)
                spans.append(LiaisonSpan(kind: .unreleased, startWord: r.lowerBound, endWord: r.upperBound,
                                         fromText: fromText, tip: hint,
                                         howTo: "前词词尾爆破音只做口型、憋住气流（红色字母不发声），紧接着发后一个词。",
                                         confidence: ev.confidence, evidence: ev.text))
                addTip(hiIdx, hiIdx, "不完全爆破：词尾只做口型不发音")
            default:
                if ch.type.contains("弱读") || ch.type.contains("h") {
                    for i in r { weakSet.insert(i) }
                    if !ch.hint.isEmpty { addTip(r.lowerBound, r.upperBound, "弱读/吞音：\(ch.hint)") }
                }
            }
        }

        // B. 基于 CMU 音素词典的规则补全：辅元连读、t/d/s/z + y 同化、不完全爆破、词内闪音
        if n >= 2 {
            for i in 0..<(n - 1) {
                // 语音证据：词间有明显停顿时，不判定任何跨词连读/同化/失爆
                if pausedBoundary.contains(i) { continue }
                let a = rawTokens[i], b = rawTokens[i + 1]
                let ca = cleanLetters(a), cb = cleanLetters(b)
                guard !ca.isEmpty, !cb.isEmpty else { continue }
                let aPhones = sounds[i]
                let bPhones = sounds[i + 1]
                let ev = pairEvidence(i)
                let nextIsY = startsYGlideSound(b, phones: bPhones)
                let nextStartsVowel = startsVowelSound(b, phones: bPhones)
                let finalBase: String? = {
                    if let last = aPhones?.last { return basePhone(last) }
                    if let c = endsConsonantSoundFallback(a) { return String(c).uppercased() }
                    return nil
                }()

                // 1) 同化/融音：词尾 t/d/s/z + 后词开头 /j/（you/your/year/use...）优先于失去爆破
                if let fb = finalBase, ["T", "D", "S", "Z"].contains(fb), nextIsY {
                    let rule: String
                    let desc: String
                    switch fb {
                    case "T": rule = "t + y → /tʃ/"; desc = "读成像 wan-chu 的 ch 音"
                    case "D": rule = "d + y → /dʒ/"; desc = "读成像 did-ja 的 j 音"
                    case "S": rule = "s + y → /ʃ/"; desc = "读成像 mi-shu 的 sh 音"
                    default: rule = "z + y → /ʒ/"; desc = "读成像 a-zhu 的 zh 音"
                    }
                    if !purpleSet.contains(i) || !purpleSet.contains(i + 1) {
                        purpleSet.insert(i); purpleSet.insert(i + 1)
                    }
                    if !coveredPair.contains(i) {
                        coveredPair.insert(i)
                        spans.append(LiaisonSpan(kind: .assimilation, startWord: i, endWord: i + 1,
                                                 fromText: "\(a) \(b)", tip: rule,
                                                 howTo: "\(rule)：\(desc)，两个词粘成一个音节块。",
                                                 confidence: ev.confidence, evidence: ev.text))
                        addAudio(i, i + 1, ev.text)
                        addTip(i, i + 1, "连读变音：\(rule)，\(desc)")
                    }
                } else {
                    // 2) 不完全爆破：词尾爆破音 p/b/t/d/k/g + 后词以辅音音开头
                    if let stopPhone = finalStopPhone(phones: aPhones), !nextStartsVowel {
                        if unreleased[i] == nil {
                            unreleased[i] = [unreleasedLetterOrdinal(raw: a, phone: stopPhone) ?? defaultUnreleasedOrdinal(raw: a)]
                        }
                        if !coveredPair.contains(i) {
                            coveredPair.insert(i)
                            let ipa = phoneDisplay[stopPhone] ?? stopPhone.lowercased()
                            spans.append(LiaisonSpan(kind: .unreleased, startWord: i, endWord: i + 1,
                                                     fromText: "\(a) \(b)",
                                                     tip: "词尾 /\(ipa)/ 只做口型不发音",
                                                     howTo: "「\(a)」词尾 /\(ipa)/ 嘴型到位后憋住气，直接接「\(b)」，中间不要发出爆破声。",
                                                     confidence: ev.confidence, evidence: ev.text))
                            addAudio(i, i + 1, ev.text)
                            addTip(i, i, "不完全爆破：词尾 /\(ipa)/ 只做口型不发音（后接辅音）")
                        }
                    } else if aPhones == nil,
                              let last = ca.last, stopConsonants.contains(last), !nextStartsVowel {
                        // 极少数未收录词回退拼写
                        if unreleased[i] == nil {
                            unreleased[i] = [defaultUnreleasedOrdinal(raw: a)]
                        }
                        if !coveredPair.contains(i) {
                            coveredPair.insert(i)
                            spans.append(LiaisonSpan(kind: .unreleased, startWord: i, endWord: i + 1,
                                                     fromText: "\(a) \(b)",
                                                     tip: "词尾 \(last.uppercased()) 只做口型不发音",
                                                     howTo: "「\(a)」词尾 \(last.uppercased()) 嘴型到位后憋住气，直接接「\(b)」，中间不要发出爆破声。",
                                                     confidence: ev.confidence, evidence: ev.text))
                            addAudio(i, i + 1, ev.text)
                            addTip(i, i, "不完全爆破：\(ca.suffix(1).uppercased()) 只做口型不发音（后接辅音）")
                        }
                    }

                    // 3) 辅音 + 元音连读（真实音素：前词尾辅音音素 + 后词首元音音素）
                    if let endC = finalLinkingConsonant(a, phones: aPhones), nextStartsVowel {
                        if !linkSet.contains(i) || !linkSet.contains(i + 1) {
                            linkSet.insert(i); linkSet.insert(i + 1)
                        }
                        if !coveredPair.contains(i) {
                            coveredPair.insert(i)
                            let ipa = phoneDisplay[endC] ?? endC.lowercased()
                            let v = bPhones?.first.map { phoneDisplay[basePhone($0)] ?? basePhone($0).lowercased() }
                                ?? cleanLetters(b).first.map(String.init) ?? ""
                            spans.append(LiaisonSpan(kind: .linking, startWord: i, endWord: i + 1,
                                                     fromText: "\(a) \(b)", tip: "/\(ipa)/ 滑向 /\(v)/",
                                                     howTo: "把「\(a)」尾巴的 /\(ipa)/ 直接连到「\(b)」开头的元音 /\(v)/ 上，读成 \(ca)~\(cb.prefix(3))… 一气呵成。",
                                                     confidence: ev.confidence, evidence: ev.text))
                            addAudio(i, i + 1, ev.text)
                            addTip(i, i + 1, "辅音连元音：\(a)~\(b)，中间不断开")
                        }
                    }
                }
            }
        }

        // 4) 单词内部闪音 t（元音之间且后一元音非重读，如 water / getting）：紫线标在该词本身
        for i in 0..<n where containsFlapT(rawTokens[i], phones: sounds[i]) && !purpleSet.contains(i) {
            purpleSet.insert(i)
            let b = rawTokens[i]
            let durNote = wordDur[i].map { "语音时长 \($0)ms" } ?? ""
            spans.append(LiaisonSpan(kind: .assimilation, startWord: i, endWord: i,
                                     fromText: b, tip: "闪音 t → 轻快的 /d/",
                                     howTo: "「\(b)」中 t 夹在元音之间变成轻快闪音（接近轻 d），不要读成重重的中文“特”。",
                                     confidence: 0.8, evidence: durNote))
        }

        // 4.5) 语音停顿边界：标记到前词 pauseAfter，写入词级语音证据
        var pauseAfter = [Bool](repeating: false, count: n)
        var tightMarkedPairs = 0
        for i in 0..<max(0, n - 1) {
            guard let g = gapAfter[i] else { continue }
            if g >= pauseGapMs {
                pauseAfter[i] = true
                addAudio(i, i, "语音停顿：与后词间隔 \(g)ms，此处断开不连读")
            } else if g <= tightGapMs {
                let marked = (linkSet.contains(i) && linkSet.contains(i + 1))
                    || (purpleSet.contains(i) && purpleSet.contains(i + 1))
                    || unreleased[i] != nil
                if marked {
                    tightMarkedPairs += 1
                    addAudio(i, i + 1, "语音紧连：与邻词间隔 \(g)ms")
                }
            }
        }

        // 5) 语音时长弱读：虚词的实际发音显著短于本句语速预期时自动标弱读
        let timed = (0..<n).compactMap { i -> (Int, Double)? in
            guard let d = wordDur[i] else { return nil }
            let pc = Double(max(1, sounds[i]?.count ?? max(2, cleanLetters(rawTokens[i]).count / 2)))
            return (d, pc)
        }
        let totalTimedDur = timed.reduce(0) { $0 + $1.0 }
        let totalTimedPhones = timed.reduce(0.0) { $0 + $1.1 }
        let msPerPhone = totalTimedPhones > 0 ? Double(totalTimedDur) / totalTimedPhones : 0
        let timingStrongWords: Set<String> = ["not", "no", "never", "very", "just", "too", "so", "only", "all", "both", "each"]
        var timingWeakCount = 0
        if msPerPhone > 20, timed.count >= max(2, n * 6 / 10) {
            for i in 0..<n {
                guard let d = wordDur[i], !weakSet.contains(i), timingWeakCount < 4 else { continue }
                let c = norms[i]
                let isFunc = stopWords.contains(c) || deck.resolveIsFunctionWord(rawTokens[i])
                guard isFunc, !timingStrongWords.contains(c) else { continue }
                let pc = Double(max(1, sounds[i]?.count ?? max(2, cleanLetters(rawTokens[i]).count / 2)))
                let expected = pc * msPerPhone
                guard expected >= 90 else { continue }
                if Double(d) <= max(80, expected * 0.60), d <= 220 {
                    timingWeakCount += 1
                    weakSet.insert(i)
                    let note = "语音弱读：实际仅 \(d)ms（按本句语速预期约 \(Int(expected))ms）"
                    addTip(i, i, "弱读/吞音：\(note)")
                    addAudio(i, i, note)
                    spans.append(LiaisonSpan(kind: .weakForm, startWord: i, endWord: i,
                                             fromText: rawTokens[i], tip: note,
                                             howTo: "「\(rawTokens[i])」是虚词，音频里读得很短（\(d)ms），跟着原声一带而过，不要重读拖长。",
                                             confidence: 0.85, evidence: note))
                }
            }
        }

        // C. 关键词（绿字）与意群细线
        var isKey: [Bool] = []
        for i in 0..<n {
            let c = norms[i]
            let isFunc = stopWords.contains(c) || (deck.resolveIsFunctionWord(rawTokens[i]))
            isKey.append(!isFunc && c.count >= 4)
        }
        for ch in s.chunks where n > 0 {
            if let r = matchTokens(norms, phrase: ch) {
                for i in r where !linkSet.contains(i) && !purpleSet.contains(i) {
                    chunkSet.insert(i)
                }
            }
        }

        let styles: [WordLiaisonStyle] = (0..<n).map { i in
            WordLiaisonStyle(
                wordIndex: i,
                cleanWord: cleanLetters(rawTokens[i]),
                isKeyWord: isKey[i],
                unreleasedSuffixLen: {
                    let letters = cleanLetters(rawTokens[i]).count
                    guard let first = unreleased[i]?.min(), letters > 0 else { return 0 }
                    return max(0, min(letters - 1, letters - first))
                }(),
                unreleasedLetterIndices: unreleased[i] ?? [],
                linkUnderline: linkSet.contains(i),
                purpleUnderline: purpleSet.contains(i),
                weakUnderline: weakSet.contains(i),
                chunkUnderline: chunkSet.contains(i),
                gloss: WordGlossEngine.contextualGloss(deck: deck, tokens: rawTokens, index: i),
                tip: (tips[i] ?? []).prefix(3).joined(separator: "\n"),
                pauseAfter: pauseAfter[i],
                gapAfterMs: i < gapAfter.count ? gapAfter[i] : nil,
                speechDurMs: wordDur[i],
                audioEvidence: (audioNotes[i] ?? []).prefix(3).joined(separator: "；")
            )
        }
        // 去重排序 spans
        var seenSpan = Set<String>()
        let orderedSpans = spans.sorted { ($0.startWord, $0.endWord) < ($1.startWord, $1.endWord) }.filter { sp in
            let key = sp.id + sp.tip
            if seenSpan.contains(key) { return false }
            seenSpan.insert(key)
            return true
        }
        return LiaisonAnalysis(words: styles, spans: orderedSpans, legend: legend(),
                               audioCalibrated: hasAudioTiming,
                               pauseCount: pausedBoundary.count,
                               tightLinkCount: tightMarkedPairs)
    }

    public static func keyWordLessons(deck: Deck, s: Sentence, courseSentences: [Sentence]) -> [KeyWordLesson] {
        let tokens = s.words.isEmpty ? s.text.components(separatedBy: .whitespaces).filter { !$0.isEmpty } : s.words.map { $0.w }
        var picked: [(Int, WordInfo)] = []
        var fallback: [(Int, String)] = []
        var seenNorm = Set<String>()

        for (i, t) in tokens.enumerated() {
            let n = norm(t)
            guard !n.isEmpty, !seenNorm.contains(n) else { continue }
            let wi = WordResolver.resolve(deck, t)
            let isFunc = stopWords.contains(n) || wi.e?.fx == true
            if !isFunc {
                seenNorm.insert(n)
                if let e = wi.e, !e.zh.isEmpty {
                    picked.append((i, wi))
                } else {
                    fallback.append((i, n))
                }
            }
        }
        // 优先展示词库收录且释义信息丰富的实词，最多 5 个
        let chosen = Array(picked.prefix(5))
        if fallback.count + chosen.count < 2 {
            // 极短句或全是虚词的句子（如 How are you?）：补充句中其他实词长度足够的词，避免空板块
            for (i, t) in tokens.enumerated() {
                let n = norm(t)
                guard n.count >= 2, !["s", "t", "re", "m", "ll", "ve", "d"].contains(n) else { continue }
                if !fallback.contains(where: { $0.1 == n }) { fallback.append((i, n)) }
            }
        }
        let fill = chosen.count < 2 ? Array(fallback.prefix(max(0, 3 - chosen.count))) : []

        var out: [KeyWordLesson] = chosen.map { idx, wi in
            let e = wi.e!
            let head = wi.key ?? norm(tokens[idx])
            let ph = e.p.trimmingCharacters(in: .whitespaces)
            let rootText = e.r.map { r -> String in
                r.gloss.isEmpty ? r.part : "\(r.part)（\(r.gloss)）"
            }.joined(separator: " + ")
            var syl = ""
            if let range = e.m.range(of: "拼读分块：([^。]+)", options: .regularExpression) {
                syl = String(e.m[range]).replacingOccurrences(of: "拼读分块：", with: "").replacingOccurrences(of: "。", with: "")
            }
            let examples = realExamplesWithWord(in: courseSentences, word: head, exclude: s, deck: deck, limit: 2)
            let meaningClean = e.zh.components(separatedBy: "；").prefix(3).joined(separator: "；")
            return KeyWordLesson(
                token: tokens[idx], word: head, wordIdx: idx,
                phonetic: ph.isEmpty ? "" : (ph.hasPrefix("/") ? ph : "/\(ph)/"),
                pos: e.ps, meaning: meaningClean,
                glossShort: shortGloss(deck: deck, token: tokens[idx]),
                weakForm: e.wk, rootText: rootText, syllables: syl,
                inflectNote: wi.note, examTag: e.d, examples: examples, inDeck: true
            )
        }
        for (idx, n) in fill where !out.contains(where: { $0.word == n }) {
            let wi = WordResolver.resolve(deck, tokens[idx])
            let gShort = shortGloss(deck: deck, token: tokens[idx])
            if let e = wi.e, !e.zh.isEmpty {
                let ph = e.p.trimmingCharacters(in: .whitespaces)
                out.append(KeyWordLesson(
                    token: tokens[idx], word: wi.key ?? n, wordIdx: idx,
                    phonetic: ph.isEmpty ? "" : (ph.hasPrefix("/") ? ph : "/\(ph)/"),
                    pos: e.ps, meaning: e.zh.components(separatedBy: "；").prefix(2).joined(separator: "；"),
                    glossShort: gShort, weakForm: e.wk, rootText: "", syllables: "",
                    inflectNote: wi.note, examTag: e.d,
                    examples: realExamplesWithWord(in: courseSentences, word: n, exclude: s, deck: deck, limit: 1),
                    inDeck: true
                ))
            } else {
                out.append(KeyWordLesson(
                    token: tokens[idx], word: n, wordIdx: idx, phonetic: "", pos: "",
                    meaning: gShort.isEmpty ? "结合本句语境记忆" : gShort,
                    glossShort: gShort, weakForm: "", rootText: "",
                    syllables: "", inflectNote: "", examTag: "",
                    examples: realExamplesWithWord(in: courseSentences, word: n, exclude: s, deck: deck, limit: 1), inDeck: false
                ))
            }
        }
        return out
    }

    public static func grammarLesson(deck: Deck, s: Sentence) -> GrammarLesson {
        let zh = s.zh.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasZh = !zh.isEmpty
        let gloss = LessonBuilder.glossLine(deck: deck, text: s.text)
        let chunks = s.chunks.prefix(4).map { ch -> ChunkLessonItem in
            let toks = ch.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            let zs = toks.map { shortGloss(deck: deck, token: $0) }.filter { !$0.isEmpty }
            return ChunkLessonItem(text: ch, gloss: zs.isEmpty ? "按意群整体理解" : zs.joined(separator: " · "))
        }
        let local = DeepAnalysis.localSections(s: s)
        var lines = local.first?.t.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } ?? []
        if lines.isEmpty {
            lines = ["按意群朗读：先抓句首主语与谓语动词，再顺着介词短语或从句往下接。"]
        }
        return GrammarLesson(translation: zh, isFullTranslation: hasZh, glossLine: gloss, chunks: Array(chunks), lines: lines)
    }

    public static func liaisonLesson(deck: Deck, s: Sentence) -> LiaisonLesson {
        let analysis = analyze(s: s, deck: deck)
        let local = DeepAnalysis.localSections(s: s)
        // 第二板块（连读弱读）+ 第三板块（吞音）里的弱读补充要点，给进阶学习看
        var weak: [String] = []
        for idx in [1, 2] where idx < local.count {
            let ls = local[idx].t.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.contains("弱读") }
            weak.append(contentsOf: Array(ls.prefix(3)))
        }
        var uniq: [String] = []
        for w in weak where !uniq.contains(w) { uniq.append(w) }
        return LiaisonLesson(analysis: analysis, legend: analysis.legend, spans: analysis.spans, weakNotes: Array(uniq.prefix(4)))
    }

    private static func realExamplesWithWord(in pool: [Sentence], word: String, exclude: Sentence, deck: Deck, limit: Int) -> [LessonExample] {
        let q = norm(word)
        guard !q.isEmpty else { return [] }
        var out: [LessonExample] = []
        for s in pool where s.text != exclude.text {
            let hit = s.text.components(separatedBy: .whitespaces).contains { norm($0) == q }
            guard hit else { continue }
            out.append(LessonExample(situation: "同课原句 · \(Fmt.fmtMs(s.startMs))",
                                     english: s.text,
                                     chinese: !s.zh.isEmpty ? s.zh : "词义参考：" + LessonBuilder.glossLine(deck: deck, text: s.text)))
            if out.count >= limit { break }
        }
        return out
    }
}

private extension Deck {
    func resolveIsFunctionWord(_ token: String) -> Bool {
        WordResolver.resolve(self, token).e?.fx == true
    }
}
