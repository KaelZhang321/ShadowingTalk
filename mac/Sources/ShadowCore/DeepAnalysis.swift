import Foundation

/// AI 深度解析：语法结构 + 连读/弱读/失去爆破 + 字幕里写出来但口语常被吞掉/弱读未发音的词。
/// 本地规则模板立即可用（离线零等待）；配置 Ollama / DeepSeek 后叠加 LLM 深度解析并自动回退本地。
public enum DeepAnalysis {
    public static let headers = ["① 语法结构", "② 连读、弱读与失去爆破", "③ 吞音与未发音词（字幕有，嘴里轻）"]

    private static let clauseConnectors: Set<String> = [
        "that", "which", "who", "whom", "whose", "because", "when", "while", "if", "although",
        "though", "since", "unless", "until", "before", "after", "where", "so", "but", "yet", "and", "or", "as", "than"
    ]

    private static let weakForms: [String: String] = [
        "a": "读成 /ə/，像极轻的“呃”，半拍不到",
        "an": "读成 /ən/，弱元音一带而过",
        "the": "读成 /ðə/（元音前 /ði/），舌尖轻抵齿间即走",
        "of": "字幕写 of，口语常只剩 /ə/ 或极轻 /əv/，f 几乎听不见",
        "to": "弱读成 /tə/，元音塌成 /ə/，千万不要重读成“兔”",
        "and": "字幕写 and，口语里常缩成 /ən/ 甚至只剩鼻音 /n/（如 bread'n butter）",
        "for": "弱读 /fər/ 或 /fə/，r 弱卷",
        "can": "作情态动词时弱读 /kən/（与肯定回答 CAN 的 /kæn/ 完全不同）",
        "was": "弱读 /wəz/，元音变轻",
        "were": "弱读 /wər/",
        "have": "作助动词时弱读 /əv/，句中 h 脱落读成 /əv/ 或缩成 've",
        "has": "助动词弱读 /həz/ 或缩成 's，只留轻微 /s/ 音",
        "had": "助动词弱读 /həd/ 或缩成 'd",
        "that": "引导宾语从句时弱读 /ðət/，极快极轻，不像指示代词读 /ðæt/",
        "as": "弱读 /əz/",
        "than": "弱读 /ðən/ 或 /ən/",
        "at": "弱读 /ət/",
        "from": "弱读 /frəm/ 或 /frʌm/，很快带过",
        "them": "口语常缩成 /ðəm/ 或 /'əm/（写成 'em），几乎听不到 th",
        "him": "前面有辅音时 h 脱落，只听到 /ɪm/（如 tell him → te-llim）",
        "her": "前面有辅音时 h 脱落并弱读，只听到 /ər/（如 give her → gi-ver）",
        "his": "口语中常弱化，s 轻擦音",
        "are": "在句中弱读成 /ər/（缩写成 're），只带一点卷舌色彩",
        "is": "跟在元音后时弱成 /z/ 并粘到前一个词上（缩写成 's）",
        "do": "实义动词弱读 /də/；助动词否定 don't 中 t 常只做口型",
        "you": "语速快时弱读成 /jə/ 或 /jɑ/（如 see you → /siː jə/）",
        "your": "快读时弱成 /jər/ 或 /jə/，听感像“耶（儿）”",
        "he": "句中 h 脱落且弱读成 /i/ 或 /hi/（缩写成 he'd / he's 之外的连读常丢 h）",
    ]

    private static let silentLetterNotes: [(String, String)] = [
        ("know", "k 不发音，只读 /noʊ/"), ("knew", "k 不发音，只读 /nuː/"), ("knife", "k 不发音"),
        ("knock", "k 不发音"), ("knee", "k 不发音"), ("write", "w 不发音，只读 /raɪt/"),
        ("wrong", "w 不发音"), ("wrap", "w 不发音"), ("two", "w 不发音，读 /tuː/"),
        ("answer", "w 不发音，读 /ˈænsər/"), ("hour", "h 不发音，读 /ˈaʊər/，a 常弱成 /ə/"),
        ("honest", "h 不发音，前面冠词用 an"), ("honor", "h 不发音"), ("listen", "t 不发音，读 /ˈlɪsən/"),
        ("fasten", "t 不发音"), ("castle", "t 不发音"), ("often", "t 常不发音读 /ˈɔːfən/，t 发音也不算错"),
        ("walk", "l 不发音，读 /wɔːk/"), ("talk", "l 不发音，读 /tɔːk/"), ("half", "l 不发音，读 /hæf/"),
        ("calm", "l 不发音"), ("could", "l 不发音，读 /kʊd/ 弱读 /kəd/"), ("should", "l 不发音，弱读 /ʃəd/"),
        ("would", "l 不发音，弱读 /wəd/"), ("debt", "b 不发音"), ("doubt", "b 不发音"),
        ("island", "s 不发音，读 /ˈaɪlənd/"), ("wednesday", "第一个 d 不发音，读 /ˈwenzdeɪ/"),
        ("sandwich", "中间 d 常被吞掉，读成 /ˈsænwɪtʃ/ 甚至 /ˈsæmɪtʃ/"), ("handbag", "d 在连读中常被吞掉，读 /ˈhæmbæɡ/"),
        ("every", "三个音节常压成两音节 /ˈevri/，中间 e 几乎不发音"),
    ]

