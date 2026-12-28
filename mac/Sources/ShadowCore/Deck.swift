import Foundation

// MARK: - 内置 Anki 词库（721 词条 + 词形索引 + 词根词缀）

public struct RootPart: Equatable {
    public var part: String
    public var gloss: String
    public var kind: String
}

public struct DeckEntry {
    public var zh = "", p = "", d = "", ps = "", m = "", wk = ""
    public var fx = false, na = false
    public var r: [RootPart] = []
    public var s: [String] = []
}

public final class Deck {
    public var entries = 0, withRoots = 0
    public private(set) var words: [String: DeckEntry] = [:]
    public private(set) var idx: [String: String] = [:]
    public private(set) var note: [String: String] = [:]

    public init() {}

    public func entryByKey(_ key: String) -> DeckEntry? { words[key] }

    @discardableResult
    public func parse(jsonData: Data) -> Bool {
        guard let root = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any] else { return false }
        let meta = root["meta"] as? [String: Any]
        if let m = root["idx"] as? [String: Any] {
            for (k, v) in m where v is String { idx[k] = v as? String }
        }
        if let m = root["note"] as? [String: Any] {
            for (k, v) in m where v is String { note[k] = v as? String }
        }
        var actualRoots = 0
        if let wm = root["words"] as? [String: Any] {
            for (k, v) in wm {
                guard let w = v as? [String: Any] else { continue }
                var e = DeckEntry()
                e.zh = (w["zh"] as? String) ?? ""
                e.p = (w["p"] as? String) ?? ""
                e.d = (w["d"] as? String) ?? ""
                e.ps = (w["ps"] as? String) ?? ""
                e.m = (w["m"] as? String) ?? ""
                e.wk = (w["wk"] as? String) ?? ""
                e.fx = (w["fx"] as? Bool) ?? false
                e.na = (w["na"] as? Bool) ?? false
                if let rs = w["r"] as? [[Any]] {
                    e.r = rs.compactMap { ra in
                        guard !ra.isEmpty else { return nil }
                        let p0 = ra[0] as? String ?? ""
                        let g0 = ra.count > 1 ? (ra[1] as? String ?? "") : ""
                        let k0 = ra.count > 2 ? (ra[2] as? String ?? "") : ""
                        return RootPart(part: p0, gloss: g0, kind: k0)
                    }
                }
                e.s = (w["s"] as? [String]) ?? []
                words[k] = e
                if !e.r.isEmpty { actualRoots += 1 }
            }
        }
        entries = (meta?["entries"] as? Int) ?? words.count
        withRoots = actualRoots
        return !words.isEmpty
    }

    public static func loadBundled() -> Deck {
        let d = Deck()
        let url = Bundle.module.url(forResource: "anki_deck", withExtension: "json", subdirectory: nil)
            ?? Bundle.main.url(forResource: "anki_deck", withExtension: "json")
        if let url, let data = try? Data(contentsOf: url) { _ = d.parse(jsonData: data) }
        return d
    }
}

public struct WordInfo {
    public var raw: String
    public var key: String?
    public var e: DeckEntry?
    public var note: String
}

