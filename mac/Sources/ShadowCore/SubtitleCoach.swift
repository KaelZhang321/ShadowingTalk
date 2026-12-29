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

    public var id: String { "\(kind.rawValue)-\(startWord)-\(endWord)" }
}

public struct WordLiaisonStyle: Equatable {
    public var wordIndex: Int
    public var cleanWord: String
    public var isKeyWord: Bool
    public var unreleasedSuffixLen: Int
    public var linkUnderline: Bool
    public var purpleUnderline: Bool
    public var weakUnderline: Bool
    public var chunkUnderline: Bool
    public var gloss: String
    public var tip: String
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

    private static let commonGloss: [String: String] = [
        "the": "这", "a": "一", "an": "一", "and": "和", "or": "或", "but": "但", "of": "的", "to": "到",
        "in": "在", "on": "在", "at": "在", "for": "为", "with": "用", "by": "靠", "from": "从", "as": "作为",
        "is": "是", "are": "是", "was": "是", "were": "是", "be": "是", "been": "曾", "being": "是",
        "do": "做", "does": "做", "did": "做", "have": "有", "has": "有", "had": "有",
        "will": "将", "would": "会", "can": "能", "could": "能", "should": "该", "must": "必",
        "i": "我", "you": "你", "he": "他", "she": "她", "it": "它", "we": "我们", "they": "他们",
        "me": "我", "him": "他", "her": "她", "us": "我们", "them": "他们",
        "my": "我的", "your": "你的", "his": "他的", "its": "它的", "our": "我们的", "their": "他们的",
        "this": "这", "that": "那", "these": "这些", "those": "那些",
        "what": "什么", "who": "谁", "when": "何时", "where": "哪里", "which": "哪个", "how": "如何", "why": "为何",
        "there": "那里", "here": "这里", "not": "不", "no": "没有", "so": "所以", "if": "如果", "than": "比",
        "then": "那么", "just": "只是", "also": "也", "too": "也", "about": "关于", "into": "入", "over": "超过",
        "up": "上", "out": "出", "off": "离", "down": "下", "all": "全部", "each": "每个", "only": "只",
        "some": "一些", "any": "任何", "more": "更多", "now": "现在", "one": "一", "even": "甚至", "still": "仍然"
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

    public static func shortGloss(deck: Deck, token: String) -> String {
        let rawG = LessonBuilder.wordGloss(deck: deck, token: token)
        if !rawG.isEmpty {
            let seg = rawG.components(separatedBy: CharacterSet(charactersIn: "，；、/ ")).first { !$0.isEmpty } ?? rawG
            if seg.count <= 7 { return seg }
            return String(seg.prefix(7))
        }
        let n = norm(token)
        if let g = commonGloss[n] { return g }
        return ""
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
        ]
    }

