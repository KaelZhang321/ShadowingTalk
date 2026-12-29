import Foundation

public struct FormattedDictionaryExample: Identifiable, Equatable, Sendable {
    public let id: Int
    public let english: String
    public let chinese: String?

    public init(id: Int, english: String, chinese: String?) {
        self.id = id
        self.english = english
        self.chinese = chinese
    }
}

public struct FormattedDictionarySubMeaning: Identifiable, Equatable, Sendable {
    public let id: Int
    public let label: String?
    public let meaning: String
    public let cue: String?

    public init(id: Int, label: String? = nil, meaning: String, cue: String? = nil) {
        self.id = id
        self.label = label
        self.meaning = meaning
        self.cue = cue
    }
}

public struct FormattedDictionarySense: Identifiable, Equatable, Sendable {
    public let id: Int
    public let posSection: String?
    public let badge: String
    public let label: String?
    public let coreMeaning: String
    public let subMeanings: [FormattedDictionarySubMeaning]
    public let examples: [FormattedDictionaryExample]

    public init(
        id: Int,
        posSection: String? = nil,
        badge: String,
        label: String? = nil,
        coreMeaning: String,
        subMeanings: [FormattedDictionarySubMeaning] = [],
        examples: [FormattedDictionaryExample] = []
    ) {
        self.id = id
        self.posSection = posSection
        self.badge = badge
        self.label = label
        self.coreMeaning = coreMeaning
        self.subMeanings = subMeanings
        self.examples = examples
    }
}

public struct FormattedDictionaryEntry: Equatable, Sendable {
    public let headword: String?
    public let phonetics: String?
    public let grammarNote: String?
    public let conciseMeaning: String
    public let conciseLines: [String]
    public let senses: [FormattedDictionarySense]

    public init(
        headword: String? = nil,
        phonetics: String? = nil,
        grammarNote: String? = nil,
        conciseMeaning: String,
        conciseLines: [String] = [],
        senses: [FormattedDictionarySense] = []
    ) {
        self.headword = headword
        self.phonetics = phonetics
        self.grammarNote = grammarNote
        self.conciseMeaning = conciseMeaning
        self.conciseLines = conciseLines
        self.senses = senses
    }
}

/// Parses raw macOS Dictionary Services (`DCSCopyTextDefinition`) output into structured,
/// scannable phonetics, POS sections (`A. noun`, `B. transitive verb`), inflections,
/// numbered senses (`①②③`), semicolon-split sub-meaning lines, domain cues (`‹pastry›`),
/// and bilingual `▸` collocation/example lines. Purely on-device with zero AI or network calls.
public enum DictionaryDefinitionFormatter {
    private static let circledNumbers: [Character] = ["①", "②", "③", "④", "⑤", "⑥", "⑦", "⑧", "⑨", "⑩"]
    private static let toneMarks = CharacterSet(charactersIn: "āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜ")
    private static let neutralPinyinParticles: Set<String> = [
        "de", "le", "zi", "zhe", "ma", "ne", "ba", "men", "ge", "guo", "a", "ya", "wa", "na"
    ]

    /// Detects whether a stored string is actually an unformatted raw macOS dictionary dump.
    public static func looksLikeRawDictionaryDump(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 45 else { return false }
        let hasPipeHeader = trimmed.contains("|") && (trimmed.contains("BrE") || trimmed.contains("AmE") || trimmed.contains("verb") || trimmed.contains("noun") || trimmed.contains("adjective"))
        let hasDictionaryMarkers = trimmed.contains("▸") || trimmed.contains("①") || trimmed.contains("②")
        return hasPipeHeader || (trimmed.count > 90 && hasDictionaryMarkers)
    }