public enum WordResolver {
    public static func normWord(_ raw: String?) -> String {
        guard let raw else { return "" }
        let t = raw.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "`", with: "'")
        let chars = Array(t)
        func isWord(_ c: Character) -> Bool { (c >= "a" && c <= "z") || c == "'" }
        var a = 0, b = chars.count
        while a < b && !isWord(chars[a]) { a += 1 }
        while b > a && !isWord(chars[b - 1]) { b -= 1 }
        return a < b ? String(chars[a..<b]) : ""
    }

    private static func lookupKey(_ deck: Deck, _ form: String) -> String? {
        if form.isEmpty { return nil }
        if let k = deck.idx[form], deck.words[k] != nil { return k }
        if deck.words[form] != nil { return form }
        return nil
    }

    public static func resolve(_ deck: Deck, _ raw: String) -> WordInfo {
        let t = normWord(raw)
        if t.isEmpty { return WordInfo(raw: "", key: nil, e: nil, note: "") }
        if let direct = lookupKey(deck, t) {
            let n = deck.idx[t] != nil ? (deck.note[t] ?? "") : ""
            return WordInfo(raw: t, key: direct, e: deck.words[direct], note: n)
        }
        var cands: [String] = []
        if t.hasSuffix("'s") { cands.append(String(t.dropLast(2))) }
        if t.hasSuffix("ies") { cands.append(String(t.dropLast(3)) + "y") }
        if t.hasSuffix("es") { cands.append(String(t.dropLast(2))) }
        if t.hasSuffix("s") { cands.append(String(t.dropLast(1))) }
        if t.hasSuffix("ing") {
            let b = String(t.dropLast(3))
            cands.append(b); cands.append(b + "e")
            let bc = Array(b)
            if bc.count > 2 && bc[bc.count - 1] == bc[bc.count - 2] { cands.append(String(b.dropLast())) }
        }
        if t.hasSuffix("ed") {
            let b = String(t.dropLast(2))
            cands.append(b); cands.append(String(t.dropLast(1)))
            let bc = Array(b)
            if bc.count > 2 && bc[bc.count - 1] == bc[bc.count - 2] { cands.append(String(b.dropLast())) }
        }
        if t.hasSuffix("ly") { let b = String(t.dropLast(2)); cands.append(b); cands.append(b + "e") }
        if t.hasSuffix("er") { cands.append(String(t.dropLast(2))); cands.append(String(t.dropLast(1))) }
        for c in cands where !c.isEmpty {
            if let k = lookupKey(deck, c) {
                return WordInfo(raw: t, key: k, e: deck.words[k], note: "词形变化 → \(k)")
            }
        }
        return WordInfo(raw: t, key: nil, e: nil, note: "")
    }

    public static func zhShort(_ e: DeckEntry?) -> String {
        guard let e, !e.zh.isEmpty else { return "" }
        let z = e.zh.components(separatedBy: "；")[0].components(separatedBy: "，")[0]
        return z.count > 16 ? String(z.prefix(16)) : z
    }

    public static func posZh(_ e: DeckEntry?) -> String {
        guard let e else { return "" }
        if e.ps.hasPrefix("n.") { return "名词" }
        if e.ps.hasPrefix("v.") { return "动词" }
        if e.ps.hasPrefix("adj.") { return "形容词" }
        if e.ps.hasPrefix("adv.") { return "副词" }
        for p in e.r {
            if p.gloss.contains("名词后缀") { return "名词" }
            if p.gloss.contains("形容词后缀") { return "形容词" }
            if p.gloss.contains("副词后缀") { return "副词" }
            if p.gloss.contains("动词后缀") { return "动词" }
        }
        return ""
    }
}

// MARK: - AI 解析：本地 6 段单词卡 / 5 段整句卡、LLM 提示词与返回文本分段（与 TV AiTemplates 一致）

public struct AISection: Identifiable {
    public var id: String { h + t.prefix(20) }
    public let h: String
    public let t: String
}

public enum AiTemplates {
    public static let TAG_LOCAL = "LLM 未配置 · 本地模板输出"
    public static func tagLlm(_ model: String?) -> String {
        (model == nil || model?.isEmpty == true) ? "LLM 生成" : "LLM 生成 · \(model!)"
    }