    private static let phrasalVerbs = [
        "get started", "talk about", "focus on", "work on", "look for", "pick up", "find out", "give up",
        "put off", "figure out", "come up", "get better", "go after", "depend on", "rely on", "deal with",
        "look at", "listen to", "think about", "learn about", "part of", "a lot of", "kind of", "sort of",
        "a couple of", "want to", "going to", "have to", "has to", "used to", "be going to", "all of",
        "out of", "because of", "instead of", "in front of", "a number of", "for example", "in order to"
    ]

    private static func norm(_ w: String) -> String {
        w.lowercased().replacingOccurrences(of: #"[^a-z']"#, with: "", options: .regularExpression)
    }

    private static func endsWithConsonantSound(_ w: String) -> Bool {
        let letters = w.lowercased().filter { $0.isLetter }
        guard let last = letters.last else { return false }
        if last == "e" && letters.count > 2 {
            // 哑 e 结尾看前一个字母是否为辅音（如 take → k 音连读）
            let prev = Array(letters.dropLast()).last!
            return !"aeiou".contains(prev)
        }
        return !"aeiou".contains(last)
    }

    private static func startsWithVowelLetter(_ w: String) -> Bool {
        guard let f = w.lowercased().first(where: { $0.isLetter }) else { return false }
        return "aeiou".contains(f)
    }

    // MARK: - ① 语法结构（本地启发式）

    private static func grammarLines(s: Sentence) -> [String] {
        let rawWords = s.text.replacingOccurrences(of: "—", with: " ").split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let norms = rawWords.map { norm($0) }
        var lines: [String] = []

        let trimmed = s.text.trimmingCharacters(in: .whitespaces)
        let firstWord = norms.first ?? ""
        if trimmed.hasSuffix("?") || ["what", "how", "why", "where", "when", "who", "which", "can", "could", "do", "does", "did", "is", "are", "would", "will"].contains(firstWord) {
            if ["what", "how", "why", "where", "when", "who", "which"].contains(firstWord) {
                lines.append("① 句型：特殊疑问句（疑问词 \(rawWords.first ?? "") 开头），注意疑问词重读、句尾多升调确认信息。")
            } else {
                lines.append("① 句型：一般疑问句结构（助动词/情态/系动词前置到主语前），跟读注意助动词轻读、主语清楚。")
            }
        } else if firstWord == "welcome" || firstWord == "let's" || firstWord == "let" || ["learn", "tell", "look", "listen", "see", "try", "stop", "keep", "work", "remember"].contains(firstWord) {
            lines.append("① 句型：祈使/号召句（省略主语 you），动词原形开头，重音落在核心动作上，语气干脆自然。")
        } else {
            lines.append("① 句型：陈述句，主语 + 谓语骨架清晰；跟读时把重音落在谓语动词与宾语关键词上。")
        }

        // 找谓语候选与主干搭配（启发式：前几个常见动词或 be/do/have 助动词）
        let commonAux = ["is", "are", "was", "were", "be", "been", "being", "do", "does", "did", "have", "has", "had",
                         "will", "would", "can", "could", "should", "may", "might", "must", "am"]
        let commonVerbs: Set<String> = [
            "say", "said", "get", "got", "make", "made", "go", "going", "went", "take", "took", "think", "thought",
            "know", "come", "see", "want", "look", "use", "find", "give", "tell", "work", "seem", "feel", "try",
            "leave", "call", "keep", "let", "begin", "start", "start", "show", "hear", "play", "run", "move", "live",
            "believe", "bring", "happen", "stand", "lose", "pay", "meet", "include", "continue", "set", "learn",
            "change", "understand", "watch", "follow", "stop", "create", "speak", "read", "spend", "grow", "open",
            "walk", "win", "offer", "remember", "love", "consider", "appear", "buy", "wait", "serve", "die", "send",
            "expect", "build", "stay", "fall", "cut", "reach", "kill", "remain", "suggest", "raise", "pass", "sell",
            "require", "report", "decide", "pull", "explain", "attract", "pursue", "focus", "cover", "customize", "embed"
        ]
        var verbCandidates: [String] = []
        for (i, n) in norms.enumerated() where n.count > 1 {
            let prev = i > 0 ? norms[i - 1] : ""
            if prev == "to" { continue }
            let clean = rawWords[i].replacingOccurrences(of: "[.,!?;:\"']", with: "", options: .regularExpression)
            if commonAux.contains(n) || commonVerbs.contains(n) || n.hasSuffix("ing") && n.count > 4 || (n.hasSuffix("ed") && n.count > 3) {
                if !verbCandidates.contains(clean) { verbCandidates.append(clean) }
            }
        }
        let mainVerbDesc = verbCandidates.isEmpty ? "句中动词较轻或藏在从句里，可结合上下文判断谓语核心" : "谓语/动词线索：\(verbCandidates.prefix(5).joined(separator: " · "))"
        lines.append("② 谓语线索：\(mainVerbDesc)（注意助动词与 have 完成时结构连读在一起）。")

        // 从句/连接词切分
        var conns: [String] = []
        for (i, n) in norms.enumerated() where clauseConnectors.contains(n) && i > 0 {
            if n == "that" || n == "which" || n == "who" || n == "where" || n == "when" || n == "if" || n == "because" || n == "while" || n == "although" || n == "though" {
                conns.append("\(rawWords[i])（接 \(rawWords.dropFirst(i + 1).prefix(3).joined(separator: " "))…）")
            } else if conns.count < 4 {
                conns.append(rawWords[i])
            }
        }
        if conns.isEmpty {
            lines.append("③ 句式结构：单句/并列结构为主，按意群「\(s.chunks.isEmpty ? s.text : s.chunks.joined(separator: " | "))」分层朗读。")
        } else {
            lines.append("③ 从句与连接：出现连接词 \(conns.prefix(4).joined(separator: "、")) —— 连接词后接从句时，引导词轻读并和后面紧贴，逗号处微换气。")
        }

        // 搭配与短语块
        let lower = s.text.lowercased()
        let hits = phrasalVerbs.filter { lower.contains($0) }.prefix(4)
        if !hits.isEmpty {
            lines.append("④ 高频搭配/短语块：\(hits.joined(separator: " · ")) —— 整块当成一个语音单位说，不要在短语中间顿断。")
        } else if !s.chunks.isEmpty {
            lines.append("④ 意群分块：\(s.chunks.joined(separator: " ｜ ")) —— 按块练熟再串成整句。")
        }
        return lines
    }

    // MARK: - ② 连读、弱读、失去爆破

    private static func linkingLines(s: Sentence) -> [String] {
        var lines: [String] = []
        if !s.changes.isEmpty {
            for c in s.changes.prefix(6) {
                switch c.type {
                case "连读":
                    lines.append("① 辅音连元音：\(c.from) —— 前词尾辅音直接“搬”给下一个词开头当声母，中间不停（例：pick it up ≈ pi-ki-tup）。")
                case "失去爆破":
                    lines.append("② 失去爆破：\(c.from) —— \(c.hint)，只做口型留出极短闭塞停顿就滑向下一个词，不要把前一个音爆出来。")
                case "同化":
                    lines.append("③ 同化连读：\(c.from) —— \(c.hint)，舌位互相迁就合成新音，听起来像另一个词。")
                case "闪音":
                    lines.append("④ 闪音：\(c.from) —— \(c.hint)，舌尖快速弹一下上齿龈，听起来接近轻 d，不要读成重重的 t。")
                case "弱读":
                    lines.append("⑤ 弱读：\(c.from) —— \(c.hint)。")
                case "h 脱落":
                    lines.append("⑥ h 脱落：\(c.from) —— \(c.hint)，h 像被前面辅音吃掉，两个词完全粘连。")
                default:
                    lines.append("• \(c.from)：\(c.hint)（\(c.type)）")
                }
            }
        } else {
            lines.append("① 本句未预标特殊音变，跟读时保持「意群内不断气、词间辅音与元音自然衔接」即可。")
        }

        // 补充自动扫描所有辅音+元音相邻词（不受 detect_changes 5 条上限限制）
        let ws = s.text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var extraPairs: [String] = []
        if ws.count >= 2 {
            for i in 0..<(ws.count - 1) {
                let a = ws[i], b = ws[i + 1]
                if endsWithConsonantSound(a) && startsWithVowelLetter(b) {
                    extraPairs.append("\(a) \(b)")
                }
            }
        }
        if !extraPairs.isEmpty {
            lines.append("⑦ 本句辅元连读点补充：\(extraPairs.prefix(6).joined(separator: " / ")) —— 前词辅音收尾立刻滑向下一词元音。")
        }

        // 失去爆破自动检测（爆破音收尾 + 爆破音/摩擦音开头）
        var plosivePairs: [String] = []
        let plosives = Set("ptkbdg")
        if ws.count >= 2 {
            for i in 0..<(ws.count - 1) {
                let cleanA = ws[i].lowercased().filter { $0.isLetter }
                let cleanB = ws[i + 1].lowercased().filter { $0.isLetter }
                guard let la = cleanA.last, let fb = cleanB.first else { continue }
                if plosives.contains(la) && (plosives.contains(fb) || "szmhf".contains(fb)) {
                    plosivePairs.append("\(ws[i]) \(ws[i + 1])")
                }
            }
        }
        if !plosivePairs.isEmpty {
            lines.append("⑧ 失去爆破/缩略音位提示：\(plosivePairs.prefix(4).joined(separator: " / ")) —— 词尾爆破音只做舌尖/双唇闭塞不送气（如 sit down 的 t、goodbye 前一个 d）。")
        }
        return lines
    }

    // MARK: - ③ 吞音与未发音词

    private static func swallowedLines(s: Sentence) -> [String] {
        var lines: [String] = []
        var seen = Set<String>()
        let ws = s.text.split(whereSeparator: { $0.isWhitespace }).map(String.init)

        for w in ws {
            let n = norm(w)
            if n.isEmpty || seen.contains(n) { continue }

            // 1. 字母层面不发音的词
            if let hit = silentLetterNotes.first(where: { $0.0 == n }) {
                seen.insert(n)
                lines.append("① 字母不发音：字幕写 \(w)，\(hit.1)。")
                continue
            }
            // 2. 缩略形式（句尾省略音）
            if w.contains("'") && n.count >= 2 {
                let low = w.lowercased()
                let note: String
                if low.hasSuffix("n't") { note = "not 缩成 n't，元音极短、n 与后音粘在一起，t 常常不爆破" }
                else if low.hasSuffix("'re") { note = "are 缩成 're，几乎只剩 /ər/，一带而过" }
                else if low.hasSuffix("'ve") { note = "have 缩成 've，弱读成极轻的 /əv/，v 弱擦音" }
                else if low.hasSuffix("'s") { note = "is/has 缩成 's，元音全部省掉，只留 s/z 辅音贴在前词尾" }
                else if low.hasSuffix("'ll") { note = "will 缩成 'll，只留一个轻 /l/ 音" }
                else if low.hasSuffix("'m") { note = "am 缩成 'm，只留唇音 /m/ 轻哼" }
                else if low.hasSuffix("'d") { note = "would/had 缩成 'd，只留很轻不送气的 /d/ 舌尖动作" }
                else { note = "" }
                if !note.isEmpty {
                    seen.insert(n)
                    lines.append("② 缩略省音：\(w) —— \(note)。")
                }
            }
            // 3. 虚词弱读吞音
            if weakForms[n] != nil {
                seen.insert(n)
                lines.append("③ 虚词弱读/半吞音：字幕写 \(w)，\(weakForms[n]!)。")
            }
            // 4. 过去式 -ed 尾音（清辅音后读 /t/，极易听不见）
            if n.hasSuffix("ed") && n.count > 3 {
                let base = String(n.dropLast(2))
                let lastC = base.last.map(String.init) ?? ""
                if !["t", "d"].contains(lastC) {
                    seen.insert(n)
                    lines.append("④ -ed 尾音极轻：\(w) 词尾 -ed 在清辅音/浊辅音后常只带很轻一个 /t/ 或 /d/ 舌尖止音，绝不要读成“伊德”多出一个音节。")
                } else if ["t", "d"].contains(lastC) {
                    lines.append("⑤ -ed 需读 /ɪd/：\(w) 词干以 t/d 结尾，-ed 要读 /ɪd/ 多出一个轻音节，不能吞掉。")
                }
            }
        }
        if lines.isEmpty {
            lines.append("① 本句实词多、虚词弱读点较少；跟读时主要防止把每个词都读得一样重——没有“未发音”的词都要出声，但功能词要轻。")
        }
        return lines
    }

    private static let circled = Array("①②③④⑤⑥⑦⑧⑨⑩")

    /// 去掉各子规则自带的硬编码序号（如 ①/⑦/③），统一按最终顺序重排为 ①②③…，避免序号跳号或重复。
    private static func renumberLines(_ lines: [String]) -> String {
        let pattern = #"^\s*(?:[①②③④⑤⑥⑦⑧⑨⑩]+|•|\d+[\.、])\s*"#
        return lines.enumerated().map { i, ln in
            let stripped = ln.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
            let mark = i < circled.count ? String(circled[i]) : "\(i + 1)."
            return "\(mark) \(stripped)"
        }.joined(separator: "\n")
    }

    public static func localSections(s: Sentence) -> [AISection] {
        [
            AISection(h: headers[0], t: renumberLines(grammarLines(s: s))),
            AISection(h: headers[1], t: renumberLines(linkingLines(s: s))),
            AISection(h: headers[2], t: renumberLines(swallowedLines(s: s))),
        ]
    }

    public static func deepPrompt(s: Sentence) -> String {
        let chg = s.changes.map { "\($0.from)→\($0.type)(\($0.hint))" }.joined(separator: "；")
        var p = "请对下面这句英语做深度跟读解析，必须严格分成三大板块，标题分别为【语法结构】【连读与弱读】【吞音与未发音词】，每板块 2~4 条以 ①②③ 开头的要点：\n"
        p += "英文原句：\(s.text)\n"
        if !s.zh.isEmpty { p += "中文意思参考：\(s.zh)\n" }
        p += "本地已标音变：\(chg.isEmpty ? "无" : chg)\n"
        p += "特别要求：【连读与弱读】要给出具体哪两个词连读、怎么连；【吞音与未发音词】专门点出字幕里写出来但演员嘴里弱读吞掉、几乎听不见的词或字母（如 of→/ə/、and→/n/、h 脱落、不发音字母），让学习者知道为什么听不出字幕里的那个词。"
        return p
    }


    private static func renumberBulletsInPlace(_ body: String) -> String {
        let pattern = #"^\s*[①②③④⑤⑥⑦⑧⑨⑩]+\s*"#
        var idx = 0
        let outLines = body.components(separatedBy: "\n").map { ln -> String in
            let t = ln.trimmingCharacters(in: .whitespaces)
            guard t.range(of: pattern, options: .regularExpression) != nil else { return ln }
            let stripped = t.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
            let mark = idx < circled.count ? String(circled[idx]) : "\(idx + 1)."
            idx += 1
            return "\(mark) \(stripped)"
        }
        return outLines.joined(separator: "\n")
    }

    public static func parseLLMDeep(_ text: String, fallback: Sentence) -> [AISection] {
        let normText = text.replacingOccurrences(of: "\r\n", with: "\n")
        let allLines = normText.components(separatedBy: "\n")

        func stripMd(_ s: String) -> String {
            var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            t = t.replacingOccurrences(of: #"\*\*"#, with: "", options: .regularExpression)
            t = t.replacingOccurrences(of: #"^#{1,4}\s*"#, with: "", options: .regularExpression)
            return t.trimmingCharacters(in: .whitespaces)
        }

        var buckets: [[String]] = [[], [], []]
        var current = -1
        for rawLn in allLines {
            let ln = stripMd(rawLn)
            if ln.isEmpty { continue }
            // 标题行判定（含关键词且较短，不以 ① 列表符号开头）
            if ln.count <= 40 && !ln.hasPrefix("①") && !ln.hasPrefix("②") && !ln.hasPrefix("③") && !ln.hasPrefix("1.") {
                if ln.contains("语法") { current = 0; continue }
                if ln.contains("连读") || ln.contains("弱读") { current = 1; continue }
                if ln.contains("吞音") || ln.contains("未发音") { current = 2; continue }
            }
            if current >= 0 { buckets[current].append(ln) }
        }
        let local = localSections(s: fallback)
        var out: [AISection] = []
        for i in 0..<3 {
            let body = buckets[i].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(AISection(h: headers[i], t: body.count >= 12 ? renumberBulletsInPlace(body) : local[i].t))
        }
        return out
    }
}