    public static func analyze(s: Sentence, deck: Deck) -> LiaisonAnalysis {
        let rawTokens: [String] = s.words.isEmpty
            ? s.text.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            : s.words.map { $0.w }
        let norms = rawTokens.map { norm($0) }
        let n = rawTokens.count

        var linkSet = Set<Int>()
        var purpleSet = Set<Int>()
        var weakSet = Set<Int>()
        var chunkSet = Set<Int>()
        var unreleased: [Int: Int] = [:]
        var tips: [Int: [String]] = [:]
        var spans: [LiaisonSpan] = []
        var coveredPair = Set<Int>() // startWord index of pair already given a primary mark

        func addTip(_ lo: Int, _ hi: Int, _ t: String) {
            for i in lo...min(hi, n - 1) where i >= 0 {
                tips[i, default: []].append(t)
            }
        }

        // A. 语料自带 changes 标签精确映射到词下标
        for ch in s.changes where n > 0 {
            guard let r = matchTokens(norms, phrase: ch.from) else { continue }
            let fromText = rawTokens[r].joined(separator: " ")
            let hint = ch.hint.isEmpty ? ch.type : ch.hint
            switch ch.type {
            case "连读":
                for i in r { linkSet.insert(i) }
                if r.count >= 2 { coveredPair.insert(r.lowerBound) }
                spans.append(LiaisonSpan(kind: .linking, startWord: r.lowerBound, endWord: r.upperBound,
                                         fromText: fromText, tip: hint,
                                         howTo: "把「\(rawTokens[r.lowerBound])」词尾辅音不停顿地滑进「\(rawTokens[r.upperBound])」开头元音，像读一个长单词。"))
                addTip(r.lowerBound, r.upperBound, "辅音连元音：\(fromText)（\(hint)）")
            case "同化", "连读变音", "闪音", "缩略":
                for i in r { purpleSet.insert(i) }
                if r.count >= 2 { coveredPair.insert(r.lowerBound) }
                spans.append(LiaisonSpan(kind: .assimilation, startWord: r.lowerBound, endWord: r.upperBound,
                                         fromText: fromText, tip: hint,
                                         howTo: "整块按变音后的声音记，不要按字母逐个拼：\(hint)。"))
                addTip(r.lowerBound, r.upperBound, "连读变音：\(hint)")
            case "失去爆破", "不完全爆破":
                let hiIdx = r.lowerBound
                unreleased[hiIdx] = 1
                if r.count >= 2 { coveredPair.insert(hiIdx) }
                spans.append(LiaisonSpan(kind: .unreleased, startWord: r.lowerBound, endWord: r.upperBound,
                                         fromText: fromText, tip: hint,
                                         howTo: "前词词尾爆破音只做口型、憋住气流（红色字母不发声），紧接着发后一个词。"))
                addTip(hiIdx, hiIdx, "不完全爆破：词尾只做口型不发音")
            default:
                if ch.type.contains("弱读") || ch.type.contains("h") {
                    for i in r { weakSet.insert(i) }
                    if !ch.hint.isEmpty { addTip(r.lowerBound, r.upperBound, "弱读/吞音：\(ch.hint)") }
                }
            }
        }

        // B. 纯规则补全（不受 changes 最多 5 条限制）：连读、变音、不完全爆破
        if n >= 2 {
            for i in 0..<(n - 1) {
                let a = rawTokens[i], b = rawTokens[i + 1]
                let ca = cleanLetters(a), cb = cleanLetters(b)
                guard !ca.isEmpty, !cb.isEmpty else { continue }

                // 1) 不完全爆破：词尾 p/b/t/d/k/g + 后词首辅音音
                if let last = ca.last, stopConsonants.contains(last), !startsVowelSound(b) {
                    if unreleased[i] == nil { unreleased[i] = 1 }
                    if !coveredPair.contains(i) {
                        coveredPair.insert(i)
                        let span = LiaisonSpan(kind: .unreleased, startWord: i, endWord: i + 1,
                                               fromText: "\(a) \(b)",
                                               tip: "词尾 \(last.uppercased()) 只做口型不发音",
                                               howTo: "「\(a)」词尾 \(last.uppercased()) 嘴型到位后憋住气，直接接「\(b)」，中间不要发出爆破声。")
                        spans.append(span)
                        addTip(i, i, "不完全爆破：\(ca.suffix(1).uppercased()) 只做口型不发音（后接辅音）")
                    }
                }

                // 2) 连读变音：t/d/s/z + you/your（t+y→ch，d+y→j，s+y→sh，z+y→zh）
                if ["you", "your"].contains(norms[i + 1]) {
                    let la = ca.last
                    var conv: (String, String)? = nil
                    if la == "t" { conv = ("t + y → /tʃ/", "读成像 wan-chu 的 ch 音") }
                    else if la == "d" { conv = ("d + y → /dʒ/", "读成像 did-ja 的 j 音") }
                    else if la == "s" { conv = ("s + y → /ʃ/", "读成像 mi-shu 的 sh 音") }
                    else if la == "z" { conv = ("z + y → /ʒ/", "读成像 a-zhu 的 zh 音") }
                    if let (rule, desc) = conv, !purpleSet.contains(i) || !purpleSet.contains(i + 1) {
                        purpleSet.insert(i); purpleSet.insert(i + 1)
                        if !coveredPair.contains(i) { coveredPair.insert(i) }
                        spans.append(LiaisonSpan(kind: .assimilation, startWord: i, endWord: i + 1,
                                                 fromText: "\(a) \(b)", tip: rule,
                                                 howTo: "\(rule)：\(desc)，两个词粘成一个音节块。"))
                        addTip(i, i + 1, "连读变音：\(rule)，\(desc)")
                    }
                }

                // 3) 辅音 + 元音连读（未标过的边界）
                if let endC = endsConsonantSound(a), startsVowelSound(b) {
                    if !linkSet.contains(i) || !linkSet.contains(i + 1) {
                        linkSet.insert(i); linkSet.insert(i + 1)
                    }
                    if !coveredPair.contains(i) {
                        coveredPair.insert(i)
                        let v = cleanLetters(b).first.map(String.init) ?? ""
                        spans.append(LiaisonSpan(kind: .linking, startWord: i, endWord: i + 1,
                                                 fromText: "\(a) \(b)", tip: "\(String(endC)) 滑向 \(v)",
                                                 howTo: "把「\(a)」尾巴的 /\(endC)/ 直接连到「\(b)」开头的元音上，读成 \(ca)~\(cb.prefix(3))… 一气呵成。"))
                        addTip(i, i + 1, "辅音连元音：\(a)~\(b)，中间不断开")
                    }
                }

                // 4) 单词内部闪音 t（元音之间，tt 折叠判断，如 water / getting）：紫线标在该词本身
                if containsFlapT(b), !purpleSet.contains(i + 1) {
                    purpleSet.insert(i + 1)
                    spans.append(LiaisonSpan(kind: .assimilation, startWord: i + 1, endWord: i + 1,
                                             fromText: b, tip: "闪音 t → 轻快的 /d/",
                                             howTo: "「\(b)」中 t 夹在元音之间变成轻快闪音（接近轻 d），不要读成重重的中文“特”。"))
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
                unreleasedSuffixLen: max(0, min(unreleased[i] ?? 0, cleanLetters(rawTokens[i]).count - 1)),
                linkUnderline: linkSet.contains(i),
                purpleUnderline: purpleSet.contains(i),
                weakUnderline: weakSet.contains(i),
                chunkUnderline: chunkSet.contains(i),
                gloss: shortGloss(deck: deck, token: rawTokens[i]),
                tip: (tips[i] ?? []).prefix(3).joined(separator: "\n")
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
        return LiaisonAnalysis(words: styles, spans: orderedSpans, legend: legend())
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