    public static func wordSections(deck: Deck, info: WordInfo, ctxS: Sentence?, ctxSi: Int, ctxWi: Int) -> [AISection] {
        var out: [AISection] = []
        guard let e = info.e, !e.na else {
            let extra = !info.note.isEmpty ? "词形线索：\(info.note)。" : ""
            out.append(AISection(h: "① 词义与词形", t: "内置词库未收录「\(info.raw)」。\(extra)它可能是人名 / 地名、专业术语或新词形；结合原句语境理解，或让 LLM 给出构词拆解与例句。"))
            return out
        }
        var t1 = ""
        if !e.ps.isEmpty { t1 += "\(e.ps) " }
        t1 += e.zh.isEmpty ? "—" : e.zh
        if !e.p.isEmpty { t1 += "　/\(e.p)/" }
        if !info.note.isEmpty { t1 += "\n词形：\(info.note)" }
        if !e.wk.isEmpty { t1 += "\n弱读 / 语流：\(e.wk)" }
        out.append(AISection(h: "① 词义与读音", t: t1))

        if !e.r.isEmpty {
            var t2 = e.r.map { "\($0.part)：\($0.gloss)" }.joined(separator: "\n")
            t2 += "\n拆解：" + e.r.map { $0.part }.joined(separator: " + ")
            out.append(AISection(h: "② 词根词缀", t: t2))
        } else if e.fx {
            out.append(AISection(h: "② 词根词缀", t: "功能词不做词根拆解；它的难点不在词义，而在弱读与连读（见上条）。"))
        } else {
            out.append(AISection(h: "② 词根词缀", t: "规则词表里没有命中词根（基础词、借词、拟声词或专业术语常见）。可以整体当词块记，或让 LLM 补充词源。"))
        }

        if !e.m.isEmpty {
            out.append(AISection(h: "③ 记忆", t: e.m))
        } else {
            let head = info.key ?? info.raw
            var t3 = e.fx
                ? "功能词：不靠词根记，记它的弱读 / 连读与在句中的位置（如 \(head)）。"
                : "联想 / 词块记忆：把「\(head)」和词义「\(e.zh.isEmpty ? "—" : WordResolver.zhShort(e))」、一个常用搭配绑在一起记。"
            if !e.wk.isEmpty { t3 += "\n弱读 / 语流：\(e.wk)" }
            out.append(AISection(h: "③ 记忆", t: t3))
        }

        if !e.s.isEmpty {
            let t4 = e.s.map { sw -> String in
                let k = deck.idx[sw] ?? sw
                let se = deck.words[k]
                return sw + ((se != nil && !se!.zh.isEmpty) ? " — \(WordResolver.zhShort(se))" : "")
            }.joined(separator: "\n")
            out.append(AISection(h: "④ 同根 / 形近词", t: t4))
        } else {
            out.append(AISection(h: "④ 同根 / 形近词", t: "内置词库暂未给出同根 / 形近词扩展；可交给 LLM 补充同族词。"))
        }

        if let ctxS, !ctxS.words.isEmpty {
            let i = (0..<ctxS.words.count).contains(ctxWi) ? ctxWi : 0
            let prev = i > 0 ? ctxS.words[i - 1].w : ""
            let next = i < ctxS.words.count - 1 ? ctxS.words[i + 1].w : ""
            let cur = ctxS.words[i].w
            var t5 = "原句：\(ctxS.text)\n位置：第 \(ctxSi + 1) 句 · \(Fmt.fmtMs(ctxS.startMs))–\(Fmt.fmtMs(ctxS.endMs))"
            if !prev.isEmpty || !next.isEmpty {
                t5 += "\n搭配：… \(prev) 【\(cur)】 \(next) …"
                let pn = WordResolver.posZh(e)
                if !pn.isEmpty {
                    t5 += "　这里作\(pn)"
                    t5 += !prev.isEmpty ? "，紧跟「\(prev)」之后。" : "。"
                }
            }
            let tw = WordResolver.normWord(cur)
            var chg: [String] = []
            for c in ctxS.changes {
                let f = c.from.lowercased()
                if f.isEmpty { continue }
                let first = f.components(separatedBy: " ")[0]
                if f.contains(tw) || (!first.isEmpty && tw.contains(first)) {
                    chg.append("\(c.from)（\(c.type)：\(c.hint)）")
                }
            }
            if !chg.isEmpty { t5 += "\n此处音变：" + chg.joined(separator: "；") + " — 读到这个搭配时留意。" }
            out.append(AISection(h: "⑤ 在本文原句中的用法", t: t5))
        } else {
            out.append(AISection(h: "⑤ 在本文原句中的用法",
                t: "当前没有关联的原句语境（从生词本 / 词库直接查词）。进入跟读主屏后在句子里点词，可看到搭配、所在句时间轴与音变提示。"))
        }

        if e.fx {
            out.append(AISection(h: "⑥ 跟读提示", t: "轻读、短促、一带而过（约半拍），重音落在相邻实词上。"))
        } else {
            var t6 = "实词要重读、元音拉满；先用 0.8x 把重音位置读准，再回到 1.0x。"
            if let root = e.r.first(where: { $0.part.count >= 3 && !$0.gloss.contains("后缀") }) {
                t6 += "记住词根「\(root.part)」的读音，派生词重音常落回词根。"
            }
            out.append(AISection(h: "⑥ 跟读提示", t: t6))
        }
        return out
    }

