import Foundation

/// 词级时间戳输入（来自 Parakeet CoreML ASR、macOS Speech 或 YouTube ASR 字幕）。
public struct NativeWordToken: Equatable, Sendable {
    public var text: String
    public var startMs: Int
    public var endMs: Int

    public init(text: String, startMs: Int, endMs: Int) {
        self.text = text
        self.startMs = startMs
        self.endMs = endMs
    }
}

/// 带起止时间轴的原始句段（来自 SRT / VTT / TTS / 字幕事件）。
public struct NativeTimedSentence: Equatable {
    public var text: String
    public var startMs: Int
    public var endMs: Int
    public var zh: String
    public var words: [WordItem]?

    public init(text: String, startMs: Int, endMs: Int, zh: String = "", words: [WordItem]? = nil) {
        self.text = text
        self.startMs = startMs
        self.endMs = endMs
        self.zh = zh
        self.words = words
    }
}

/// 原生字幕解析、整句切分、词级对齐、音变/语块标注、WPM/CEFR 分级与小节装配引擎。
/// 完整替代 Python `subtitle_pipeline.py` 与 `fetch_youtube_corpus.py` 中的纯算法层。
public enum NativeSubtitlePipeline {
    private static let abbrev: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "st", "vs", "etc", "jr", "sr",
        "u.s", "u.k", "a.m", "p.m", "e.g", "i.e", "no", "vol", "fig", "approx",
        "dept", "univ", "inc", "ltd", "corp", "co", "jan", "feb", "mar", "apr",
        "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec", "ph.d", "m.d",
    ]

    private static let reducedMap: [String: (String, String)] = [
        "gonna": ("缩略", "going to → gonna"),
        "wanna": ("缩略", "want to → wanna"),
        "gotta": ("缩略", "got to → gotta"),
        "lemme": ("缩略", "let me → lemme"),
        "dunno": ("省音", "don't know → dunno"),
        "kinda": ("缩略", "kind of → kinda"),
        "sorta": ("缩略", "sort of → sorta"),
    ]

    private static let flapWords: Set<String> = [
        "water", "better", "little", "letter", "city", "matter",
        "pretty", "party", "later", "getting",
    ]

    private static let weakFuncWords: Set<String> = ["to", "and", "of", "for", "can", "the"]

    private static let commonChunks: [String] = [
        "turns out", "a lot of", "you know", "i think", "the way", "want to", "going to",
        "in fact", "at least", "kind of", "i mean", "so that", "of course", "as well",
        "a way", "the thing is", "you have to", "i want to", "i don't know",
    ]

    // MARK: - 文本清洗与规范化

    public static func normalizeWord(_ raw: String) -> String {
        let s = raw.precomposedStringWithCompatibilityMapping
            .lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
        return String(s.unicodeScalars.filter { sc in
            (sc.value >= 97 && sc.value <= 122) || (sc.value >= 48 && sc.value <= 57) || sc.value == 39
        })
    }

    public static func cleanText(_ raw: String) -> String {
        var t = raw
        t = t.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "♪", with: " ")
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if t.range(of: #"[\u3000-\u9fff\uac00-\ud7af\u3040-\u30ff]"#, options: .regularExpression) != nil {
            return ""
        }
        if t.range(of: #"(?i)\b(transcriber|reviewer|proofreader|subtitles?\s+by)\s*:"#, options: .regularExpression) != nil {
            return ""
        }
        let ascii = String(t.unicodeScalars.map { sc -> Character in
            if sc.value >= 32 && sc.value < 127 { return Character(sc) }
            if sc == "’" || sc == "‘" { return "'" }
            if sc == "“" || sc == "”" { return "\"" }
            if sc == "–" || sc == "—" { return "-" }
            return " "
        })
        return ascii.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func editDistanceLE1(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let ca = Array(a), cb = Array(b)
        let la = ca.count, lb = cb.count
        if abs(la - lb) > 1 { return false }
        if la == lb {
            var diffs: [Int] = []
            for i in 0..<la where ca[i] != cb[i] {
                diffs.append(i)
                if diffs.count > 2 { return false }
            }
            if diffs.count <= 1 { return true }
            return diffs[1] == diffs[0] + 1 && ca[diffs[0]] == cb[diffs[1]] && ca[diffs[1]] == cb[diffs[0]]
        }
        let short = la < lb ? ca : cb
        let long = la < lb ? cb : ca
        var i = 0, j = 0, skipped = false
        while i < short.count && j < long.count {
            if short[i] == long[j] {
                i += 1; j += 1
            } else if skipped {
                return false
            } else {
                skipped = true; j += 1
            }
        }
        return true
    }

    // MARK: - SRT / WebVTT 解析

    public static func parseTimestampMs(_ ts: String) -> Int {
        let s = ts.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        let parts = s.split(separator: ":")
        let h: Int
        let m: Int
        let secPart: String
        if parts.count == 3 {
            h = Int(parts[0]) ?? 0; m = Int(parts[1]) ?? 0; secPart = String(parts[2])
        } else if parts.count == 2 {
            h = 0; m = Int(parts[0]) ?? 0; secPart = String(parts[1])
        } else {
            return 0
        }
        let sec: Int
        let ms: Int
        if let dot = secPart.firstIndex(of: ".") {
            sec = Int(secPart[..<dot]) ?? 0
            let frac = String(secPart[secPart.index(after: dot)...])
            let padded = (frac + "000").prefix(3)
            ms = Int(padded) ?? 0
        } else {
            sec = Int(secPart) ?? 0; ms = 0
        }
        return (h * 3600 + m * 60 + sec) * 1000 + ms
    }

    public static func parseSRT(_ raw: String) -> [NativeTimedSentence] {
        var s = raw
        if s.hasPrefix("\u{FEFF}") { s.removeFirst() }
        s = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        s = s.replacingOccurrences(of: #"^WEBVTT[^\n]*\n"#, with: "", options: .regularExpression)

        let blocks = s.components(separatedBy: "\n\n")
        let pattern = #"((?:\d{1,2}:)?\d{1,2}:\d{1,2}[.,]\d{1,3})\s*-->\s*((?:\d{1,2}:)?\d{1,2}:\d{1,2}[.,]\d{1,3})"#
        guard let timeRe = try? NSRegularExpression(pattern: pattern) else { return [] }

        var rawItems: [NativeTimedSentence] = []
        for b in blocks {
            let lines = b.split(separator: "\n", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            let upper0 = lines[0].uppercased()
            if upper0.hasPrefix("NOTE") || upper0.hasPrefix("STYLE") || upper0.hasPrefix("REGION") { continue }

            var tIdx = -1
            var st = 0
            var en = 0
            for i in 0..<min(3, lines.count) {
                let ln = lines[i]
                let ns = ln as NSString
                if let m = timeRe.firstMatch(in: ln, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges >= 3 {
                    tIdx = i
                    st = parseTimestampMs(ns.substring(with: m.range(at: 1)))
                    en = parseTimestampMs(ns.substring(with: m.range(at: 2)))
                    break
                }
            }
            guard tIdx >= 0, en > st else { continue }

            var textLines: [String] = []
            for ln in lines[(tIdx + 1)...] {
                let clean = ln
                    .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: "&amp;", with: "&")
                    .replacingOccurrences(of: "&lt;", with: "<")
                    .replacingOccurrences(of: "&gt;", with: ">")
                    .replacingOccurrences(of: "&quot;", with: "\"")
                    .replacingOccurrences(of: "&#39;", with: "'")
                    .replacingOccurrences(of: "&nbsp;", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { textLines.append(clean) }
            }
            var text = textLines.joined(separator: " ")
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            text = text.replacingOccurrences(of: #"^[-–—]\s+"#, with: "", options: .regularExpression)
            if !text.isEmpty {
                rawItems.append(NativeTimedSentence(text: text, startMs: st, endMs: en))
            }
        }
        rawItems.sort { $0.startMs < $1.startMs }
        var merged: [NativeTimedSentence] = []
        for item in rawItems {
            if var last = merged.last, item.startMs < last.endMs {
                last.endMs = max(last.endMs, item.endMs)
                if !last.text.contains(item.text) {
                    last.text = (last.text + " " + item.text).trimmingCharacters(in: .whitespaces)
                }
                merged[merged.count - 1] = last
            } else {
                merged.append(item)
            }
        }
        return merged
    }

    // MARK: - 纯文本分句

    public static func splitPlainSentences(_ raw: String) -> [String] {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        text = text.replacingOccurrences(of: #"[#>*`]+"#, with: " ", options: .regularExpression)
        let paras = text.components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard let sentRe = try? NSRegularExpression(pattern: #"[^.!?]+[.!?]+["”’\)]*|[^.!?]+$"#) else {
            return paras
        }
        var candidates: [String] = []
        for p in paras {
            let ns = p as NSString
            let matches = sentRe.matches(in: p, range: NSRange(location: 0, length: ns.length))
            var buf = ""
            for m in matches {
                let part = ns.substring(with: m.range).trimmingCharacters(in: .whitespaces)
                guard !part.isEmpty else { continue }
                let lastTok = (part.split(separator: " ").last.map(String.init) ?? "")
                    .lowercased()
                    .trimmingCharacters(in: CharacterSet(charactersIn: ".\"”’"))
                let prevNoSpace = !buf.isEmpty && buf.hasSuffix(".") && part.count <= 2 && part.hasSuffix(".")
                buf = buf.isEmpty ? part : (prevNoSpace ? (buf + part) : (buf + " " + part))
                let isInitial = lastTok.count == 1 && (lastTok.first?.isLetter == true) && part.hasSuffix(".")
                if abbrev.contains(lastTok) || isInitial { continue }
                candidates.append(buf)
                buf = ""
            }
            if !buf.isEmpty { candidates.append(buf) }
        }

        var cleaned: [String] = []
        var buf = ""
        for c in candidates {
            buf = buf.isEmpty ? c : (buf + " " + c)
            let words = buf.split(separator: " ")
            if words.count >= 3 && buf.range(of: #"[.!?]["”’\)]?$"#, options: .regularExpression) != nil {
                cleaned.append(buf)
                buf = ""
            }
        }
        if !buf.isEmpty {
            if !cleaned.isEmpty && buf.split(separator: " ").count < 4 {
                cleaned[cleaned.count - 1] += " " + buf
            } else {
                cleaned.append(buf)
            }
        }

        // 超长句（>38 词）在逗号/连词处二次切分
        var final: [String] = []
        let conj: Set<String> = ["and", "but", "so", "because", "which"]
        for s in cleaned {
            let ws = s.split(separator: " ").map(String.init)
            if ws.count <= 38 {
                final.append(s)
                continue
            }
            var chunks: [String] = []
            var cur: [String] = []
            for w in ws {
                cur.append(w)
                if cur.count >= 16 && (w.hasSuffix(",") || conj.contains(w.lowercased())) {
                    chunks.append(cur.joined(separator: " "))
                    cur = []
                }
            }
            if !cur.isEmpty {
                if !chunks.isEmpty && cur.count < 5 {
                    chunks[chunks.count - 1] += " " + cur.joined(separator: " ")
                } else {
                    chunks.append(cur.joined(separator: " "))
                }
            }
            final.append(contentsOf: chunks)
        }
        return final
    }

    // MARK: - 词级时间、音变与语块

    public static func buildTimedWords(text: String, startMs: Int, endMs: Int) -> [WordItem] {
        let parts = text.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !parts.isEmpty else { return [] }
        let span = max(120, endMs - startMs)
        let weights = parts.map { max(1, $0.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count) }
        let tot = max(1, weights.reduce(0, +))
        var acc = 0
        var out: [WordItem] = []
        for (p, w) in zip(parts, weights) {
            let rel = max(0, min(span - 20, Int(Double(span) * Double(acc) / Double(tot))))
            acc += w
            out.append(WordItem(w: p, t: rel))
        }
        return out
    }

    public static func detectChanges(words: [WordItem]) -> [ChangeItem] {
        var changed: [ChangeItem] = []
        let low = words.map { normalizeWord($0.w) }
        var i = 0
        let assimilation: Set<String> = ["did you", "would you", "got you", "don't you", "met you", "could you", "should you"]
        let plosion: Set<String> = ["good day", "hot dog", "next day", "last night", "sit down", "ask me", "right now"]
        let hDrop: Set<String> = ["tell him", "give her", "told her", "with him", "ask him", "call her"]
        let vowels: Set<Character> = ["a", "e", "i", "o", "u"]
        let nonCons: Set<Character> = ["a", "e", "i", "o", "u", "w", "y"]

        while i < low.count {
            let w = low[i]
            if let hit = reducedMap[w] {
                changed.append(ChangeItem(type: hit.0, from: words[i].w, to: "", hint: hit.1))
                i += 1
                continue
            }
            if i + 1 < low.count {
                let pair = w + " " + low[i + 1]
                if assimilation.contains(pair) {
                    changed.append(ChangeItem(type: "同化", from: pair, to: "", hint: "\(pair) → 连成一团（didja / wouldja / gotcha）"))
                    i += 2; continue
                }
                if plosion.contains(pair) {
                    changed.append(ChangeItem(type: "失去爆破", from: pair, to: "", hint: "前词词尾只做口型、不爆破"))
                    i += 2; continue
                }
                if hDrop.contains(pair) {
                    changed.append(ChangeItem(type: "h 脱落", from: pair, to: "", hint: "h 不发音，两词粘连"))
                    i += 2; continue
                }
                if (w == "want" || w == "going") && low[i + 1] == "to" {
                    changed.append(ChangeItem(type: "缩略", from: pair, to: "", hint: "\(pair) → wanna / gonna"))
                    i += 2; continue
                }
                let prevLetters = words[i].w.lowercased().filter { $0 >= "a" && $0 <= "z" }
                let nextLetters = words[i + 1].w.lowercased().filter { $0 >= "a" && $0 <= "z" }
                if let pLast = prevLetters.last, let nFirst = nextLetters.first,
                   !nonCons.contains(pLast), vowels.contains(nFirst),
                   changed.count < 4, w != "i" {
                    changed.append(ChangeItem(type: "连读", from: "\(words[i].w) \(words[i + 1].w)", to: "", hint: "辅音 + 元音连读，中间不要断开"))
                    i += 2; continue
                }
            }
            if flapWords.contains(w) {
                changed.append(ChangeItem(type: "闪音", from: words[i].w, to: "", hint: "t → 轻快的 d（water → wader）"))
                i += 1; continue
            }
            if weakFuncWords.contains(w) && i > 0 && changed.count < 4 {
                changed.append(ChangeItem(type: "弱读", from: words[i].w, to: "", hint: "\(w) 弱读成 /ə/ 一带而过，轻而快"))
                i += 1; continue
            }
            i += 1
        }

        var seen = Set<String>()
        var out: [ChangeItem] = []
        for c in changed {
            let k = c.type + "|" + c.from
            if seen.insert(k).inserted {
                out.append(c)
                if out.count >= 5 { break }
            }
        }
        return out
    }

    public static func extractChunks(text: String, maxChunks: Int = 2) -> [String] {
        let raw = text.split(separator: " ").map(String.init).filter { !normalizeWord($0).isEmpty }
        guard !raw.isEmpty else { return [] }
        let low = raw.map { normalizeWord($0) }
        var chunks: [String] = []
        let trimChars = CharacterSet(charactersIn: ".,!?;:")

        for phrase in commonChunks {
            let parts = phrase.split(separator: " ").map(String.init)
            if low.count >= parts.count {
                for i in 0...(low.count - parts.count) {
                    if Array(low[i..<(i + parts.count)]) == parts {
                        let seg = raw[i..<(i + parts.count)].map { $0.trimmingCharacters(in: trimChars) }.joined(separator: " ")
                        if seg.count >= 6 { chunks.append(seg) }
                        break
                    }
                }
            }
            if chunks.count >= maxChunks { break }
        }
        if chunks.isEmpty {
            let n = min(max(3, min(5, raw.count)), raw.count)
            chunks.append(raw.prefix(n).map { $0.trimmingCharacters(in: trimChars) }.joined(separator: " "))
        }
        var seen = Set<String>()
        var out: [String] = []
        for c in chunks {
            let k = c.lowercased()
            if seen.insert(k).inserted { out.append(c) }
            if out.count >= maxChunks { break }
        }
        return out
    }

    // MARK: - 统计、难度分级与课程装配

    public static func estimateWPMAndLevel(sentences: [Sentence]) -> (wpm: Int, level: String, basis: String) {
        guard !sentences.isEmpty else { return (120, "B1", "120 wpm · 长词 0% · 0.0 词/句") }
        let words = sentences.flatMap { $0.text.split(separator: " ").map { normalizeWord(String($0)) }.filter { !$0.isEmpty } }
        let n = words.count
        let longN = words.filter { $0.count >= 8 }.count
        let longPct = n > 0 ? Double(longN) / Double(n) : 0.0
        let avgWords = Double(n) / Double(max(1, sentences.count))
        let spanMs = max(1000, (sentences.last?.endMs ?? 1000) - (sentences.first?.startMs ?? 0))
        let rawWPM = Int((Double(n) / (Double(spanMs) / 60000.0)).rounded())
        let wpm = max(40, min(300, rawWPM))

        let a = wpm < 125 ? 0 : (wpm < 145 ? 1 : (wpm < 165 ? 2 : 3))
        let b = longPct < 0.10 ? 0 : (longPct < 0.16 ? 1 : (longPct < 0.22 ? 2 : 3))
        let c = avgWords < 11 ? 0 : (avgWords < 15 ? 1 : (avgWords < 19 ? 2 : 3))
        let score = Double(a + b + c) / 3.0
        let lv = score < 0.5 ? "A2" : (score < 1.5 ? "B1" : (score < 2.5 ? "B2" : "C1"))
        let basis = String(format: "%d wpm · 长词 %d%% · %.1f 词/句", wpm, Int((longPct * 100).rounded()), avgWords)
        return (wpm, lv, basis)
    }

    public static func formatMMSS(_ ms: Int) -> String {
        let s = max(0, Int((Double(ms) / 1000.0).rounded()))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 把带精确时间轴的句子列表装配成完整 `Video`（含词级时间、音变、语块、自动分节与难度估算）。
    public static func assembleVideo(vid: String, title: String, channel: String,
                                     timedSentences: [NativeTimedSentence],
                                     captionsKind: String,
                                     audioSource: String = "local",
                                     durationSecOverride: Int = 0) -> Video? {
        var sents: [Sentence] = []
        var prevEnd = 0
        for (idx, item) in timedSentences.enumerated() {
            let txt = item.text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !txt.isEmpty else { continue }
            let st = max(prevEnd, max(0, item.startMs))
            var en = max(st + 120, item.endMs)
            // 若下一句起点更近，严禁把本句硬拉长侵入下一句（防止短句把下句整体推偏）
            if idx + 1 < timedSentences.count {
                let nextSt = timedSentences[idx + 1].startMs
                if nextSt > st && en > nextSt {
                    en = max(st + 80, min(en, nextSt))
                }
            }
            let dur = max(1, en - st)
            let words = (item.words != nil && !(item.words ?? []).isEmpty)
                ? item.words!
                : buildTimedWords(text: txt, startMs: st, endMs: en)
            let changes = detectChanges(words: words)
            let chunks = extractChunks(text: txt)
            sents.append(Sentence(
                text: txt, startMs: st, endMs: en, durMs: dur,
                words: words, changes: changes, chunks: chunks, zh: item.zh
            ))
            prevEnd = en
        }
        guard !sents.isEmpty else { return nil }

        // 按约 45 秒或 6 句切分小节，最长不超过 90 秒
        var grouped: [[Sentence]] = []
        var cur: [Sentence] = []
        for s in sents {
            let span = cur.isEmpty ? 0 : (s.endMs - cur[0].startMs)
            if !cur.isEmpty && (cur.count >= 6 || span >= 45_000 || (s.endMs - cur[0].startMs) > 90_000) {
                grouped.append(cur)
                cur = []
            }
            cur.append(s)
        }
        if !cur.isEmpty { grouped.append(cur) }

        // 合并超短首节或末节，避免碎节
        if grouped.count >= 2 {
            let firstSpan = (grouped[0].last?.endMs ?? 0) - (grouped[0].first?.startMs ?? 0)
            if grouped[0].count <= 2 && firstSpan < 12_000 {
                grouped[1].insert(contentsOf: grouped[0], at: 0)
                grouped.removeFirst()
            }
        }
        if grouped.count >= 2 {
            let lastIdx = grouped.count - 1
            let lastSpan = (grouped[lastIdx].last?.endMs ?? 0) - (grouped[lastIdx].first?.startMs ?? 0)
            if grouped[lastIdx].count <= 2 && lastSpan < 12_000 {
                grouped[lastIdx - 1].append(contentsOf: grouped[lastIdx])
                grouped.removeLast()
            }
        }

        var sections: [CourseSection] = []
        for (idx, grp) in grouped.enumerated() {
            let n = idx + 1
            let st0 = grp.first?.startMs ?? 0
            let en0 = max(st0 + 500, grp.last?.endMs ?? (st0 + 500))
            let stat = estimateWPMAndLevel(sentences: grp)
            let diff = stat.wpm >= 160 ? "难" : "易"
            let changeTypes = Array(Set(grp.flatMap { $0.changes.map(\.type) })).sorted()
            sections.append(CourseSection(
                id: String(format: "%@-%02d", vid, n),
                n: n,
                startMs: st0,
                endMs: en0,
                startLabel: formatMMSS(st0),
                endLabel: formatMMSS(en0),
                durationSec: (Double(en0 - st0) / 100.0).rounded() / 10.0,
                sentenceCount: grp.count,
                wpm: stat.wpm,
                level: stat.level,
                levelBasis: stat.basis,
                difficulty: diff,
                changes: changeTypes,
                sentences: grp
            ))
        }

        let overall = estimateWPMAndLevel(sentences: sents)
        let durSec = max(durationSecOverride, max(1, ((sents.last?.endMs ?? 1000) + 600) / 1000))
        return Video(
            id: vid,
            videoId: vid,
            title: title,
            titleFull: title,
            speaker: "",
            channel: channel,
            duration: formatMMSS(durSec * 1000),
            durationSec: durSec,
            viewsLabel: "",
            uploadDate: "",
            category: "本地导入",
            level: overall.level,
            wpm: overall.wpm,
            topic: "自定义学习",
            topics: ["自定义学习"],
            thumbnail: "",
            captionsKind: captionsKind,
            levelBasis: overall.basis,
            totalSentences: sents.count,
            totalSections: sections.count,
            audioSource: audioSource,
            audioPlayable: true,
            sections: sections,
            restSections: [],
            customUrl: "",
            captionVersion: 2,
            chapters: [],
            noOriginalVideo: audioSource == "tts"
        )
    }

    private static let starterWords: Set<String> = [
        "so", "but", "now", "well", "actually", "because", "however", "basically", "honestly", "anyway", "then",
    ]

    /// 把 ASR 词级序列（Parakeet CoreML / macOS Speech / 强对齐器）经论文级五步修复、
    /// 标点+起句词护栏（或可选 LLM 词索引复核）自然分句、间隙约束非对称裁剪与波谷/过零点吸附装配成完整 `Video`。
    public static func assembleFromWordTokens(vid: String, title: String, channel: String,
                                              tokens: [NativeWordToken],
                                              captionsKind: String,
                                              audioSource: String = "local",
                                              durationSecOverride: Int = 0,
                                              samples: [Float]? = nil,
                                              sampleRate: Int = 16_000,
                                              biasOffsetMs: Int = 0,
                                              llmBreakRanges: [(startIdx: Int, endIdx: Int)]? = nil) -> Video? {
        let inferredDurMs: Int = {
            let wavDur = (samples?.isEmpty == false)
                ? Int((Double(samples!.count) * 1000.0 / Double(max(8_000, sampleRate))).rounded())
                : 0
            let maxTokEnd = tokens.map(\.endMs).max() ?? 0
            return max(wavDur, max(durationSecOverride * 1000, maxTokEnd))
        }()

        // 1) 论文级五步时间戳修复（偏差扣除、越界钳制、<50ms 静音确认幻觉剔除、单调性修复、零时长碰撞修复）
        let sorted = AlignmentRefinement.repairAlignedTokens(
            tokens: tokens,
            audioDurMs: inferredDurMs,
            biasOffsetMs: biasOffsetMs,
            minWordDurMs: 40,
            dropShortArtifactMs: 50,
            samples: samples,
            sampleRate: sampleRate
        )
        guard !sorted.isEmpty else { return nil }

        // 2) 自然句分组：优先采用校验通过的 LLM 词索引断句（零时间轴伪造），否则走标点 + 停顿 + 起句词护栏
        var groups: [[NativeWordToken]] = []
        if let ranges = llmBreakRanges, !ranges.isEmpty {
            var cursor = 0
            var validGroups: [[NativeWordToken]] = []
            for r in ranges {
                let s = max(cursor, min(sorted.count, r.startIdx))
                let e = max(s, min(sorted.count, r.endIdx))
                if e > s {
                    validGroups.append(Array(sorted[s..<e]))
                    cursor = e
                }
            }
            if cursor < sorted.count {
                if !validGroups.isEmpty {
                    validGroups[validGroups.count - 1].append(contentsOf: sorted[cursor...])
                } else {
                    validGroups.append(Array(sorted[cursor...]))
                }
            }
            if !validGroups.isEmpty {
                groups = validGroups
            }
        }

        if groups.isEmpty {
            var cur: [NativeWordToken] = []

            func isHardSentenceEnd(_ w: String) -> Bool {
                let trimmed = w.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’)]}"))
                guard let last = trimmed.last else { return false }
                if last == "。" || last == "！" || last == "？" || last == "?" || last == "!" {
                    return true
                }
                if last == "." {
                    let bare = String(trimmed.dropLast()).lowercased()
                    if abbrev.contains(bare) || (bare.count == 1 && bare.first?.isLetter == true) {
                        return false
                    }
                    return true
                }
                return false
            }

            func isStarterBoundary(at index: Int) -> Bool {
                let w0 = normalizeWord(sorted[index].text)
                if starterWords.contains(w0) { return true }
                if index + 1 < sorted.count {
                    let pair = w0 + " " + normalizeWord(sorted[index + 1].text)
                    if pair == "i think" || pair == "you know" || pair == "i mean" || pair == "in fact" {
                        return true
                    }
                }
                return false
            }

            for (i, tok) in sorted.enumerated() {
                if let prev = cur.last {
                    let gap = tok.startMs - prev.endMs
                    let span = tok.endMs - cur[0].startMs
                    let prevIsPunct = isHardSentenceEnd(prev.text)
                    let prevIsComma = prev.text.hasSuffix(",") || prev.text.hasSuffix(";") || prev.text.hasSuffix("，")
                    let starterBreak = (gap >= 550 && cur.count >= 3 && isStarterBoundary(at: i))
                    // 超过 1.8 秒的长静音/音乐间奏，或整句跨度超过 12.5 秒时无条件断句，避免将相隔数十秒的零散词拼成 49 秒假长句
                    let shouldBreak =
                        (gap >= 1_800) ||
                        (span >= 12_500) ||
                        (prevIsPunct && cur.count >= 3) ||
                        (gap >= 680 && cur.count >= 3) ||
                        starterBreak ||
                        (cur.count >= 16 && (prevIsComma || gap >= 260)) ||
                        (cur.count >= 24)
                    if shouldBreak {
                        groups.append(cur)
                        cur = []
                    }
                }
                cur.append(tok)
            }
            if !cur.isEmpty {
                if !groups.isEmpty && cur.count <= 2 && (cur.last!.endMs - groups[groups.count - 1][0].startMs) <= 15_000 {
                    let tailGap = cur[0].startMs - (groups[groups.count - 1].last?.endMs ?? cur[0].startMs)
                    if tailGap <= 500 {
                        groups[groups.count - 1].append(contentsOf: cur)
                    } else {
                        groups.append(cur)
                    }
                } else {
                    groups.append(cur)
                }
            }
        }

        // 3) 格式化句文本并执行间隙约束非对称裁剪（彻底移除固定 -80/+140 ms 外扩）
        var mapped: [(text: String, tokens: [NativeWordToken])] = []
        for grp in groups {
            var text = grp.map(\.text).joined(separator: " ")
                .replacingOccurrences(of: #"\s+([.,!?;:])"#, with: "$1", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let first = text.first, first.isLetter {
                text = first.uppercased() + text.dropFirst()
            }
            mapped.append((text, grp))
        }
        guard !mapped.isEmpty else { return nil }

        let asymClips = AlignmentRefinement.buildAsymmetricClips(
            mapped: mapped,
            audioDurMs: inferredDurMs,
            samples: samples,
            sampleRate: sampleRate,
            maxPadBeforeMs: 80,
            maxPadAfterMs: 100
        )
        let mergedClips = AlignmentRefinement.mergeShortSentenceClips(
            clips: asymClips,
            minDurMs: 600,
            maxMergeGapMs: 350,
            maxMergedDurMs: 12_000
        )

        var timed: [NativeTimedSentence] = []
        timed.reserveCapacity(mergedClips.count)
        for clip in mergedClips {
            let st = max(0, clip.cutStartMs)
            let en = max(st + 80, clip.cutEndMs)
            let dur = en - st
            var prevRel = 0
            let words: [WordItem] = clip.tokens.map { t in
                let relStart = max(prevRel, min(max(0, dur - 20), max(0, t.startMs - st)))
                let relEnd = max(relStart + 10, min(dur, max(relStart, t.endMs - st)))
                prevRel = relStart
                return WordItem(w: t.text, t: relStart, e: relEnd)
            }
            timed.append(NativeTimedSentence(text: clip.text, startMs: st, endMs: en, words: words))
        }

        return assembleVideo(
            vid: vid, title: title, channel: channel,
            timedSentences: timed, captionsKind: captionsKind,
            audioSource: audioSource, durationSecOverride: durationSecOverride
        )
    }

    /// 用 ASR 词级时间戳对齐人工字幕事件（供 YouTube CC + ASR 字幕使用）。
    public static func alignEventsWithASR(events: [(startMs: Int, durMs: Int, text: String)],
                                          asrWords: [NativeWordToken]) -> [NativeTimedSentence] {
        var out: [NativeTimedSentence] = []
        var cursor = 0
        for ev in events {
            let text = cleanText(ev.text)
            guard !text.isEmpty else { continue }
            let st = max(0, ev.startMs)
            let en = max(st + 500, st + max(600, ev.durMs))
            let dur = en - st
            let rawWords = text.split(separator: " ").map(String.init)
            guard !rawWords.isEmpty else { continue }

            let lo = st - 500, hi = en + 600
            while cursor < asrWords.count && asrWords[cursor].startMs < lo { cursor += 1 }
            var cand: [NativeWordToken] = []
            var j = cursor
            while j < asrWords.count && asrWords[j].startMs <= hi {
                cand.append(asrWords[j]); j += 1
            }

            var rels: [Int?] = Array(repeating: nil, count: rawWords.count)
            var matched: [Int] = []
            var ai = 0
            for (k, rw) in rawWords.enumerated() {
                let target = normalizeWord(rw)
                guard !target.isEmpty else { continue }
                var best: Int? = nil
                for c in ai..<min(ai + 5, cand.count) {
                    let aw = normalizeWord(cand[c].text)
                    var ok = (aw == target)
                    if !ok && target.count >= 4 && aw.count >= 4 { ok = editDistanceLE1(aw, target) }
                    if !ok && target.count >= 5 && aw.hasPrefix(String(target.prefix(4))) { ok = true }
                    if ok { best = c; break }
                }
                if let b = best {
                    rels[k] = cand[b].startMs - st
                    matched.append(k)
                    ai = b + 1
                }
            }

            if let firstM = matched.first, let firstT = rels[firstM] {
                for k in 0..<firstM { rels[k] = max(0, firstT - (firstM - k) * 120) }
                if let lastM = matched.last, let lastT = rels[lastM] {
                    for k in (lastM + 1)..<rawWords.count {
                        rels[k] = min(max(0, dur - 120), lastT + (k - lastM) * 120)
                    }
                }
                if matched.count >= 2 {
                    for idx in 0..<(matched.count - 1) {
                        let a = matched[idx], b = matched[idx + 1]
                        if b - a <= 1 { continue }
                        let t0 = rels[a] ?? 0, t1 = rels[b] ?? t0
                        let span = Double(b - a)
                        for k in (a + 1)..<b {
                            rels[k] = Int((Double(t0) + Double(t1 - t0) * (Double(k - a) / span)).rounded())
                        }
                    }
                }
                var prev = 0
                let words = zip(rawWords, rels).map { rw, r -> WordItem in
                    let clamped = max(prev, min(dur - 40, r ?? prev))
                    prev = clamped
                    return WordItem(w: rw, t: clamped)
                }
                out.append(NativeTimedSentence(text: text, startMs: st, endMs: en, words: words))
            } else {
                let words = buildTimedWords(text: text, startMs: st, endMs: en)
                out.append(NativeTimedSentence(text: text, startMs: st, endMs: en, words: words))
            }
        }
        return out
    }
}