    public static func parse(_ rawDefinition: String) -> FormattedDictionaryEntry? {
        let cleaned = rawDefinition
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        // 1. Split optional "headword | phonetics | body" header
        var headword: String? = nil
        var phonetics: String? = nil
        var body = cleaned

        let pipeParts = cleaned.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if pipeParts.count == 3 {
            headword = pipeParts[0].isEmpty ? nil : pipeParts[0]
            phonetics = pipeParts[1].isEmpty ? nil : pipeParts[1].replacingOccurrences(of: ", ", with: " · ")
            body = pipeParts[2]
        } else if pipeParts.count == 2, pipeParts[0].count <= 32 {
            headword = pipeParts[0]
            body = pipeParts[1]
        }

        // 2. Split multi-POS sections like "A. noun ... B. transitive verb ..."
        let posSections = splitPOSSections(from: body)
        var globalGrammarNote: String? = nil
        var parsedSenses: [FormattedDictionarySense] = []
        var nextSenseID = 0

        for section in posSections {
            var sectionPOS = section.header
            var senseBody = section.body

            if let firstSenseIdx = firstSenseMarkerIndex(in: senseBody) {
                let prefix = String(senseBody[..<firstSenseIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !prefix.isEmpty {
                    let formattedPrefix = formatGrammarNote(prefix)
                    if sectionPOS == nil {
                        // Single-POS entry: extract leading POS/inflection into grammarNote
                        globalGrammarNote = formattedPrefix
                    } else {
                        sectionPOS = [sectionPOS, formattedPrefix].compactMap { $0 }.joined(separator: " · ")
                    }
                }
                senseBody = String(senseBody[firstSenseIdx...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                // No ①/1. marker (e.g. "noun 羊角面包 yángjiǎo miànbāo" or "British 饮食服务部")
                let (leadingPOS, remainder) = extractLeadingPOSFromPlainBody(senseBody)
                if let leadingPOS {
                    if sectionPOS == nil {
                        globalGrammarNote = formatGrammarNote(leadingPOS)
                    } else {
                        sectionPOS = "\(sectionPOS!) · \(formatGrammarNote(leadingPOS))"
                    }
                    senseBody = remainder
                }
            }

            let rawSenses = splitSenses(from: senseBody)
            for item in rawSenses {
                let parsed = parseSingleSense(
                    id: nextSenseID,
                    posSection: sectionPOS,
                    badge: item.badge,
                    text: item.text
                )
                if !parsed.coreMeaning.isEmpty || !parsed.subMeanings.isEmpty || !parsed.examples.isEmpty {
                    parsedSenses.append(parsed)
                    nextSenseID += 1
                }
            }
        }

        // 3. Build concise headline lines (clean, short, no pinyin/cues)
        var conciseLines: [String] = []
        for sense in parsedSenses {
            let candidate: String
            if let firstSub = sense.subMeanings.first, !firstSub.meaning.isEmpty {
                candidate = firstSub.meaning
            } else {
                candidate = sense.coreMeaning
            }
            let cleanedCandidate = cleanConciseSnippet(candidate)
            if !cleanedCandidate.isEmpty, !conciseLines.contains(cleanedCandidate) {
                conciseLines.append(cleanedCandidate)
            }
            if conciseLines.count >= 3 { break }
        }
        if conciseLines.isEmpty {
            let fallback = cleanConciseSnippet(String(body.prefix(80)))
            if !fallback.isEmpty { conciseLines = [fallback] }
        }
        let concise = conciseLines.joined(separator: "；")

        return FormattedDictionaryEntry(
            headword: headword,
            phonetics: phonetics,
            grammarNote: globalGrammarNote,
            conciseMeaning: concise,
            conciseLines: conciseLines,
            senses: parsedSenses
        )
    }

    /// Splits a generic free-form meaning string into clean display lines on semicolons, bullets, or numbered markers.
    public static func splitReadableLines(_ text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "；", with: "\n")
            .replacingOccurrences(of: ";", with: "\n")
            .replacingOccurrences(of: "▸", with: "\n")
            .replacingOccurrences(of: "•", with: "\n")
        return normalized
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Section & Sense Splitters

    private static func splitPOSSections(from body: String) -> [(header: String?, body: String)] {
        // Match Oxford multi-POS markers like "A. noun ", "B. transitive verb ", "C. adjective "
        let pattern = #"(?:^|\s)([A-F])\.\s+((?:(?:transitive|intransitive|auxiliary|modal|phrasal)\s+)?(?:noun|verb|adjective|adverb|preposition|conjunction|pronoun|exclamation|determiner|abbreviation)(?:\s+(?:British|US|formal|informal))?)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return [(nil, body)]
        }
        let ns = body as NSString
        let matches = regex.matches(in: body, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else {
            return [(nil, body)]
        }

        var sections: [(header: String?, body: String)] = []
        for i in 0..<matches.count {
            let letter = ns.substring(with: matches[i].range(at: 1))
            let pos = ns.substring(with: matches[i].range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            let contentStart = matches[i].range.location + matches[i].range.length
            let contentEnd = (i + 1 < matches.count) ? matches[i + 1].range.location : ns.length
            guard contentEnd > contentStart else { continue }
            let slice = ns.substring(with: NSRange(location: contentStart, length: contentEnd - contentStart))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !slice.isEmpty {
                sections.append(("\(letter). \(translatePOSHeader(pos))", slice))
            }
        }
        return sections.isEmpty ? [(nil, body)] : sections
    }

    private static func translatePOSHeader(_ raw: String) -> String {
        let lower = raw.lowercased()
        let map: [(String, String)] = [
            ("transitive verb", "及物动词 vt."),
            ("intransitive verb", "不及物动词 vi."),
            ("phrasal verb", "短语动词"),
            ("auxiliary verb", "助动词"),
            ("modal verb", "情态动词"),
            ("adjective", "形容词 adj."),
            ("adverb", "副词 adv."),
            ("preposition", "介词 prep."),
            ("conjunction", "连词 conj."),
            ("pronoun", "代词 pron."),
            ("exclamation", "感叹词 int."),
            ("determiner", "限定词 det."),
            ("noun", "名词 n."),
            ("verb", "动词 v.")
        ]
        var result = raw
        for (en, zh) in map {
            if lower.contains(en) {
                result = result.replacingOccurrences(of: en, with: zh, options: .caseInsensitive)
                break
            }
        }
        return result
    }

    private static func extractLeadingPOSFromPlainBody(_ text: String) -> (pos: String?, remainder: String) {
        let pattern = #"^((?:(?:transitive|intransitive|auxiliary|modal|phrasal)\s+)?(?:noun|verb|adjective|adverb|preposition|conjunction|pronoun|exclamation|determiner)(?:\s+(?:countable|uncountable|British|US|formal|informal))*)\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let posRange = Range(match.range(at: 1), in: text),
              let remRange = Range(match.range(at: 2), in: text) else {
            return (nil, text)
        }
        let pos = String(text[posRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rem = String(text[remRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (translatePOSHeader(pos), rem)
    }

    private static func firstSenseMarkerIndex(in text: String) -> String.Index? {
        for index in text.indices {
            if circledNumbers.contains(text[index]) {
                return index
            }
        }
        if let range = text.range(of: #"(?:^|\s)1(?:\.|\s)\s*"#, options: .regularExpression) {
            return range.lowerBound
        }
        return nil
    }

    private static func formatGrammarNote(_ raw: String) -> String {
        var text = translatePOSHeader(raw)
        let replacements: [(String, String)] = [
            ("present participle ", " · 现在分词 "),
            ("past tense, past participle ", " · 过去式/过去分词 "),
            ("past tense ", " · 过去式 "),
            ("past participle ", " · 过去分词 "),
            ("plural ", " · 复数 "),
            ("comparative ", " · 比较级 "),
            ("superlative ", " · 最高级 ")
        ]
        for (target, replacement) in replacements {
            text = text.replacingOccurrences(of: target, with: replacement)
        }
        return text
            .replacingOccurrences(of: "  ", with: " ")
            .replacingOccurrences(of: " ·  · ", with: " · ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "·")))
    }

    private static func splitSenses(from text: String) -> [(badge: String, text: String)] {
        var markerIndices: [(index: String.Index, badge: String)] = []
        for idx in text.indices {
            if circledNumbers.contains(text[idx]) {
                markerIndices.append((idx, String(text[idx])))
            }
        }
        if !markerIndices.isEmpty {
            var results: [(String, String)] = []
            for i in 0..<markerIndices.count {
                let start = text.index(after: markerIndices[i].index)
                let end = (i + 1 < markerIndices.count) ? markerIndices[i + 1].index : text.endIndex
                let slice = String(text[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !slice.isEmpty {
                    results.append((markerIndices[i].badge, slice))
                }
            }
            return results
        }

        // Fallback: split on numbered English dictionary senses like "1. ... 2. ..."
        if let regex = try? NSRegularExpression(pattern: #"(?:^|\s)([1-9])(?:\.|\s)\s*"#) {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            if matches.count >= 2 {
                var results: [(String, String)] = []
                for i in 0..<matches.count {
                    let badge = ns.substring(with: matches[i].range(at: 1))
                    let contentStart = matches[i].range.location + matches[i].range.length
                    let contentEnd = (i + 1 < matches.count) ? matches[i + 1].range.location : ns.length
                    if contentEnd > contentStart {
                        let slice = ns.substring(with: NSRange(location: contentStart, length: contentEnd - contentStart))
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !slice.isEmpty {
                            results.append((badge, slice))
                        }
                    }
                }
                return results
            }
        }

        return [("①", text)]
    }

    private static func parseSingleSense(
        id: Int,
        posSection: String?,
        badge: String,
        text: String
    ) -> FormattedDictionarySense {
        // Insert a separator before inline Oxford usage markers like "before noun" when jammed after Chinese text
        let normalizedText = text
            .replacingOccurrences(of: "•", with: "▸")
            .replacingOccurrences(of: #"(?<=[\u{4E00}-\u{9FFF}])(before noun|after noun|before verb)"#, with: "▸ $1", options: .regularExpression)

        let parts = normalizedText
            .components(separatedBy: "▸")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let headSegment = parts.first ?? normalizedText
        let (senseLabel, remainingHead) = extractLeadingRegisterAndGloss(from: headSegment)

        // Split semicolon-separated sub-meanings (`;` / `；`) into individual clean lines!
        let rawSubChunks = remainingHead
            .replacingOccurrences(of: "；", with: ";")
            .components(separatedBy: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var subMeanings: [FormattedDictionarySubMeaning] = []
        for (subIdx, chunk) in rawSubChunks.enumerated() {
            let (subLabel, withoutLabel) = subIdx == 0
                ? (nil as String?, chunk)
                : extractLeadingRegisterAndGloss(from: chunk)
            let (meaningWithoutCues, cue) = extractDomainCues(from: withoutLabel)
            let cleanedMeaning = stripPinyin(meaningWithoutCues)
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ";；,，")))
            if !cleanedMeaning.isEmpty {
                subMeanings.append(FormattedDictionarySubMeaning(
                    id: subIdx,
                    label: subLabel,
                    meaning: cleanedMeaning,
                    cue: cue
                ))
            }
        }

        let coreMeaning = subMeanings.map(\.meaning).joined(separator: "；")

        var examples: [FormattedDictionaryExample] = []
        if parts.count > 1 {
            for (idx, rawExample) in parts.dropFirst().enumerated() {
                let (en, zh) = splitBilingualExample(rawExample)
                if !en.isEmpty {
                    examples.append(FormattedDictionaryExample(id: idx, english: en, chinese: zh))
                }
            }
        }

        return FormattedDictionarySense(
            id: id,
            posSection: posSection,
            badge: badge,
            label: senseLabel,
            coreMeaning: coreMeaning,
            subMeanings: subMeanings,
            examples: examples
        )
    }

    private static func extractLeadingRegisterAndGloss(from raw: String) -> (label: String?, rest: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Extract leading register/gloss cue like "uncountable (knowledge, skill)", "US informal (eccentric)", "formal (submit)"
        if let regex = try? NSRegularExpression(pattern: #"^([A-Za-z,\s/-]*\([^)]+\))\s*(.+)$"#),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let labelRange = Range(match.range(at: 1), in: trimmed),
           let restRange = Range(match.range(at: 2), in: trimmed) {
            let label = String(trimmed[labelRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = String(trimmed[restRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            // Only treat as English register/gloss if it contains ASCII letters (not Chinese "(一次)")
            if label.unicodeScalars.contains(where: { $0.isASCII && CharacterSet.letters.contains($0) }) {
                return (label, rest)
            }
        }
        return (nil, trimmed)
    }

    /// Extracts Oxford object/subject cues wrapped in `‹...›`, `«...»`, or `<...>` into a separate tag.
    private static func extractDomainCues(from raw: String) -> (cleaned: String, cue: String?) {
        guard let regex = try? NSRegularExpression(pattern: #"[‹«<]([^›»>]+)[›»>]"#) else {
            return (raw, nil)
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return (raw, nil) }
        let cues = matches.map { ns.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let stripped = regex.stringByReplacingMatches(
            in: raw,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: ""
        )
        return (stripped.trimmingCharacters(in: .whitespacesAndNewlines), cues.isEmpty ? nil : cues.joined(separator: " / "))
    }

    /// Removes Oxford inline Mandarin pinyin (tone-marked syllables, attached parenthetical pinyin like
    /// `(yī cì)jīnglì`, and trailing neutral-tone particles like `de`/`le`/`zi`) while preserving Chinese & English glosses.
    static func stripPinyin(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }),
              text.unicodeScalars.contains(where: { toneMarks.contains($0) }) else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // First strip parenthesized pinyin groups like "(yī cì)jīnglì" or "(yī cì)"
        var working = text
        if let parenRegex = try? NSRegularExpression(pattern: #"\([^)]*[āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜ][^)]*\)[a-zA-Zāáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜ]*"#) {
            working = parenRegex.stringByReplacingMatches(
                in: working,
                range: NSRange(working.startIndex..., in: working),
                withTemplate: ""
            )
        }

        let tokens = working.split(separator: " ").map(String.init)
        var kept: [String] = []
        var previousWasPinyin = false
        for token in tokens {
            let hasTone = token.unicodeScalars.contains(where: { toneMarks.contains($0) })
            let hasHan = token.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) })
            let normalizedLetters = token.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
            if hasTone && !hasHan {
                previousWasPinyin = true
                continue
            }
            if previousWasPinyin && !hasHan && neutralPinyinParticles.contains(normalizedLetters) {
                continue
            }
            previousWasPinyin = false
            kept.append(token)
        }
        return kept.joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func cleanConciseSnippet(_ raw: String) -> String {
        let (noCues, _) = extractDomainCues(from: raw)
        return stripPinyin(noCues)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ";；,，.")))
    }

    /// Splits a bilingual example like `to prefer sth to … 比…更喜欢某物` into clean English + Chinese parts,
    /// cleaning trailing semicolons and stripping inline pinyin from the Chinese side.
    private static func splitBilingualExample(_ raw: String) -> (english: String, chinese: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstHan = trimmed.unicodeScalars.firstIndex(where: { (0x4E00...0x9FFF).contains($0.value) }) else {
            return (trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ";； ")), nil)
        }
        let splitPoint = String.Index(firstHan, within: trimmed) ?? trimmed.startIndex
        if splitPoint == trimmed.startIndex {
            return (stripPinyin(trimmed), nil)
        }
        let en = String(trimmed[..<splitPoint])
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ";；")))
        let zh = stripPinyin(String(trimmed[splitPoint...]))
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ";；")))
        return (en.isEmpty ? trimmed : en, zh.isEmpty ? nil : zh)
    }
}