    public static func sentSections(deck: Deck, s: Sentence, secWpm: Int) -> [AISection] {
        var gloss = ""
        for (i, w) in s.words.enumerated() {
            if i > 0 { gloss += " " }
            let r = WordResolver.resolve(deck, w.w)
            let z = r.e.map { WordResolver.zhShort($0) } ?? ""
            gloss += w.w + (z.isEmpty ? "" : "(\(z))")
        }
        let out1 = "\(s.text)\n逐词：\(gloss)\n（逐词直译由内置词库拼接，只帮助抓大意，不是通顺译文）"

        let chunks = s.chunks.isEmpty ? [s.text] : s.chunks
        let t2 = chunks.enumerated().map { idx, c in
            "\(idx + 1). \(c)" + (c.count > 44 ? "（较长，可按逗号再拆）" : "")
        }.joined(separator: "\n")

        var seen = Set<String>()
        var keys: [WordInfo] = []
        for w in s.words {
            let r = WordResolver.resolve(deck, w.w)
            if let e = r.e, !e.fx, let k = r.key, !seen.contains(k) {
                seen.insert(k); keys.append(r)
            }
        }
        let t3: String
        if keys.isEmpty {
            t3 = "本句以功能词 / 基础词为主，没有可拆词根的关键词；跟读时把重音放在实词上，功能词轻读带过。"
        } else {
            t3 = keys.prefix(6).map { r -> String in
                var s = r.raw
                if let e = r.e {
                    if !e.p.isEmpty { s += " /\(e.p)/" }
                    s += " — \(e.zh)"
                    if !e.r.isEmpty { s += "　[" + e.r.map { $0.part }.joined(separator: " + ") + "]" }
                }
                return s
            }.joined(separator: "\n")
        }

        let t4 = s.changes.isEmpty
            ? "本句没有预标音变；按意群平稳读出即可。"
            : s.changes.map { "\($0.from) → \($0.type)：\($0.hint)" }.joined(separator: "\n")

        var t5 = "语速 \(secWpm > 0 ? String(secWpm) : "—") wpm，句长 \(s.words.count) 词 / \(String(format: "%.1f", Double(s.durMs) / 1000.0)) 秒。"
        t5 += secWpm >= 165 ? " 偏快：先用 0.8x 跟 2 遍，再回 1.0x。" : " 中等语速：先按意群停顿读顺，再连起来。"
        t5 += " 实词重读、功能词弱读；陈述句句尾降调收住。"

        return [
            AISection(h: "① 整句与逐词直译", t: out1),
            AISection(h: "② 意群切分（跟读时按块换气）", t: t2),
            AISection(h: "③ 关键词（词根 / 记忆）", t: t3),
            AISection(h: "④ 语流音变（真实字幕预标）", t: t4),
            AISection(h: "⑤ 跟读建议", t: t5)
        ]
    }

    public static func wordPrompt(info: WordInfo) -> String {
        let e = info.e ?? DeckEntry()
        let key = info.key ?? info.raw
        var b = "你是鹦鹉跟读的英语讲解助手。请用简体中文、口语化、克制（不超过 160 字），按 5 点讲解这个单词："
            + "①词义与词性 ②词根词缀 ③记忆方法 ④在句子中的用法 ⑤跟读提示（重读 / 弱读）。不评分、不排名。\n"
            + "单词：\(info.raw)（原形 \(key)）"
        if !e.p.isEmpty { b += "　音标 /\(e.p)/" }
        if !e.ps.isEmpty { b += "　词性 \(e.ps)" }
        b += "\n词典释义：\(e.zh.isEmpty ? "（内置词库未收录）" : e.zh)"
        b += "\n内置拆解：" + (e.r.isEmpty ? "无" : e.r.map { "\($0.part)(\($0.gloss))" }.joined(separator: " + "))
        b += "\n学习者水平：B1（TED 语料）"
        return b
    }

    public static func wordPromptWithContext(info: WordInfo, ctxS: Sentence?) -> String {
        var p = wordPrompt(info: info)
        if let ctxS {
            // 在原句行后插入所在句
            let target = "所在原句：" + ctxS.text + "\n"
            if let range = p.range(of: "学习者水平：") {
                p.insert(contentsOf: target, at: range.lowerBound)
            }
        }
        return p
    }

    public static func sentPrompt(s: Sentence) -> String {
        let tl = s.words.map { "\($0.w)@\($0.t)ms" }.joined(separator: " ")
        let chg = s.changes.map { "\($0.from)→\($0.type)" }.joined(separator: "；")
        return "你是鹦鹉跟读的英语讲解助手。请用简体中文、口语化、克制（不超过 220 字），按 5 点讲解这句话："
            + "①逐词直译（只求抓大意）②意群切分 ③关键词（词根词缀 / 记忆点）④语流音变 ⑤跟读建议。不评分、不排名。\n"
            + "句子：" + s.text + "\n词级时间轴：" + tl + "\n显式音变：" + (chg.isEmpty ? "无" : chg)
            + "\n学习者水平：B1（TED 语料）"
    }

    private static let wordLlmH6 = ["① 词义与读音", "② 词根词缀", "③ 记忆", "④ 同根 / 形近词", "⑤ 在本文原句中的用法", "⑥ 跟读提示"]
    private static let wordLlmH5 = ["① 词义与读音", "② 词根词缀", "③ 记忆", "④ 在本文原句中的用法", "⑤ 跟读提示"]
    private static let sentLlmH5 = ["① 整句与逐词直译", "② 意群切分", "③ 关键词", "④ 语流音变", "⑤ 跟读建议"]

    public static func splitLlm(word: Bool, text: String) -> [AISection] {
        var norm = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if norm.isEmpty { return [] }
        // 同一行多个 ①② 时切开
        let markers = Array("①②③④⑤⑥⑦⑧⑨⑩")
        var inserted = ""
        for ch in norm {
            if markers.contains(ch), !inserted.hasSuffix("\n") { inserted.append("\n") }
            inserted.append(ch)
        }
        norm = inserted
        let markerRegex = try? NSRegularExpression(pattern: #"^\s*(?:[①②③④⑤⑥⑦⑧⑨⑩]|[1-9]\s*[.、．)）:：]|[（(]\s*[1-9]\s*[)）]|[一二三四五六七八九十]\s*[、.．]|[-*•·]\s+)\s*"#)

        func cleanMd(_ s: String) -> String {
            var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            t = t.replacingOccurrences(of: #"^[\s*_`#>]+"#, with: "", options: .regularExpression)
            t = t.replacingOccurrences(of: #"[\s*_`]+$"#, with: "", options: .regularExpression)
            return t.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func stripTitle(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespaces)
            let chars = Array(t)
            for i in 0..<min(18, chars.count) where chars[i] == "：" || chars[i] == ":" {
                if i > 0 {
                    let label = String(chars[..<i]).replacingOccurrences(of: #"[*_`\s]+"#, with: "", options: .regularExpression)
                    if label.count <= 12, label.range(of: #"[，。；,;]"#, options: .regularExpression) == nil {
                        let rest = cleanMd(String(chars[(i + 1)...]))
                        if !rest.isEmpty { return rest }
                    }
                }
                break
            }
            return t
        }

        var bodies: [String] = []
        var sawMarker = false
        for rawLine in norm.components(separatedBy: "\n") {
            let line = cleanMd(rawLine)
            if line.isEmpty { continue }
            if let m = markerRegex?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
               let r = Range(m.range, in: line) {
                sawMarker = true
                bodies.append(stripTitle(cleanMd(String(line[r.upperBound...]))))
            } else if bodies.isEmpty {
                bodies.append(line)
            } else {
                bodies[bodies.count - 1] += "\n" + line
            }
        }
        if bodies.isEmpty { return [AISection(h: wordLlmH5[0], t: norm)] }
        if !sawMarker && bodies.count > 1 {
            return [AISection(h: wordLlmH5[0], t: bodies.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))]
        }
        let hs = word ? (bodies.count >= 6 ? wordLlmH6 : wordLlmH5) : sentLlmH5
        let n = bodies.count, slots = min(n, hs.count)
        var out: [AISection] = []
        for i in 0..<slots {
            var body = bodies[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if i == slots - 1 && n > hs.count {
                for k in hs.count..<n {
                    let extra = bodies[k].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !extra.isEmpty { body += (body.isEmpty ? "" : "\n") + extra }
                }
            }
            out.append(AISection(h: hs[i], t: body))
        }
        return out
    }
}
