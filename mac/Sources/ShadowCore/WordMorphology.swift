import Foundation
import NaturalLanguage
import os

// 迁移自本机 snapper（KaelTalk）`Sources/NexusCore/Agent/WordMorphologyEngine.swift`。
// 仅将与 NexusCore 耦合的 `VocabularyItem` 换成本模块的 `SavedGloss`，
// 系统词典调用统一收口到 `SystemDictionary`；词根族、前后缀规则与关联词算法保持原实现。

/// 轻量「已存词条」投影：供词根引擎在用户生词本里找同根关联词，避免依赖具体存储类型。
public struct SavedGloss: Equatable, Sendable {
    public let term: String
    public let meaning: String
    public init(term: String, meaning: String) {
        self.term = term
        self.meaning = meaning
    }
}

public enum MorphemeKind: String, Codable, Equatable, Hashable, Sendable {
    case prefix
    case root
    case suffix

    public var displayName: String {
        switch self {
        case .prefix: return "前缀"
        case .root: return "词根"
        case .suffix: return "后缀"
        }
    }
}

public struct MorphemePart: Codable, Equatable, Hashable, Sendable {
    public let kind: MorphemeKind
    public let text: String
    public let meaning: String

    public init(kind: MorphemeKind, text: String, meaning: String) {
        self.kind = kind
        self.text = text
        self.meaning = meaning
    }

    public var formatted: String {
        "\(text)(\(meaning))"
    }
}

public struct RelatedMorphologyWord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { word }
    public let word: String
    public let meaning: String
    public let breakdown: String

    public init(word: String, meaning: String, breakdown: String = "") {
        self.word = word
        self.meaning = meaning
        self.breakdown = breakdown
    }

    public var formattedSummary: String {
        meaning.isEmpty ? word : "\(word)（\(meaning)）"
    }
}

public struct WordMorphologyAnalysis: Codable, Equatable, Sendable {
    public let term: String
    public let rootLabel: String?
    public let parts: [MorphemePart]
    public let relatedWords: [RelatedMorphologyWord]

    public init(
        term: String,
        rootLabel: String? = nil,
        parts: [MorphemePart] = [],
        relatedWords: [RelatedMorphologyWord] = []
    ) {
        self.term = term
        self.rootLabel = rootLabel
        self.parts = parts
        self.relatedWords = relatedWords
    }

    public var isEmpty: Bool {
        parts.isEmpty && relatedWords.isEmpty
    }

    public var summaryLine: String {
        parts.map(\.formatted).joined(separator: " + ")
    }
}

/// Purely on-device, zero-AI, zero-network English morphology & cognate analyzer.
/// Combines a curated Greek/Latin root family lexicon with conservative stem-verified affix stripping.
public enum WordMorphologyEngine {
    private struct RootFamilyEntry: Sendable {
        let word: String
        let meaning: String
        let parts: [(MorphemeKind, String, String)]
    }

    private struct RootFamily: Sendable {
        let id: String
        let label: String
        let variants: [String]
        let meaning: String
        let members: [RootFamilyEntry]
    }

    private struct AffixRule: Sendable {
        let form: String
        let display: String
        let meaning: String
    }

    public static func analyze(
        _ rawTerm: String,
        lemma: String? = nil,
        savedVocabulary: [SavedGloss] = []
    ) -> WordMorphologyAnalysis? {
        let term = normalizeWord(rawTerm)
        guard term.count >= 3, term.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        let normalizedLemma = lemma.map(normalizeWord).flatMap { $0.isEmpty ? nil : $0 } ?? term

        // 1. Direct lookup in curated root families (checks exact term, lemma, and prefix/suffix-stripped core)
        if let matched = matchCuratedFamily(term: term, lemma: normalizedLemma) {
            let related = buildRelatedWords(
                family: matched.family,
                excluding: [term, normalizedLemma, matched.entryWord],
                savedVocabulary: savedVocabulary
            )
            let analysis = WordMorphologyAnalysis(
                term: term,
                rootLabel: "\(matched.family.label)（\(matched.family.meaning)）",
                parts: matched.parts,
                relatedWords: related
            )
            return analysis.isEmpty ? nil : analysis
        }

        // 2. Conservative prefix/suffix rule decomposition + root-variant matching
        let stripped = decomposeByAffixes(term: term, lemma: normalizedLemma)
        if !stripped.parts.isEmpty {
            // Check if the extracted core matches a known root family for related cognates
            var related: [RelatedMorphologyWord] = []
            var rootLabel: String? = nil
            if let core = stripped.core, let family = findFamilyByCore(core) {
                rootLabel = "\(family.label)（\(family.meaning)）"
                related = buildRelatedWords(
                    family: family,
                    excluding: [term, normalizedLemma],
                    savedVocabulary: savedVocabulary
                )
            } else {
                related = relatedFromSavedVocabulary(
                    core: stripped.core ?? normalizedLemma,
                    excluding: [term, normalizedLemma],
                    savedVocabulary: savedVocabulary
                )
            }
            let analysis = WordMorphologyAnalysis(
                term: term,
                rootLabel: rootLabel,
                parts: stripped.parts,
                relatedWords: related
            )
            return analysis.isEmpty ? nil : analysis
        }

        // 3. Fallback: surface same-stem saved words if user has related terms in their own vocabulary
        let savedRelated = relatedFromSavedVocabulary(
            core: normalizedLemma,
            excluding: [term, normalizedLemma],
            savedVocabulary: savedVocabulary
        )
        if !savedRelated.isEmpty {
            return WordMorphologyAnalysis(
                term: term,
                rootLabel: nil,
                parts: [],
                relatedWords: savedRelated
            )
        }
        return nil
    }

    // MARK: - Normalization & Curated Matching

    private static func normalizeWord(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet.letters.inverted)
            .lowercased()
    }

    private static func matchCuratedFamily(
        term: String,
        lemma: String
    ) -> (family: RootFamily, entryWord: String, parts: [MorphemePart])? {
        // Exact hit on term or lemma
        for candidate in [term, lemma] {
            if let hit = memberIndex[candidate] {
                let family = rootFamilies[hit.familyIndex]
                let entry = family.members[hit.memberIndex]
                var parts = entry.parts.map { MorphemePart(kind: $0.0, text: $0.1, meaning: $0.2) }
                // If user tapped an inflected/derived form (e.g., "recommendations" -> lemma "recommendation")
                // keep the accurate breakdown of the matched member.
                if term != candidate, let extraSuffix = extraInflectionSuffix(term: term, base: candidate) {
                    if !parts.contains(where: { $0.kind == .suffix && $0.text == extraSuffix.display }) {
                        parts.append(MorphemePart(kind: .suffix, text: extraSuffix.display, meaning: extraSuffix.meaning))
                    }
                }
                return (family, entry.word, parts)
            }
        }

        // Check outer prefix/suffix wrapping a curated member (e.g., "uncomfortable" -> "un-" + "comfortable",
        // "reusable" -> "re-" + "use" + "-able", "inconsistent" -> "in-" + "consistent", "predictably" -> "predict" + "-ably")
        for prefix in prefixRules where term.hasPrefix(prefix.form) && term.count - prefix.form.count >= 4 {
            let remainder = String(term.dropFirst(prefix.form.count))
            if let hit = memberIndex[remainder] {
                let family = rootFamilies[hit.familyIndex]
                let entry = family.members[hit.memberIndex]
                var parts = [MorphemePart(kind: .prefix, text: prefix.display, meaning: prefix.meaning)]
                parts.append(contentsOf: entry.parts.map { MorphemePart(kind: $0.0, text: $0.1, meaning: $0.2) })
                return (family, entry.word, parts)
            }
        }
        for suffix in suffixRules where term.hasSuffix(suffix.form) && term.count - suffix.form.count >= 4 {
            let baseCandidates = restoreStemCandidates(from: String(term.dropLast(suffix.form.count)), suffix: suffix.form)
            for candidate in baseCandidates {
                if let hit = memberIndex[candidate] {
                    let family = rootFamilies[hit.familyIndex]
                    let entry = family.members[hit.memberIndex]
                    var parts = entry.parts.map { MorphemePart(kind: $0.0, text: $0.1, meaning: $0.2) }
                    if !parts.contains(where: { $0.kind == .suffix && $0.text == suffix.display }) {
                        parts.append(MorphemePart(kind: .suffix, text: suffix.display, meaning: suffix.meaning))
                    }
                    return (family, entry.word, parts)
                }
            }
        }
        return nil
    }

    private static func extraInflectionSuffix(term: String, base: String) -> AffixRule? {
        if term.hasPrefix(base) {
            let tail = String(term.dropFirst(base.count))
            if tail == "ly" { return AffixRule(form: "ly", display: "-ly", meaning: "副词后缀（…地）") }
            if tail == "ness" { return AffixRule(form: "ness", display: "-ness", meaning: "名词后缀（性质/状态）") }
            if tail == "ment" { return AffixRule(form: "ment", display: "-ment", meaning: "名词后缀（结果/行为）") }
            if tail == "able" { return AffixRule(form: "able", display: "-able", meaning: "形容词后缀（可…的）") }
        }
        return nil
    }

    private static func findFamilyByCore(_ core: String) -> RootFamily? {
        if let hit = memberIndex[core] {
            return rootFamilies[hit.familyIndex]
        }
        for family in rootFamilies {
            if family.variants.contains(where: { $0.count >= 4 && (core == $0 || core.hasSuffix($0)) }) {
                return family
            }
        }
        return nil
    }

    // MARK: - Rule-Based Conservative Affix Decomposition

    private static func decomposeByAffixes(term: String, lemma: String) -> (parts: [MorphemePart], core: String?) {
        let word = term.count >= lemma.count ? term : lemma
        guard word.count >= 5 else { return ([], nil) }

        var matchedPrefix: AffixRule?
        var matchedSuffix: AffixRule?
        var working = word

        // 1. Try stripping a suffix first if the remaining stem is a plausible English word/root
        for suffix in suffixRules where working.hasSuffix(suffix.form) && working.count - suffix.form.count >= 3 {
            let rawStem = String(working.dropLast(suffix.form.count))
            let candidates = restoreStemCandidates(from: rawStem, suffix: suffix.form)
            if let valid = candidates.first(where: { isPlausibleCore($0) }) {
                matchedSuffix = suffix
                working = valid
                break
            }
        }

        // 2. Try stripping a prefix if the remaining stem is a plausible English word/root
        for prefix in prefixRules where working.hasPrefix(prefix.form) && working.count - prefix.form.count >= 3 {
            let remainder = String(working.dropFirst(prefix.form.count))
            if isPlausibleCore(remainder) {
                matchedPrefix = prefix
                working = remainder
                break
            }
        }

        guard matchedPrefix != nil || matchedSuffix != nil else {
            return ([], nil)
        }

        var parts: [MorphemePart] = []
        if let p = matchedPrefix {
            parts.append(MorphemePart(kind: .prefix, text: p.display, meaning: p.meaning))
        }
        let coreMeaning = rootMeaning(for: working) ?? "词干"
        parts.append(MorphemePart(kind: .root, text: working, meaning: coreMeaning))
        if let s = matchedSuffix {
            parts.append(MorphemePart(kind: .suffix, text: s.display, meaning: s.meaning))
        }
        return (parts, working)
    }

    private static func restoreStemCandidates(from rawStem: String, suffix: String) -> [String] {
        var candidates: [String] = [rawStem]
        if rawStem.hasSuffix("i") && rawStem.count >= 3 {
            candidates.append(String(rawStem.dropLast()) + "y")
        }
        // Silent-e restoration (e.g., "usable" -> "use", "creation" -> "create", "advising" -> "advise")
        candidates.append(rawStem + "e")
        if suffix == "ation" || suffix == "ition" {
            candidates.append(rawStem + "ate")
            candidates.append(rawStem + "e")
        }
        // Double consonant restoration (e.g., "planning" -> "plan", "stopped" -> "stop")
        if rawStem.count >= 4, let last = rawStem.last, rawStem.dropLast().last == last {
            candidates.append(String(rawStem.dropLast()))
        }
        return candidates
    }

    private static let plausibleCoreCache = OSAllocatedUnfairLock(initialState: [String: Bool]())

    private static func isPlausibleCore(_ candidate: String) -> Bool {
        guard candidate.count >= 3 else { return false }
        if memberIndex[candidate] != nil { return true }
        if rootVariantMeaning[candidate] != nil { return true }
        if let cached = plausibleCoreCache.withLock({ $0[candidate] }) {
            return cached
        }
        var isPlausible = false
        #if os(macOS)
        if SystemDictionary.hasDefinition(candidate) {
            isPlausible = true
        }
        #endif
        if !isPlausible {
            let tagger = NLTagger(tagSchemes: [.lemma])
            tagger.string = candidate
            tagger.setLanguage(.english, range: candidate.startIndex..<candidate.endIndex)
            if let lemma = tagger.tag(at: candidate.startIndex, unit: .word, scheme: .lemma).0?.rawValue.lowercased(),
               !lemma.isEmpty, lemma.count >= 3 {
                isPlausible = lemma != candidate || commonCoreWords.contains(candidate)
            } else {
                isPlausible = commonCoreWords.contains(candidate)
            }
        }
        let resolved = isPlausible
        plausibleCoreCache.withLock { cache in
            if cache.count >= 1024 { cache.removeAll(keepingCapacity: true) }
            cache[candidate] = resolved
        }
        return resolved
    }

    private static func rootMeaning(for core: String) -> String? {
        if let meaning = rootVariantMeaning[core] { return meaning }
        if let hit = memberIndex[core] {
            return rootFamilies[hit.familyIndex].members[hit.memberIndex].meaning
        }
        return nil
    }

    // MARK: - Related Cognate Words

    private static func buildRelatedWords(
        family: RootFamily,
        excluding: Set<String>,
        savedVocabulary: [SavedGloss]
    ) -> [RelatedMorphologyWord] {
        var results: [RelatedMorphologyWord] = []
        var seen = excluding
        for member in family.members where !seen.contains(member.word) {
            seen.insert(member.word)
            let breakdown = member.parts.map { "\($0.1)(\($0.2))" }.joined(separator: " + ")
            results.append(RelatedMorphologyWord(
                word: member.word,
                meaning: member.meaning,
                breakdown: breakdown
            ))
            if results.count >= 6 { break }
        }
        // Append any extra same-root words from the learner's own saved vocabulary
        if results.count < 6 {
            for item in savedVocabulary {
                let normalized = normalizeWord(item.term)
                guard !normalized.isEmpty, !seen.contains(normalized) else { continue }
                if family.variants.contains(where: { $0.count >= 4 && normalized.contains($0) }) {
                    seen.insert(normalized)
                    results.append(RelatedMorphologyWord(
                        word: normalized,
                        meaning: item.meaning,
                        breakdown: "词库关联"
                    ))
                    if results.count >= 6 { break }
                }
            }
        }
        return results
    }

    private static func relatedFromSavedVocabulary(
        core: String,
        excluding: Set<String>,
        savedVocabulary: [SavedGloss]
    ) -> [RelatedMorphologyWord] {
        guard core.count >= 4 else { return [] }
        var results: [RelatedMorphologyWord] = []
        var seen = excluding
        for item in savedVocabulary {
            let normalized = normalizeWord(item.term)
            guard normalized.count >= 4, !seen.contains(normalized) else { continue }
            if normalized.contains(core) || core.contains(normalized) {
                seen.insert(normalized)
                results.append(RelatedMorphologyWord(
                    word: normalized,
                    meaning: item.meaning,
                    breakdown: "同词干词库关联"
                ))
                if results.count >= 5 { break }
            }
        }
        return results
    }

    // MARK: - Fast Indexes

    private static let memberIndex: [String: (familyIndex: Int, memberIndex: Int)] = {
        var map: [String: (Int, Int)] = [:]
        for (fi, family) in rootFamilies.enumerated() {
            for (mi, member) in family.members.enumerated() {
                if map[member.word] == nil {
                    map[member.word] = (fi, mi)
                }
            }
        }
        return map
    }()

    private static let rootVariantMeaning: [String: String] = {
        var map: [String: String] = [:]
        for family in rootFamilies {
            for v in family.variants where v.count >= 3 {
                if map[v] == nil { map[v] = family.meaning }
            }
        }
        return map
    }()

    // MARK: - Curated Prefix & Suffix Tables

    private static let prefixRules: [AffixRule] = [
        AffixRule(form: "counter", display: "counter-", meaning: "相反、对抗"),
        AffixRule(form: "under", display: "under-", meaning: "在…下、不足"),
        AffixRule(form: "super", display: "super-", meaning: "超级、在…之上"),
        AffixRule(form: "inter", display: "inter-", meaning: "在…之间、相互"),
        AffixRule(form: "trans", display: "trans-", meaning: "跨越、转换"),
        AffixRule(form: "multi", display: "multi-", meaning: "多、多种"),
        AffixRule(form: "micro", display: "micro-", meaning: "微小"),
        AffixRule(form: "over", display: "over-", meaning: "过度、在…之上"),
        AffixRule(form: "auto", display: "auto-", meaning: "自动、自己"),
        AffixRule(form: "semi", display: "semi-", meaning: "半"),
        AffixRule(form: "anti", display: "anti-", meaning: "反、抗"),
        AffixRule(form: "tele", display: "tele-", meaning: "远距离"),
        AffixRule(form: "fore", display: "fore-", meaning: "预先、在前"),
        AffixRule(form: "post", display: "post-", meaning: "在…之后"),
        AffixRule(form: "self", display: "self-", meaning: "自我"),
        AffixRule(form: "dis", display: "dis-", meaning: "否定、分开"),
        AffixRule(form: "mis", display: "mis-", meaning: "错误、不当"),
        AffixRule(form: "pre", display: "pre-", meaning: "提前、预先"),
        AffixRule(form: "sub", display: "sub-", meaning: "在…下、次级"),
        AffixRule(form: "non", display: "non-", meaning: "非、无"),
        AffixRule(form: "out", display: "out-", meaning: "超出、向外"),
        AffixRule(form: "pro", display: "pro-", meaning: "向前、支持"),
        AffixRule(form: "con", display: "con-", meaning: "共同、一起"),
        AffixRule(form: "com", display: "com-", meaning: "共同、一起"),
        AffixRule(form: "un", display: "un-", meaning: "否定、相反"),
        AffixRule(form: "re", display: "re-", meaning: "再次、回到"),
        AffixRule(form: "in", display: "in-", meaning: "向内 / 否定"),
        AffixRule(form: "im", display: "im-", meaning: "向内 / 否定"),
        AffixRule(form: "ex", display: "ex-", meaning: "向外、前任"),
        AffixRule(form: "de", display: "de-", meaning: "向下、去除"),
        AffixRule(form: "co", display: "co-", meaning: "共同、合作"),
        AffixRule(form: "en", display: "en-", meaning: "使成为、进入"),
        AffixRule(form: "bi", display: "bi-", meaning: "二、双")
    ]

    private static let suffixRules: [AffixRule] = [
        AffixRule(form: "ation", display: "-ation", meaning: "名词后缀（行为/结果）"),
        AffixRule(form: "ition", display: "-ition", meaning: "名词后缀（状态/结果）"),
        AffixRule(form: "tion", display: "-tion", meaning: "名词后缀（动作/状态）"),
        AffixRule(form: "sion", display: "-sion", meaning: "名词后缀（动作/状态）"),
        AffixRule(form: "ment", display: "-ment", meaning: "名词后缀（行为/结果）"),
        AffixRule(form: "ness", display: "-ness", meaning: "名词后缀（性质/状态）"),
        AffixRule(form: "ship", display: "-ship", meaning: "名词后缀（关系/身份）"),
        AffixRule(form: "able", display: "-able", meaning: "形容词后缀（可…的）"),
        AffixRule(form: "ible", display: "-ible", meaning: "形容词后缀（可…的）"),
        AffixRule(form: "less", display: "-less", meaning: "形容词后缀（无…的）"),
        AffixRule(form: "ious", display: "-ious", meaning: "形容词后缀（充满…的）"),
        AffixRule(form: "eous", display: "-eous", meaning: "形容词后缀（具有…的）"),
        AffixRule(form: "ance", display: "-ance", meaning: "名词后缀（状态/性质）"),
        AffixRule(form: "ence", display: "-ence", meaning: "名词后缀（状态/性质）"),
        AffixRule(form: "ity", display: "-ity", meaning: "名词后缀（性质/程度）"),
        AffixRule(form: "ful", display: "-ful", meaning: "形容词后缀（充满…的）"),
        AffixRule(form: "ous", display: "-ous", meaning: "形容词后缀（有…特性的）"),
        AffixRule(form: "ive", display: "-ive", meaning: "形容词后缀（有…倾向的）"),
        AffixRule(form: "ize", display: "-ize", meaning: "动词后缀（使…化）"),
        AffixRule(form: "ise", display: "-ise", meaning: "动词后缀（使…化）"),
        AffixRule(form: "ify", display: "-ify", meaning: "动词后缀（使成为）"),
        AffixRule(form: "ist", display: "-ist", meaning: "名词后缀（从事…的人）"),
        AffixRule(form: "ism", display: "-ism", meaning: "名词后缀（主义/现象）"),
        AffixRule(form: "ant", display: "-ant", meaning: "形容词/名词后缀（…的人/物）"),
        AffixRule(form: "ent", display: "-ent", meaning: "形容词/名词后缀（…的人/物）"),
        AffixRule(form: "ing", display: "-ing", meaning: "进行/动名词后缀"),
        AffixRule(form: "al", display: "-al", meaning: "形容词后缀（…的）"),
        AffixRule(form: "ic", display: "-ic", meaning: "形容词后缀（…的）"),
        AffixRule(form: "er", display: "-er", meaning: "名词后缀（人/工具）或比较级"),
        AffixRule(form: "or", display: "-or", meaning: "名词后缀（执行者）"),
        AffixRule(form: "ly", display: "-ly", meaning: "副词后缀（…地）"),
        AffixRule(form: "ed", display: "-ed", meaning: "过去式/形容词后缀")
    ]

    private static let commonCoreWords: Set<String> = [
        "use", "work", "play", "help", "care", "hope", "kind", "fair", "clear", "clean",
        "quick", "slow", "happy", "lucky", "ready", "friend", "comfort", "afford", "agree",
        "appear", "approve", "build", "change", "check", "choose", "close", "color", "common",
        "connect", "cover", "create", "custom", "cycle", "danger", "decide", "deliver", "develop",
        "direct", "discover", "doubt", "drive", "early", "easy", "employ", "enjoy", "enter",
        "equal", "event", "exact", "exist", "expect", "explain", "focus", "follow", "forget",
        "fresh", "grade", "group", "guide", "handle", "health", "heavy", "honest", "human",
        "ideal", "imagine", "import", "improve", "include", "increase", "inform", "invite",
        "learn", "legal", "level", "light", "limit", "listen", "local", "logic", "manage",
        "market", "match", "matter", "meaning", "member", "memory", "mental", "method", "modern",
        "moment", "money", "moral", "motion", "music", "nation", "nature", "normal", "notice",
        "number", "object", "office", "online", "open", "option", "order", "origin", "other",
        "owner", "parent", "partner", "patient", "pattern", "peace", "people", "perfect", "period",
        "person", "phone", "photo", "place", "plan", "plant", "please", "point", "policy",
        "polite", "popular", "power", "practice", "prefer", "prepare", "present", "press", "price",
        "private", "problem", "process", "produce", "product", "profit", "program", "project",
        "promise", "protect", "provide", "public", "purpose", "quality", "question", "quiet",
        "range", "rapid", "reach", "react", "read", "real", "reason", "recent", "record",
        "reduce", "refer", "reflect", "refresh", "regular", "relate", "relax", "release", "rely",
        "remain", "remind", "remote", "remove", "repair", "repeat", "replace", "reply", "report",
        "request", "require", "research", "reserve", "resolve", "respect", "respond", "result",
        "return", "review", "revise", "reward", "routine", "safety", "sample", "satisfy", "scale",
        "scene", "schedule", "school", "science", "score", "search", "season", "second", "secret",
        "secure", "select", "sense", "series", "serious", "serve", "service", "settle", "share",
        "shift", "short", "signal", "silent", "similar", "simple", "single", "skill", "sleep",
        "smart", "smooth", "social", "solve", "sound", "source", "space", "speak", "special",
        "speed", "spend", "spirit", "stable", "stage", "stand", "standard", "start", "state",
        "steady", "store", "story", "stress", "strict", "strong", "study", "style", "subject",
        "submit", "succeed", "success", "sudden", "suggest", "summer", "supply", "support",
        "sure", "surface", "surprise", "survive", "switch", "symbol", "system", "table", "target",
        "taste", "teach", "thank", "think", "thought", "tight", "title", "today", "together",
        "topic", "total", "touch", "track", "trade", "train", "transfer", "travel", "treat",
        "trend", "trust", "truth", "understand", "unique", "update", "usual", "value", "variety",
        "visit", "visual", "voice", "volume", "watch", "water", "wealth", "weather", "weekend",
        "weight", "welcome", "whole", "wonder", "world", "worry", "worth", "write", "young"
    ]

    // MARK: - Curated Greek/Latin Root Families (High-Frequency Spoken & IELTS Lexicon)

    private static let rootFamilies: [RootFamily] = [
        RootFamily(
            id: "spect", label: "spect / spic", variants: ["spect", "spic"], meaning: "看、观察",
            members: [
                RootFamilyEntry(word: "respect", meaning: "尊重、敬重", parts: [(.prefix, "re-", "再/回头"), (.root, "spect", "看")]),
                RootFamilyEntry(word: "inspect", meaning: "检查、视察", parts: [(.prefix, "in-", "向内"), (.root, "spect", "看")]),
                RootFamilyEntry(word: "expect", meaning: "期待、预期", parts: [(.prefix, "ex-", "向外"), (.root, "spect", "看")]),
                RootFamilyEntry(word: "perspective", meaning: "视角、观点", parts: [(.prefix, "per-", "穿透"), (.root, "spect", "看"), (.suffix, "-ive", "名词/形容词后缀")]),
                RootFamilyEntry(word: "aspect", meaning: "方面、外观", parts: [(.prefix, "a-", "朝向"), (.root, "spect", "看")]),
                RootFamilyEntry(word: "prospect", meaning: "前景、展望", parts: [(.prefix, "pro-", "向前"), (.root, "spect", "看")]),
                RootFamilyEntry(word: "suspect", meaning: "怀疑；嫌疑人", parts: [(.prefix, "su-", "在下面"), (.root, "spect", "看")])
            ]
        ),
        RootFamily(
            id: "dict", label: "dict / dic", variants: ["dict", "dic"], meaning: "说、断言",
            members: [
                RootFamilyEntry(word: "predict", meaning: "预测、预言", parts: [(.prefix, "pre-", "提前"), (.root, "dict", "说")]),
                RootFamilyEntry(word: "prediction", meaning: "预测结果", parts: [(.prefix, "pre-", "提前"), (.root, "dict", "说"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "contradict", meaning: "反驳、与…矛盾", parts: [(.prefix, "contra-", "相反"), (.root, "dict", "说")]),
                RootFamilyEntry(word: "indicate", meaning: "指出、表明", parts: [(.prefix, "in-", "向内/指示"), (.root, "dic", "说"), (.suffix, "-ate", "动词后缀")]),
                RootFamilyEntry(word: "dedicate", meaning: "奉献、专注于", parts: [(.prefix, "de-", "加强"), (.root, "dic", "说/宣称"), (.suffix, "-ate", "动词后缀")]),
                RootFamilyEntry(word: "verdict", meaning: "裁决、定论", parts: [(.prefix, "ver-", "真实"), (.root, "dict", "说")]),
                RootFamilyEntry(word: "dictionary", meaning: "词典", parts: [(.root, "dict", "说/词"), (.suffix, "-ionary", "集合名词后缀")])
            ]
        ),
        RootFamily(
            id: "port", label: "port", variants: ["port"], meaning: "搬运、携带",
            members: [
                RootFamilyEntry(word: "transport", meaning: "运输、交通", parts: [(.prefix, "trans-", "跨越"), (.root, "port", "搬运")]),
                RootFamilyEntry(word: "export", meaning: "出口、输出", parts: [(.prefix, "ex-", "向外"), (.root, "port", "搬运")]),
                RootFamilyEntry(word: "import", meaning: "进口、导入", parts: [(.prefix, "im-", "向内"), (.root, "port", "搬运")]),
                RootFamilyEntry(word: "support", meaning: "支持、支撑", parts: [(.prefix, "sup-", "在下面"), (.root, "port", "搬运/托住")]),
                RootFamilyEntry(word: "report", meaning: "报告、汇报", parts: [(.prefix, "re-", "回"), (.root, "port", "带回")]),
                RootFamilyEntry(word: "portable", meaning: "便携的、轻便的", parts: [(.root, "port", "携带"), (.suffix, "-able", "可…的")]),
                RootFamilyEntry(word: "opportunity", meaning: "机会、时机", parts: [(.prefix, "op-", "朝向"), (.root, "port", "港口"), (.suffix, "-unity", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "struct", label: "struct", variants: ["struct"], meaning: "建造、构造",
            members: [
                RootFamilyEntry(word: "structure", meaning: "结构、构造", parts: [(.root, "struct", "建造"), (.suffix, "-ure", "名词后缀")]),
                RootFamilyEntry(word: "construct", meaning: "建造、构筑", parts: [(.prefix, "con-", "共同"), (.root, "struct", "建造")]),
                RootFamilyEntry(word: "instruct", meaning: "指导、指示", parts: [(.prefix, "in-", "向内"), (.root, "struct", "建造/构建知识")]),
                RootFamilyEntry(word: "instruction", meaning: "指令、说明", parts: [(.prefix, "in-", "向内"), (.root, "struct", "建造"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "destroy", meaning: "破坏、摧毁", parts: [(.prefix, "de-", "向下/反向"), (.root, "stroy", "建造")]),
                RootFamilyEntry(word: "infrastructure", meaning: "基础设施", parts: [(.prefix, "infra-", "在下面"), (.root, "struct", "建造"), (.suffix, "-ure", "名词后缀")]),
                RootFamilyEntry(word: "reconstruct", meaning: "重建、重构", parts: [(.prefix, "re-", "再次"), (.prefix, "con-", "共同"), (.root, "struct", "建造")])
            ]
        ),
        RootFamily(
            id: "vis", label: "vis / vid", variants: ["vis", "vid"], meaning: "看、看见",
            members: [
                RootFamilyEntry(word: "visit", meaning: "拜访、参观", parts: [(.root, "vis", "看"), (.suffix, "-it", "走去")]),
                RootFamilyEntry(word: "visible", meaning: "可见的、明显的", parts: [(.root, "vis", "看"), (.suffix, "-ible", "可…的")]),
                RootFamilyEntry(word: "invisible", meaning: "看不见的", parts: [(.prefix, "in-", "否定"), (.root, "vis", "看"), (.suffix, "-ible", "可…的")]),
                RootFamilyEntry(word: "vision", meaning: "视力、愿景", parts: [(.root, "vis", "看"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "visual", meaning: "视觉的", parts: [(.root, "vis", "看"), (.suffix, "-ual", "形容词后缀")]),
                RootFamilyEntry(word: "revise", meaning: "复习、修订", parts: [(.prefix, "re-", "再次"), (.root, "vis", "看")]),
                RootFamilyEntry(word: "provide", meaning: "提供、供应", parts: [(.prefix, "pro-", "提前"), (.root, "vid", "看/准备")]),
                RootFamilyEntry(word: "advise", meaning: "建议、劝告", parts: [(.prefix, "ad-", "朝向"), (.root, "vis", "看/提出看法")])
            ]
        ),
        RootFamily(
            id: "scrib", label: "scrib / script", variants: ["scrib", "script"], meaning: "写、记录",
            members: [
                RootFamilyEntry(word: "describe", meaning: "描述、形容", parts: [(.prefix, "de-", "向下/完整"), (.root, "scrib", "写")]),
                RootFamilyEntry(word: "description", meaning: "描述、说明", parts: [(.prefix, "de-", "完整"), (.root, "script", "写"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "subscribe", meaning: "订阅、赞同", parts: [(.prefix, "sub-", "在下面"), (.root, "scrib", "写/签名")]),
                RootFamilyEntry(word: "prescribe", meaning: "开处方、规定", parts: [(.prefix, "pre-", "提前"), (.root, "scrib", "写")]),
                RootFamilyEntry(word: "transcript", meaning: "逐字稿、成绩单", parts: [(.prefix, "trans-", "转换"), (.root, "script", "写")]),
                RootFamilyEntry(word: "script", meaning: "脚本、文稿", parts: [(.root, "script", "写")])
            ]
        ),
        RootFamily(
            id: "duc", label: "duc / duct", variants: ["duc", "duct"], meaning: "引导、带来",
            members: [
                RootFamilyEntry(word: "introduce", meaning: "介绍、引入", parts: [(.prefix, "intro-", "向内"), (.root, "duc", "引导")]),
                RootFamilyEntry(word: "produce", meaning: "生产、产生", parts: [(.prefix, "pro-", "向前"), (.root, "duc", "引导")]),
                RootFamilyEntry(word: "product", meaning: "产品、产物", parts: [(.prefix, "pro-", "向前"), (.root, "duct", "引导")]),
                RootFamilyEntry(word: "productive", meaning: "高效的、多产的", parts: [(.prefix, "pro-", "向前"), (.root, "duct", "引导"), (.suffix, "-ive", "形容词后缀")]),
                RootFamilyEntry(word: "reduce", meaning: "减少、降低", parts: [(.prefix, "re-", "向回/向下"), (.root, "duc", "引导")]),
                RootFamilyEntry(word: "educate", meaning: "教育、培养", parts: [(.prefix, "e-", "向外"), (.root, "duc", "引导"), (.suffix, "-ate", "动词后缀")]),
                RootFamilyEntry(word: "conduct", meaning: "实施、引导；行为", parts: [(.prefix, "con-", "共同"), (.root, "duct", "引导")])
            ]
        ),
        RootFamily(
            id: "mit", label: "mit / miss", variants: ["mit", "miss"], meaning: "送、发出",
            members: [
                RootFamilyEntry(word: "submit", meaning: "提交、呈交", parts: [(.prefix, "sub-", "在下面"), (.root, "mit", "送")]),
                RootFamilyEntry(word: "admit", meaning: "承认、准许进入", parts: [(.prefix, "ad-", "朝向"), (.root, "mit", "送")]),
                RootFamilyEntry(word: "permit", meaning: "允许；许可证", parts: [(.prefix, "per-", "通过"), (.root, "mit", "送")]),
                RootFamilyEntry(word: "commit", meaning: "承诺、投入", parts: [(.prefix, "com-", "共同"), (.root, "mit", "送/交付")]),
                RootFamilyEntry(word: "transmit", meaning: "传输、传播", parts: [(.prefix, "trans-", "跨越"), (.root, "mit", "送")]),
                RootFamilyEntry(word: "dismiss", meaning: "解雇、打消、关闭", parts: [(.prefix, "dis-", "分开"), (.root, "miss", "送走")]),
                RootFamilyEntry(word: "promise", meaning: "承诺、保证", parts: [(.prefix, "pro-", "向前"), (.root, "mis", "送出话语")])
            ]
        ),
        RootFamily(
            id: "pos", label: "pos / pon", variants: ["pos", "pon"], meaning: "放、放置",
            members: [
                RootFamilyEntry(word: "propose", meaning: "提议、建议", parts: [(.prefix, "pro-", "向前"), (.root, "pos", "放")]),
                RootFamilyEntry(word: "suppose", meaning: "假设、料想", parts: [(.prefix, "sup-", "在下面"), (.root, "pos", "放")]),
                RootFamilyEntry(word: "expose", meaning: "暴露、接触", parts: [(.prefix, "ex-", "向外"), (.root, "pos", "放")]),
                RootFamilyEntry(word: "oppose", meaning: "反对、对抗", parts: [(.prefix, "op-", "相对"), (.root, "pos", "放")]),
                RootFamilyEntry(word: "compose", meaning: "组成、创作", parts: [(.prefix, "com-", "共同"), (.root, "pos", "放")]),
                RootFamilyEntry(word: "postpone", meaning: "推迟、延期", parts: [(.prefix, "post-", "在后面"), (.root, "pon", "放")]),
                RootFamilyEntry(word: "position", meaning: "位置、职位、立场", parts: [(.root, "pos", "放"), (.suffix, "-ition", "名词后缀")]),
                RootFamilyEntry(word: "component", meaning: "组成部分、元件", parts: [(.prefix, "com-", "共同"), (.root, "pon", "放"), (.suffix, "-ent", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "fer", label: "fer", variants: ["fer"], meaning: "带来、拿、承载",
            members: [
                RootFamilyEntry(word: "prefer", meaning: "更喜欢、偏爱", parts: [(.prefix, "pre-", "在前"), (.root, "fer", "带/放")]),
                RootFamilyEntry(word: "refer", meaning: "提及、参考", parts: [(.prefix, "re-", "回"), (.root, "fer", "带回")]),
                RootFamilyEntry(word: "reference", meaning: "参考、引用", parts: [(.prefix, "re-", "回"), (.root, "fer", "带"), (.suffix, "-ence", "名词后缀")]),
                RootFamilyEntry(word: "offer", meaning: "提供、提议", parts: [(.prefix, "of-", "朝向"), (.root, "fer", "带来")]),
                RootFamilyEntry(word: "differ", meaning: "不同、有差异", parts: [(.prefix, "dif-", "分开"), (.root, "fer", "带走")]),
                RootFamilyEntry(word: "transfer", meaning: "转移、换乘", parts: [(.prefix, "trans-", "跨越"), (.root, "fer", "携带")]),
                RootFamilyEntry(word: "conference", meaning: "会议、研讨会", parts: [(.prefix, "con-", "共同"), (.root, "fer", "带到一起"), (.suffix, "-ence", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "tract", label: "tract", variants: ["tract"], meaning: "拉、抽、拖",
            members: [
                RootFamilyEntry(word: "attract", meaning: "吸引", parts: [(.prefix, "at-", "朝向"), (.root, "tract", "拉")]),
                RootFamilyEntry(word: "attractive", meaning: "有吸引力的", parts: [(.prefix, "at-", "朝向"), (.root, "tract", "拉"), (.suffix, "-ive", "形容词后缀")]),
                RootFamilyEntry(word: "distract", meaning: "分散注意力", parts: [(.prefix, "dis-", "分开"), (.root, "tract", "拉")]),
                RootFamilyEntry(word: "contract", meaning: "合同；收缩", parts: [(.prefix, "con-", "共同"), (.root, "tract", "拉紧")]),
                RootFamilyEntry(word: "extract", meaning: "提取、摘录", parts: [(.prefix, "ex-", "向外"), (.root, "tract", "拉")]),
                RootFamilyEntry(word: "abstract", meaning: "抽象的；摘要", parts: [(.prefix, "abs-", "离开"), (.root, "tract", "抽离")])
            ]
        ),
        RootFamily(
            id: "press", label: "press", variants: ["press"], meaning: "压、按",
            members: [
                RootFamilyEntry(word: "express", meaning: "表达；特快的", parts: [(.prefix, "ex-", "向外"), (.root, "press", "压出")]),
                RootFamilyEntry(word: "expression", meaning: "表达、措辞、神情", parts: [(.prefix, "ex-", "向外"), (.root, "press", "压"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "impress", meaning: "给…留下深刻印象", parts: [(.prefix, "im-", "向内"), (.root, "press", "压入")]),
                RootFamilyEntry(word: "impressive", meaning: "令人印象深刻的", parts: [(.prefix, "im-", "向内"), (.root, "press", "压"), (.suffix, "-ive", "形容词后缀")]),
                RootFamilyEntry(word: "pressure", meaning: "压力", parts: [(.root, "press", "压"), (.suffix, "-ure", "名词后缀")]),
                RootFamilyEntry(word: "depress", meaning: "使沮丧、压低", parts: [(.prefix, "de-", "向下"), (.root, "press", "压")]),
                RootFamilyEntry(word: "compress", meaning: "压缩", parts: [(.prefix, "com-", "共同"), (.root, "press", "压")])
            ]
        ),
        RootFamily(
            id: "ject", label: "ject", variants: ["ject"], meaning: "投、扔、射",
            members: [
                RootFamilyEntry(word: "project", meaning: "项目；投射", parts: [(.prefix, "pro-", "向前"), (.root, "ject", "投")]),
                RootFamilyEntry(word: "reject", meaning: "拒绝、驳回", parts: [(.prefix, "re-", "向回"), (.root, "ject", "扔")]),
                RootFamilyEntry(word: "object", meaning: "物体、目标；反对", parts: [(.prefix, "ob-", "相对"), (.root, "ject", "投")]),
                RootFamilyEntry(word: "subject", meaning: "主题、学科", parts: [(.prefix, "sub-", "在下面"), (.root, "ject", "投/置于")]),
                RootFamilyEntry(word: "inject", meaning: "注射、注入", parts: [(.prefix, "in-", "向内"), (.root, "ject", "射入")])
            ]
        ),
        RootFamily(
            id: "rupt", label: "rupt", variants: ["rupt"], meaning: "破、断裂",
            members: [
                RootFamilyEntry(word: "interrupt", meaning: "打断、中断", parts: [(.prefix, "inter-", "在中间"), (.root, "rupt", "打破")]),
                RootFamilyEntry(word: "disrupt", meaning: "扰乱、颠覆", parts: [(.prefix, "dis-", "分开"), (.root, "rupt", "打破")]),
                RootFamilyEntry(word: "abrupt", meaning: "突然的、唐突的", parts: [(.prefix, "ab-", "离开"), (.root, "rupt", "断裂")]),
                RootFamilyEntry(word: "erupt", meaning: "爆发、喷发", parts: [(.prefix, "e-", "向外"), (.root, "rupt", "破裂")]),
                RootFamilyEntry(word: "bankrupt", meaning: "破产的", parts: [(.prefix, "bank-", "银行/钱柜"), (.root, "rupt", "破裂")]),
                RootFamilyEntry(word: "corrupt", meaning: "腐败的、损坏的", parts: [(.prefix, "cor-", "完全"), (.root, "rupt", "破坏")])
            ]
        ),
        RootFamily(
            id: "cept", label: "cept / ceive / cap", variants: ["cept", "ceiv", "cap"], meaning: "抓、拿、容纳",
            members: [
                RootFamilyEntry(word: "accept", meaning: "接受、认可", parts: [(.prefix, "ac-", "朝向"), (.root, "cept", "拿")]),
                RootFamilyEntry(word: "except", meaning: "除…之外", parts: [(.prefix, "ex-", "向外"), (.root, "cept", "拿出")]),
                RootFamilyEntry(word: "concept", meaning: "概念、观念", parts: [(.prefix, "con-", "共同"), (.root, "cept", "抓住/领会")]),
                RootFamilyEntry(word: "receive", meaning: "收到、接待", parts: [(.prefix, "re-", "回"), (.root, "ceive", "拿")]),
                RootFamilyEntry(word: "perceive", meaning: "察觉、理解", parts: [(.prefix, "per-", "彻底"), (.root, "ceive", "抓住")]),
                RootFamilyEntry(word: "capable", meaning: "有能力的", parts: [(.root, "cap", "容纳/拿"), (.suffix, "-able", "可…的")]),
                RootFamilyEntry(word: "capacity", meaning: "容量、能力", parts: [(.root, "cap", "容纳"), (.suffix, "-acity", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "tain", label: "tain / ten / tin", variants: ["tain", "ten", "tin"], meaning: "保持、握住",
            members: [
                RootFamilyEntry(word: "contain", meaning: "包含、容纳", parts: [(.prefix, "con-", "共同"), (.root, "tain", "握住")]),
                RootFamilyEntry(word: "maintain", meaning: "维持、保养", parts: [(.prefix, "main-", "手"), (.root, "tain", "握住")]),
                RootFamilyEntry(word: "obtain", meaning: "获得、取得", parts: [(.prefix, "ob-", "朝向"), (.root, "tain", "握住")]),
                RootFamilyEntry(word: "retain", meaning: "保留、记住", parts: [(.prefix, "re-", "回"), (.root, "tain", "握住")]),
                RootFamilyEntry(word: "sustain", meaning: "维持、支撑", parts: [(.prefix, "sus-", "在下面"), (.root, "tain", "托住")]),
                RootFamilyEntry(word: "entertain", meaning: "娱乐、款待", parts: [(.prefix, "enter-", "在中间"), (.root, "tain", "保持兴趣")]),
                RootFamilyEntry(word: "continue", meaning: "继续、持续", parts: [(.prefix, "con-", "共同"), (.root, "tin", "保持"), (.suffix, "-ue", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "vent", label: "ven / vent", variants: ["vent", "ven"], meaning: "来、到达",
            members: [
                RootFamilyEntry(word: "event", meaning: "事件、活动", parts: [(.prefix, "e-", "出来"), (.root, "vent", "来")]),
                RootFamilyEntry(word: "prevent", meaning: "阻止、预防", parts: [(.prefix, "pre-", "提前"), (.root, "vent", "来/挡住")]),
                RootFamilyEntry(word: "invent", meaning: "发明、创造", parts: [(.prefix, "in-", "进入"), (.root, "vent", "来到/发现")]),
                RootFamilyEntry(word: "convenient", meaning: "方便的、便利的", parts: [(.prefix, "con-", "共同"), (.root, "ven", "来/合拍"), (.suffix, "-ient", "形容词后缀")]),
                RootFamilyEntry(word: "adventure", meaning: "冒险、奇遇", parts: [(.prefix, "ad-", "朝向"), (.root, "vent", "到来"), (.suffix, "-ure", "名词后缀")]),
                RootFamilyEntry(word: "revenue", meaning: "收入、营收", parts: [(.prefix, "re-", "回"), (.root, "ven", "来"), (.suffix, "-ue", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "vert", label: "vert / vers", variants: ["vert", "vers"], meaning: "转、转向",
            members: [
                RootFamilyEntry(word: "conversation", meaning: "对话、交谈", parts: [(.prefix, "con-", "共同"), (.root, "vers", "转/来回交流"), (.suffix, "-ation", "名词后缀")]),
                RootFamilyEntry(word: "convert", meaning: "转换、转变", parts: [(.prefix, "con-", "共同/完全"), (.root, "vert", "转")]),
                RootFamilyEntry(word: "reverse", meaning: "反转、相反的", parts: [(.prefix, "re-", "向回"), (.root, "vers", "转")]),
                RootFamilyEntry(word: "diverse", meaning: "多样的、不同的", parts: [(.prefix, "di-", "分开"), (.root, "vers", "转")]),
                RootFamilyEntry(word: "version", meaning: "版本、说法", parts: [(.root, "vers", "转"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "advertise", meaning: "打广告、宣传", parts: [(.prefix, "ad-", "朝向"), (.root, "vert", "转向注意"), (.suffix, "-ise", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "form", label: "form", variants: ["form"], meaning: "形状、形式",
            members: [
                RootFamilyEntry(word: "inform", meaning: "通知、告知", parts: [(.prefix, "in-", "向内"), (.root, "form", "形成观念")]),
                RootFamilyEntry(word: "information", meaning: "信息、资料", parts: [(.prefix, "in-", "向内"), (.root, "form", "形式"), (.suffix, "-ation", "名词后缀")]),
                RootFamilyEntry(word: "perform", meaning: "表演、执行", parts: [(.prefix, "per-", "彻底"), (.root, "form", "成型")]),
                RootFamilyEntry(word: "transform", meaning: "转变、改造", parts: [(.prefix, "trans-", "跨越"), (.root, "form", "形状")]),
                RootFamilyEntry(word: "formal", meaning: "正式的", parts: [(.root, "form", "形式"), (.suffix, "-al", "形容词后缀")]),
                RootFamilyEntry(word: "informal", meaning: "非正式的", parts: [(.prefix, "in-", "否定"), (.root, "form", "形式"), (.suffix, "-al", "形容词后缀")]),
                RootFamilyEntry(word: "platform", meaning: "平台、站台", parts: [(.prefix, "plat-", "平"), (.root, "form", "形状")])
            ]
        ),
        RootFamily(
            id: "act", label: "act / ag", variants: ["act"], meaning: "做、行动",
            members: [
                RootFamilyEntry(word: "action", meaning: "行动、动作", parts: [(.root, "act", "行动"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "active", meaning: "积极的、活跃的", parts: [(.root, "act", "行动"), (.suffix, "-ive", "形容词后缀")]),
                RootFamilyEntry(word: "react", meaning: "反应、回应", parts: [(.prefix, "re-", "回"), (.root, "act", "行动")]),
                RootFamilyEntry(word: "interact", meaning: "互动、交流", parts: [(.prefix, "inter-", "相互"), (.root, "act", "行动")]),
                RootFamilyEntry(word: "transaction", meaning: "交易、办理", parts: [(.prefix, "trans-", "跨越"), (.root, "act", "行动"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "exact", meaning: "精确的、确切的", parts: [(.prefix, "ex-", "彻底"), (.root, "act", "推演/完成")])
            ]
        ),
        RootFamily(
            id: "mot", label: "mov / mot / mob", variants: ["mov", "mot", "mob"], meaning: "移动、动",
            members: [
                RootFamilyEntry(word: "move", meaning: "移动、搬家", parts: [(.root, "mov", "移动")]),
                RootFamilyEntry(word: "remove", meaning: "移除、去掉", parts: [(.prefix, "re-", "向回"), (.root, "mov", "移动")]),
                RootFamilyEntry(word: "promote", meaning: "促进、晋升、推广", parts: [(.prefix, "pro-", "向前"), (.root, "mot", "移动")]),
                RootFamilyEntry(word: "remote", meaning: "远程的、偏远的", parts: [(.prefix, "re-", "向后/远离"), (.root, "mot", "移动")]),
                RootFamilyEntry(word: "emotion", meaning: "情绪、情感", parts: [(.prefix, "e-", "向外"), (.root, "mot", "动"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "motivate", meaning: "激励、激发", parts: [(.root, "mot", "推动"), (.suffix, "-ivate", "动词后缀")]),
                RootFamilyEntry(word: "commute", meaning: "通勤、上下班往返", parts: [(.prefix, "com-", "共同"), (.root, "mut", "交换/移动")])
            ]
        ),
        RootFamily(
            id: "gress", label: "grad / gress", variants: ["grad", "gress"], meaning: "步、走、级",
            members: [
                RootFamilyEntry(word: "progress", meaning: "进步、进展", parts: [(.prefix, "pro-", "向前"), (.root, "gress", "走")]),
                RootFamilyEntry(word: "graduate", meaning: "毕业；毕业生", parts: [(.root, "grad", "等级/步"), (.suffix, "-uate", "动词后缀")]),
                RootFamilyEntry(word: "gradual", meaning: "逐渐的", parts: [(.root, "grad", "步"), (.suffix, "-ual", "形容词后缀")]),
                RootFamilyEntry(word: "upgrade", meaning: "升级、提升", parts: [(.prefix, "up-", "向上"), (.root, "grad", "等级")]),
                RootFamilyEntry(word: "aggressive", meaning: "进取的、有攻击性的", parts: [(.prefix, "ag-", "朝向"), (.root, "gress", "走"), (.suffix, "-ive", "形容词后缀")]),
                RootFamilyEntry(word: "ingredient", meaning: "成分、配料", parts: [(.prefix, "in-", "进入"), (.root, "gred", "走入"), (.suffix, "-ient", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "cred", label: "cred", variants: ["cred"], meaning: "相信、信任",
            members: [
                RootFamilyEntry(word: "credit", meaning: "信用、学分、功劳", parts: [(.root, "cred", "相信"), (.suffix, "-it", "名词后缀")]),
                RootFamilyEntry(word: "credible", meaning: "可信的、可靠的", parts: [(.root, "cred", "相信"), (.suffix, "-ible", "可…的")]),
                RootFamilyEntry(word: "incredible", meaning: "难以置信的、极好的", parts: [(.prefix, "in-", "否定"), (.root, "cred", "相信"), (.suffix, "-ible", "可…的")]),
                RootFamilyEntry(word: "credential", meaning: "资历、凭证", parts: [(.root, "cred", "信任"), (.suffix, "-ential", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "sign", label: "sign", variants: ["sign"], meaning: "标记、记号",
            members: [
                RootFamilyEntry(word: "signal", meaning: "信号、示意", parts: [(.root, "sign", "标记"), (.suffix, "-al", "名词后缀")]),
                RootFamilyEntry(word: "design", meaning: "设计、构思", parts: [(.prefix, "de-", "向下/标出"), (.root, "sign", "标记")]),
                RootFamilyEntry(word: "assign", meaning: "分配、指派", parts: [(.prefix, "as-", "朝向"), (.root, "sign", "标记")]),
                RootFamilyEntry(word: "resign", meaning: "辞职、放弃", parts: [(.prefix, "re-", "回/退回"), (.root, "sign", "签名")]),
                RootFamilyEntry(word: "signature", meaning: "签名、标志性的", parts: [(.root, "sign", "标记"), (.suffix, "-ature", "名词后缀")]),
                RootFamilyEntry(word: "significant", meaning: "重要的、显著的", parts: [(.root, "sign", "标记"), (.root, "fic", "做"), (.suffix, "-ant", "形容词后缀")])
            ]
        ),
        RootFamily(
            id: "solv", label: "solv / solu", variants: ["solv", "solu"], meaning: "解开、松开",
            members: [
                RootFamilyEntry(word: "solve", meaning: "解决、解答", parts: [(.root, "solv", "解开")]),
                RootFamilyEntry(word: "resolve", meaning: "解决、下决心", parts: [(.prefix, "re-", "再次/彻底"), (.root, "solv", "解开")]),
                RootFamilyEntry(word: "solution", meaning: "解决办法、方案", parts: [(.root, "solu", "解开"), (.suffix, "-tion", "名词后缀")]),
                RootFamilyEntry(word: "resolution", meaning: "决心、决议、分辨率", parts: [(.prefix, "re-", "彻底"), (.root, "solu", "解开"), (.suffix, "-tion", "名词后缀")]),
                RootFamilyEntry(word: "absolute", meaning: "绝对的、完全的", parts: [(.prefix, "ab-", "离开/脱离束缚"), (.root, "solu", "解开"), (.suffix, "-te", "形容词后缀")])
            ]
        ),
        RootFamily(
            id: "sens", label: "sens / sent", variants: ["sens", "sent"], meaning: "感觉、判断",
            members: [
                RootFamilyEntry(word: "sense", meaning: "感觉、意义、意识", parts: [(.root, "sens", "感觉")]),
                RootFamilyEntry(word: "sensitive", meaning: "敏感的、体贴的", parts: [(.root, "sens", "感觉"), (.suffix, "-itive", "形容词后缀")]),
                RootFamilyEntry(word: "sensible", meaning: "明智的、合情理的", parts: [(.root, "sens", "感觉/理智"), (.suffix, "-ible", "可…的")]),
                RootFamilyEntry(word: "consent", meaning: "同意、赞成", parts: [(.prefix, "con-", "共同"), (.root, "sent", "感受/意见")]),
                RootFamilyEntry(word: "consensus", meaning: "共识、一致意见", parts: [(.prefix, "con-", "共同"), (.root, "sens", "感觉"), (.suffix, "-us", "名词后缀")]),
                RootFamilyEntry(word: "nonsense", meaning: "胡说、无意义的话", parts: [(.prefix, "non-", "无"), (.root, "sens", "意义")])
            ]
        ),
        RootFamily(
            id: "fac", label: "fac / fect / fic", variants: ["fact", "fect", "fic"], meaning: "做、制造",
            members: [
                RootFamilyEntry(word: "effect", meaning: "效果、影响", parts: [(.prefix, "ef-", "出来"), (.root, "fect", "做")]),
                RootFamilyEntry(word: "effective", meaning: "有效的、起作用的", parts: [(.prefix, "ef-", "出来"), (.root, "fect", "做"), (.suffix, "-ive", "形容词后缀")]),
                RootFamilyEntry(word: "affect", meaning: "影响、打动", parts: [(.prefix, "af-", "朝向"), (.root, "fect", "作用")]),
                RootFamilyEntry(word: "efficient", meaning: "高效的", parts: [(.prefix, "ef-", "出来"), (.root, "fic", "做"), (.suffix, "-ient", "形容词后缀")]),
                RootFamilyEntry(word: "perfect", meaning: "完美的；完善", parts: [(.prefix, "per-", "彻底"), (.root, "fect", "做好")]),
                RootFamilyEntry(word: "benefit", meaning: "益处、受益", parts: [(.prefix, "bene-", "好"), (.root, "fit", "做")]),
                RootFamilyEntry(word: "clarify", meaning: "澄清、说明清楚", parts: [(.root, "clar", "清楚"), (.suffix, "-ify", "使成为")]),
                RootFamilyEntry(word: "simplify", meaning: "简化", parts: [(.root, "simpl", "简单"), (.suffix, "-ify", "使成为")]),
                RootFamilyEntry(word: "satisfy", meaning: "使满意", parts: [(.root, "satis", "足够"), (.suffix, "-ify", "使成为")])
            ]
        ),
        RootFamily(
            id: "fin", label: "fin", variants: ["fin"], meaning: "结束、界限",
            members: [
                RootFamilyEntry(word: "finish", meaning: "完成、结束", parts: [(.root, "fin", "结束"), (.suffix, "-ish", "动词后缀")]),
                RootFamilyEntry(word: "final", meaning: "最终的", parts: [(.root, "fin", "结束"), (.suffix, "-al", "形容词后缀")]),
                RootFamilyEntry(word: "define", meaning: "定义、界定", parts: [(.prefix, "de-", "向下/划出"), (.root, "fin", "界限")]),
                RootFamilyEntry(word: "definite", meaning: "明确的、肯定的", parts: [(.prefix, "de-", "划出"), (.root, "fin", "界限"), (.suffix, "-ite", "形容词后缀")]),
                RootFamilyEntry(word: "definitely", meaning: "肯定地、当然", parts: [(.prefix, "de-", "划出"), (.root, "fin", "界限"), (.suffix, "-ly", "副词后缀")]),
                RootFamilyEntry(word: "refine", meaning: "改进、提炼", parts: [(.prefix, "re-", "再次"), (.root, "fin", "精炼/界限")]),
                RootFamilyEntry(word: "finance", meaning: "金融、财务", parts: [(.root, "fin", "结算/资金"), (.suffix, "-ance", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "flu", label: "flu", variants: ["flu"], meaning: "流、流动",
            members: [
                RootFamilyEntry(word: "fluent", meaning: "流利的、流畅的", parts: [(.root, "flu", "流"), (.suffix, "-ent", "形容词后缀")]),
                RootFamilyEntry(word: "fluency", meaning: "流利度、流畅度", parts: [(.root, "flu", "流"), (.suffix, "-ency", "名词后缀")]),
                RootFamilyEntry(word: "influence", meaning: "影响、影响力", parts: [(.prefix, "in-", "向内"), (.root, "flu", "流入"), (.suffix, "-ence", "名词后缀")]),
                RootFamilyEntry(word: "fluid", meaning: "流畅的；液体", parts: [(.root, "flu", "流"), (.suffix, "-id", "形容词后缀")]),
                RootFamilyEntry(word: "fluctuate", meaning: "波动、起伏", parts: [(.root, "fluct", "波浪/流"), (.suffix, "-uate", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "gen", label: "gen", variants: ["gen"], meaning: "产生、种类",
            members: [
                RootFamilyEntry(word: "generate", meaning: "生成、产生", parts: [(.root, "gen", "产生"), (.suffix, "-erate", "动词后缀")]),
                RootFamilyEntry(word: "generation", meaning: "一代人、生成", parts: [(.root, "gen", "产生"), (.suffix, "-eration", "名词后缀")]),
                RootFamilyEntry(word: "general", meaning: "普遍的、大致的", parts: [(.root, "gen", "种类/全体"), (.suffix, "-eral", "形容词后缀")]),
                RootFamilyEntry(word: "generous", meaning: "慷慨的、大方的", parts: [(.root, "gen", "出身高贵/宽厚"), (.suffix, "-erous", "形容词后缀")]),
                RootFamilyEntry(word: "genuine", meaning: "真诚的、真正的", parts: [(.root, "gen", "天生/真实"), (.suffix, "-uine", "形容词后缀")])
            ]
        ),
        RootFamily(
            id: "lect", label: "lect / leg", variants: ["lect"], meaning: "挑选、读",
            members: [
                RootFamilyEntry(word: "select", meaning: "选择、挑选", parts: [(.prefix, "se-", "分开"), (.root, "lect", "挑")]),
                RootFamilyEntry(word: "collect", meaning: "收集、聚集", parts: [(.prefix, "col-", "共同"), (.root, "lect", "挑到一起")]),
                RootFamilyEntry(word: "elect", meaning: "选举、推选", parts: [(.prefix, "e-", "向外"), (.root, "lect", "挑出")]),
                RootFamilyEntry(word: "lecture", meaning: "讲座、讲课", parts: [(.root, "lect", "读/讲"), (.suffix, "-ure", "名词后缀")]),
                RootFamilyEntry(word: "reflect", meaning: "反思、反映", parts: [(.prefix, "re-", "向回"), (.root, "flect", "弯曲/折射")])
            ]
        ),
        RootFamily(
            id: "loc", label: "loc", variants: ["loc"], meaning: "地方、位置",
            members: [
                RootFamilyEntry(word: "local", meaning: "本地的、当地的", parts: [(.root, "loc", "地方"), (.suffix, "-al", "形容词后缀")]),
                RootFamilyEntry(word: "locate", meaning: "定位、位于", parts: [(.root, "loc", "地方"), (.suffix, "-ate", "动词后缀")]),
                RootFamilyEntry(word: "location", meaning: "位置、地点", parts: [(.root, "loc", "地方"), (.suffix, "-ation", "名词后缀")]),
                RootFamilyEntry(word: "allocate", meaning: "分配、拨出", parts: [(.prefix, "al-", "朝向"), (.root, "loc", "地方"), (.suffix, "-ate", "动词后缀")]),
                RootFamilyEntry(word: "relocate", meaning: "搬迁、重新安置", parts: [(.prefix, "re-", "重新"), (.root, "loc", "地方"), (.suffix, "-ate", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "mem", label: "mem / mind", variants: ["mem", "mind"], meaning: "记忆、想起",
            members: [
                RootFamilyEntry(word: "memory", meaning: "记忆、回忆", parts: [(.root, "mem", "记忆"), (.suffix, "-ory", "名词后缀")]),
                RootFamilyEntry(word: "memorize", meaning: "记住、背诵", parts: [(.root, "mem", "记忆"), (.suffix, "-orize", "动词后缀")]),
                RootFamilyEntry(word: "remember", meaning: "记得、想起", parts: [(.prefix, "re-", "再次"), (.root, "mem", "记忆")]),
                RootFamilyEntry(word: "remind", meaning: "提醒、使想起", parts: [(.prefix, "re-", "再次"), (.root, "mind", "头脑/记住")]),
                RootFamilyEntry(word: "memorable", meaning: "难忘的", parts: [(.root, "mem", "记忆"), (.suffix, "-orable", "可…的")])
            ]
        ),
        RootFamily(
            id: "nat", label: "nat", variants: ["nat"], meaning: "出生、自然",
            members: [
                RootFamilyEntry(word: "native", meaning: "母语的、本地的", parts: [(.root, "nat", "出生"), (.suffix, "-ive", "形容词后缀")]),
                RootFamilyEntry(word: "nature", meaning: "自然、本质", parts: [(.root, "nat", "天生"), (.suffix, "-ure", "名词后缀")]),
                RootFamilyEntry(word: "natural", meaning: "自然的、地道的", parts: [(.root, "nat", "天生"), (.suffix, "-ural", "形容词后缀")]),
                RootFamilyEntry(word: "nation", meaning: "国家、民族", parts: [(.root, "nat", "出生"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "international", meaning: "国际的", parts: [(.prefix, "inter-", "在…之间"), (.root, "nat", "国家"), (.suffix, "-ional", "形容词后缀")])
            ]
        ),
        RootFamily(
            id: "nov", label: "nov", variants: ["nov"], meaning: "新、更新",
            members: [
                RootFamilyEntry(word: "novel", meaning: "新奇的；小说", parts: [(.root, "nov", "新"), (.suffix, "-el", "后缀")]),
                RootFamilyEntry(word: "innovate", meaning: "创新、革新", parts: [(.prefix, "in-", "向内/使"), (.root, "nov", "新"), (.suffix, "-ate", "动词后缀")]),
                RootFamilyEntry(word: "innovation", meaning: "创新、新方法", parts: [(.prefix, "in-", "使"), (.root, "nov", "新"), (.suffix, "-ation", "名词后缀")]),
                RootFamilyEntry(word: "renovate", meaning: "翻新、整修", parts: [(.prefix, "re-", "再次"), (.root, "nov", "新"), (.suffix, "-ate", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "opt", label: "opt", variants: ["opt"], meaning: "选择、最佳",
            members: [
                RootFamilyEntry(word: "option", meaning: "选项、选择", parts: [(.root, "opt", "选择"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "optional", meaning: "可选的、非强制的", parts: [(.root, "opt", "选择"), (.suffix, "-ional", "形容词后缀")]),
                RootFamilyEntry(word: "adopt", meaning: "采用、收养", parts: [(.prefix, "ad-", "朝向"), (.root, "opt", "选择")]),
                RootFamilyEntry(word: "optimize", meaning: "优化、使最有效", parts: [(.root, "optim", "最好"), (.suffix, "-ize", "动词后缀")]),
                RootFamilyEntry(word: "optimistic", meaning: "乐观的", parts: [(.root, "optim", "最好"), (.suffix, "-istic", "形容词后缀")])
            ]
        ),
        RootFamily(
            id: "par", label: "par / pair", variants: ["par", "pair"], meaning: "准备、平等、配对",
            members: [
                RootFamilyEntry(word: "prepare", meaning: "准备、预备", parts: [(.prefix, "pre-", "提前"), (.root, "par", "准备")]),
                RootFamilyEntry(word: "repair", meaning: "修理、修复", parts: [(.prefix, "re-", "再次"), (.root, "pair", "准备好")]),
                RootFamilyEntry(word: "compare", meaning: "比较、对比", parts: [(.prefix, "com-", "共同"), (.root, "par", "平等/并列")]),
                RootFamilyEntry(word: "separate", meaning: "分开的；分离", parts: [(.prefix, "se-", "分开"), (.root, "par", "安排"), (.suffix, "-ate", "后缀")]),
                RootFamilyEntry(word: "parallel", meaning: "平行的、类似的", parts: [(.prefix, "para-", "并排"), (.root, "allel", "彼此")])
            ]
        ),
        RootFamily(
            id: "pend", label: "pend / pens", variants: ["pend", "pens"], meaning: "悬挂、称重、花费",
            members: [
                RootFamilyEntry(word: "depend", meaning: "依靠、取决于", parts: [(.prefix, "de-", "向下"), (.root, "pend", "挂在…上")]),
                RootFamilyEntry(word: "independent", meaning: "独立的、自主的", parts: [(.prefix, "in-", "否定"), (.prefix, "de-", "向下"), (.root, "pend", "依靠"), (.suffix, "-ent", "形容词后缀")]),
                RootFamilyEntry(word: "spend", meaning: "花费、度过", parts: [(.prefix, "s-", "向外"), (.root, "pend", "称重/支付")]),
                RootFamilyEntry(word: "expensive", meaning: "昂贵的", parts: [(.prefix, "ex-", "向外"), (.root, "pens", "花费"), (.suffix, "-ive", "形容词后缀")]),
                RootFamilyEntry(word: "suspend", meaning: "暂停、悬挂", parts: [(.prefix, "sus-", "在下面"), (.root, "pend", "挂")]),
                RootFamilyEntry(word: "compensate", meaning: "补偿、弥补", parts: [(.prefix, "com-", "共同"), (.root, "pens", "称重/平衡"), (.suffix, "-ate", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "plic", label: "plic / ply / plex", variants: ["plic", "plex"], meaning: "折叠、重、配合",
            members: [
                RootFamilyEntry(word: "apply", meaning: "申请、应用", parts: [(.prefix, "ap-", "朝向"), (.root, "ply", "贴合/折叠")]),
                RootFamilyEntry(word: "reply", meaning: "回复、回答", parts: [(.prefix, "re-", "向回"), (.root, "ply", "折回")]),
                RootFamilyEntry(word: "imply", meaning: "暗示、隐含", parts: [(.prefix, "im-", "向内"), (.root, "ply", "折叠")]),
                RootFamilyEntry(word: "complicated", meaning: "复杂的", parts: [(.prefix, "com-", "共同"), (.root, "plic", "折叠"), (.suffix, "-ated", "形容词后缀")]),
                RootFamilyEntry(word: "complex", meaning: "复杂的；综合体", parts: [(.prefix, "com-", "共同"), (.root, "plex", "交织")]),
                RootFamilyEntry(word: "explicit", meaning: "明确的、直白的", parts: [(.prefix, "ex-", "向外"), (.root, "plic", "展开"), (.suffix, "-it", "形容词后缀")]),
                RootFamilyEntry(word: "duplicate", meaning: "复制；重复的", parts: [(.prefix, "du-", "二"), (.root, "plic", "折"), (.suffix, "-ate", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "prim", label: "prim / prior", variants: ["prim", "prior"], meaning: "第一、首要",
            members: [
                RootFamilyEntry(word: "primary", meaning: "首要的、初级的", parts: [(.root, "prim", "第一"), (.suffix, "-ary", "形容词后缀")]),
                RootFamilyEntry(word: "priority", meaning: "优先事项", parts: [(.root, "prior", "更靠前"), (.suffix, "-ity", "名词后缀")]),
                RootFamilyEntry(word: "prioritize", meaning: "按优先级排序、优先处理", parts: [(.root, "prior", "优先"), (.suffix, "-itize", "动词后缀")]),
                RootFamilyEntry(word: "principle", meaning: "原则、原理", parts: [(.root, "prin", "第一"), (.root, "cip", "拿/主导"), (.suffix, "-le", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "quest", label: "quest / quir", variants: ["quest", "quir"], meaning: "询问、寻求",
            members: [
                RootFamilyEntry(word: "question", meaning: "问题；质疑", parts: [(.root, "quest", "询问"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "request", meaning: "请求、要求", parts: [(.prefix, "re-", "再/加强"), (.root, "quest", "询问")]),
                RootFamilyEntry(word: "require", meaning: "需要、要求", parts: [(.prefix, "re-", "加强"), (.root, "quir", "寻求")]),
                RootFamilyEntry(word: "acquire", meaning: "习得、获得", parts: [(.prefix, "ac-", "朝向"), (.root, "quir", "寻求")]),
                RootFamilyEntry(word: "inquire", meaning: "询问、打听", parts: [(.prefix, "in-", "向内"), (.root, "quir", "寻求")])
            ]
        ),
        RootFamily(
            id: "serv", label: "serv", variants: ["serv"], meaning: "保持、服务、守护",
            members: [
                RootFamilyEntry(word: "serve", meaning: "服务、供应", parts: [(.root, "serv", "服务")]),
                RootFamilyEntry(word: "service", meaning: "服务、业务", parts: [(.root, "serv", "服务"), (.suffix, "-ice", "名词后缀")]),
                RootFamilyEntry(word: "reserve", meaning: "预订、保留", parts: [(.prefix, "re-", "向回/留存"), (.root, "serv", "保持")]),
                RootFamilyEntry(word: "reservation", meaning: "预订、预约", parts: [(.prefix, "re-", "留存"), (.root, "serv", "保持"), (.suffix, "-ation", "名词后缀")]),
                RootFamilyEntry(word: "preserve", meaning: "保存、保护", parts: [(.prefix, "pre-", "提前"), (.root, "serv", "守护")]),
                RootFamilyEntry(word: "observe", meaning: "观察、遵守", parts: [(.prefix, "ob-", "在前面"), (.root, "serv", "守看")]),
                RootFamilyEntry(word: "deserve", meaning: "值得、应得", parts: [(.prefix, "de-", "完全"), (.root, "serv", "服务/付出")])
            ]
        ),
        RootFamily(
            id: "sist", label: "sist / sta / stit", variants: ["sist", "stat", "stit"], meaning: "站立、坚持",
            members: [
                RootFamilyEntry(word: "assist", meaning: "协助、帮助", parts: [(.prefix, "as-", "在旁边"), (.root, "sist", "站立")]),
                RootFamilyEntry(word: "consist", meaning: "由…组成", parts: [(.prefix, "con-", "共同"), (.root, "sist", "站在一起")]),
                RootFamilyEntry(word: "consistent", meaning: "一致的、持之以恒的", parts: [(.prefix, "con-", "共同"), (.root, "sist", "站稳"), (.suffix, "-ent", "形容词后缀")]),
                RootFamilyEntry(word: "insist", meaning: "坚持、坚决要求", parts: [(.prefix, "in-", "在…上"), (.root, "sist", "站定")]),
                RootFamilyEntry(word: "resist", meaning: "抵抗、忍住", parts: [(.prefix, "re-", "反向"), (.root, "sist", "站立")]),
                RootFamilyEntry(word: "persist", meaning: "坚持不懈", parts: [(.prefix, "per-", "自始至终"), (.root, "sist", "站立")]),
                RootFamilyEntry(word: "exist", meaning: "存在", parts: [(.prefix, "ex-", "出来"), (.root, "sist", "站立")])
            ]
        ),
        RootFamily(
            id: "sum", label: "sum / sump", variants: ["sum", "sump"], meaning: "拿、总计",
            members: [
                RootFamilyEntry(word: "summary", meaning: "总结、摘要", parts: [(.root, "sum", "总计"), (.suffix, "-ary", "名词后缀")]),
                RootFamilyEntry(word: "summarize", meaning: "总结、概括", parts: [(.root, "sum", "总计"), (.suffix, "-arize", "动词后缀")]),
                RootFamilyEntry(word: "assume", meaning: "假设、认为", parts: [(.prefix, "as-", "朝向"), (.root, "sum", "拿取")]),
                RootFamilyEntry(word: "consume", meaning: "消耗、消费", parts: [(.prefix, "con-", "完全"), (.root, "sum", "拿光")]),
                RootFamilyEntry(word: "resume", meaning: "恢复继续；简历", parts: [(.prefix, "re-", "重新"), (.root, "sum", "拿起")])
            ]
        ),
        RootFamily(
            id: "tend", label: "tend / tens / tent", variants: ["tend", "tens", "tent"], meaning: "伸展、趋向",
            members: [
                RootFamilyEntry(word: "attend", meaning: "参加、出席", parts: [(.prefix, "at-", "朝向"), (.root, "tend", "伸展/关注")]),
                RootFamilyEntry(word: "attention", meaning: "注意力、关注", parts: [(.prefix, "at-", "朝向"), (.root, "tent", "伸展"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "extend", meaning: "延长、扩展", parts: [(.prefix, "ex-", "向外"), (.root, "tend", "伸展")]),
                RootFamilyEntry(word: "intend", meaning: "打算、计划", parts: [(.prefix, "in-", "向内/目标"), (.root, "tend", "伸展")]),
                RootFamilyEntry(word: "pretend", meaning: "假装", parts: [(.prefix, "pre-", "在前面"), (.root, "tend", "拉起帷幕")]),
                RootFamilyEntry(word: "intense", meaning: "强烈的、紧张的", parts: [(.prefix, "in-", "加强"), (.root, "tens", "拉紧")]),
                RootFamilyEntry(word: "potential", meaning: "潜力；潜在的", parts: [(.root, "pot", "力量"), (.suffix, "-ential", "形容词后缀")])
            ]
        ),
        RootFamily(
            id: "trib", label: "trib", variants: ["trib"], meaning: "给予、分配",
            members: [
                RootFamilyEntry(word: "contribute", meaning: "贡献、促成", parts: [(.prefix, "con-", "共同"), (.root, "trib", "给予"), (.suffix, "-ute", "动词后缀")]),
                RootFamilyEntry(word: "distribute", meaning: "分发、分配", parts: [(.prefix, "dis-", "分开"), (.root, "trib", "给予"), (.suffix, "-ute", "动词后缀")]),
                RootFamilyEntry(word: "attribute", meaning: "归因于；属性", parts: [(.prefix, "at-", "朝向"), (.root, "trib", "给予"), (.suffix, "-ute", "后缀")]),
                RootFamilyEntry(word: "tribute", meaning: "致敬、赞颂", parts: [(.root, "trib", "献给"), (.suffix, "-ute", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "val", label: "val / vail", variants: ["val", "vail"], meaning: "价值、强壮、有效",
            members: [
                RootFamilyEntry(word: "value", meaning: "价值；重视", parts: [(.root, "val", "价值")]),
                RootFamilyEntry(word: "valuable", meaning: "有价值的、宝贵的", parts: [(.root, "val", "价值"), (.suffix, "-uable", "可…的")]),
                RootFamilyEntry(word: "evaluate", meaning: "评估、评价", parts: [(.prefix, "e-", "向外"), (.root, "val", "价值"), (.suffix, "-uate", "动词后缀")]),
                RootFamilyEntry(word: "valid", meaning: "有效的、合理的", parts: [(.root, "val", "强壮/有效"), (.suffix, "-id", "形容词后缀")]),
                RootFamilyEntry(word: "available", meaning: "可用的、有空的", parts: [(.prefix, "a-", "加强"), (.root, "vail", "有效/可利用"), (.suffix, "-able", "可…的")]),
                RootFamilyEntry(word: "equivalent", meaning: "等价的、相当于", parts: [(.prefix, "equi-", "相等"), (.root, "val", "价值"), (.suffix, "-ent", "形容词后缀")])
            ]
        ),
        RootFamily(
            id: "voc", label: "voc / vok", variants: ["voc", "vok"], meaning: "喊、声音、叫",
            members: [
                RootFamilyEntry(word: "voice", meaning: "声音、表达意见", parts: [(.root, "voc", "声音")]),
                RootFamilyEntry(word: "vocal", meaning: "声音的、直言的", parts: [(.root, "voc", "声音"), (.suffix, "-al", "形容词后缀")]),
                RootFamilyEntry(word: "vocabulary", meaning: "词汇、词库", parts: [(.root, "voc", "称呼/词"), (.suffix, "-abulary", "名词后缀")]),
                RootFamilyEntry(word: "advocate", meaning: "提倡、拥护", parts: [(.prefix, "ad-", "朝向"), (.root, "voc", "呼喊"), (.suffix, "-ate", "动词后缀")]),
                RootFamilyEntry(word: "provoke", meaning: "激起、挑起", parts: [(.prefix, "pro-", "向前"), (.root, "vok", "喊出")])
            ]
        ),
        RootFamily(
            id: "volv", label: "volv / volut", variants: ["volv", "volut"], meaning: "滚、转、卷入",
            members: [
                RootFamilyEntry(word: "involve", meaning: "涉及、包含", parts: [(.prefix, "in-", "向内"), (.root, "volv", "卷入")]),
                RootFamilyEntry(word: "evolve", meaning: "演变、进化", parts: [(.prefix, "e-", "向外"), (.root, "volv", "展开/滚动")]),
                RootFamilyEntry(word: "revolve", meaning: "围绕…旋转", parts: [(.prefix, "re-", "反复"), (.root, "volv", "转")]),
                RootFamilyEntry(word: "revolution", meaning: "变革、革命", parts: [(.prefix, "re-", "翻转"), (.root, "volut", "转"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "volunteer", meaning: "志愿者；自愿做", parts: [(.root, "vol", "意愿"), (.suffix, "-unteer", "人")])
            ]
        ),
        RootFamily(
            id: "fort", label: "fort / ford", variants: ["fort", "ford"], meaning: "强壮、力量、支撑",
            members: [
                RootFamilyEntry(word: "comfort", meaning: "舒适、安慰", parts: [(.prefix, "com-", "共同/加强"), (.root, "fort", "力量")]),
                RootFamilyEntry(word: "comfortable", meaning: "舒服的、自在的", parts: [(.prefix, "com-", "加强"), (.root, "fort", "力量"), (.suffix, "-able", "形容词后缀")]),
                RootFamilyEntry(word: "uncomfortable", meaning: "不舒服的、尴尬的", parts: [(.prefix, "un-", "否定"), (.prefix, "com-", "加强"), (.root, "fort", "力量"), (.suffix, "-able", "形容词后缀")]),
                RootFamilyEntry(word: "effort", meaning: "努力、精力", parts: [(.prefix, "ef-", "向外"), (.root, "fort", "使出力气")]),
                RootFamilyEntry(word: "reinforce", meaning: "加强、巩固", parts: [(.prefix, "re-", "再次"), (.prefix, "in-", "向内"), (.root, "forc", "力量")]),
                RootFamilyEntry(word: "afford", meaning: "负担得起、抽得出", parts: [(.prefix, "af-", "朝向"), (.root, "ford", "推进/承受")]),
                RootFamilyEntry(word: "affordable", meaning: "价格合理的、负担得起的", parts: [(.prefix, "af-", "朝向"), (.root, "ford", "承受"), (.suffix, "-able", "可…的")])
            ]
        ),
        RootFamily(
            id: "mend", label: "mend / mand", variants: ["mend", "mand"], meaning: "托付、命令、修补",
            members: [
                RootFamilyEntry(word: "recommend", meaning: "推荐、建议", parts: [(.prefix, "re-", "再次"), (.prefix, "com-", "共同"), (.root, "mend", "托付/称赞")]),
                RootFamilyEntry(word: "recommendation", meaning: "推荐、建议", parts: [(.prefix, "re-", "再次"), (.prefix, "com-", "共同"), (.root, "mend", "托付"), (.suffix, "-ation", "名词后缀")]),
                RootFamilyEntry(word: "demand", meaning: "需求、要求", parts: [(.prefix, "de-", "加强"), (.root, "mand", "命令/索要")]),
                RootFamilyEntry(word: "command", meaning: "命令、掌握", parts: [(.prefix, "com-", "共同"), (.root, "mand", "托付/命令")]),
                RootFamilyEntry(word: "amend", meaning: "修正、改进", parts: [(.prefix, "a-", "去除"), (.root, "mend", "瑕疵")])
            ]
        ),
        RootFamily(
            id: "point", label: "point / punct", variants: ["point", "punct"], meaning: "点、刺、指定",
            members: [
                RootFamilyEntry(word: "appointment", meaning: "预约、约会", parts: [(.prefix, "ap-", "朝向"), (.root, "point", "指定时间"), (.suffix, "-ment", "名词后缀")]),
                RootFamilyEntry(word: "disappoint", meaning: "使失望", parts: [(.prefix, "dis-", "反向"), (.prefix, "ap-", "朝向"), (.root, "point", "指定/期待")]),
                RootFamilyEntry(word: "disappointed", meaning: "失望的", parts: [(.prefix, "dis-", "反向"), (.root, "point", "期待"), (.suffix, "-ed", "形容词后缀")]),
                RootFamilyEntry(word: "punctual", meaning: "准时的、守时的", parts: [(.root, "punct", "点/准点"), (.suffix, "-ual", "形容词后缀")]),
                RootFamilyEntry(word: "pinpoint", meaning: "精准定位、指出", parts: [(.prefix, "pin-", "针尖"), (.root, "point", "点")])
            ]
        ),
        RootFamily(
            id: "rect", label: "rect / reg", variants: ["rect", "reg"], meaning: "直、正、管理",
            members: [
                RootFamilyEntry(word: "direct", meaning: "直接的；指导", parts: [(.prefix, "di-", "分开/指引"), (.root, "rect", "直")]),
                RootFamilyEntry(word: "direction", meaning: "方向、说明", parts: [(.prefix, "di-", "指引"), (.root, "rect", "直"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "correct", meaning: "正确的；纠正", parts: [(.prefix, "cor-", "共同/完全"), (.root, "rect", "拉直/纠偏")]),
                RootFamilyEntry(word: "correction", meaning: "纠正、修改", parts: [(.prefix, "cor-", "完全"), (.root, "rect", "拉直"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "regular", meaning: "有规律的、常客", parts: [(.root, "reg", "规则"), (.suffix, "-ular", "形容词后缀")]),
                RootFamilyEntry(word: "regulate", meaning: "调节、规范", parts: [(.root, "reg", "规则"), (.suffix, "-ulate", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "log", label: "log / loqu", variants: ["log", "loqu"], meaning: "说、语言、逻辑",
            members: [
                RootFamilyEntry(word: "dialogue", meaning: "对话、对白", parts: [(.prefix, "dia-", "双方之间"), (.root, "log", "说")]),
                RootFamilyEntry(word: "logic", meaning: "逻辑、条理", parts: [(.root, "log", "言辞/推理"), (.suffix, "-ic", "名词后缀")]),
                RootFamilyEntry(word: "logical", meaning: "合乎逻辑的", parts: [(.root, "log", "推理"), (.suffix, "-ical", "形容词后缀")]),
                RootFamilyEntry(word: "apologize", meaning: "道歉", parts: [(.prefix, "apo-", "远离责备"), (.root, "log", "说明"), (.suffix, "-ize", "动词后缀")]),
                RootFamilyEntry(word: "technology", meaning: "技术、科技", parts: [(.root, "techno", "技艺"), (.root, "log", "学科"), (.suffix, "-y", "名词后缀")]),
                RootFamilyEntry(word: "psychology", meaning: "心理学", parts: [(.root, "psycho", "心理"), (.root, "log", "学科"), (.suffix, "-y", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "temp", label: "temp", variants: ["temp"], meaning: "时间、节奏",
            members: [
                RootFamilyEntry(word: "temporary", meaning: "临时的、暂时的", parts: [(.root, "temp", "时间"), (.suffix, "-orary", "形容词后缀")]),
                RootFamilyEntry(word: "contemporary", meaning: "当代的、同时代的", parts: [(.prefix, "con-", "共同"), (.root, "temp", "时代"), (.suffix, "-orary", "形容词后缀")]),
                RootFamilyEntry(word: "tempo", meaning: "节奏、速度", parts: [(.root, "temp", "时间/节拍")]),
                RootFamilyEntry(word: "temperature", meaning: "温度、气温", parts: [(.root, "temper", "调和/度"), (.suffix, "-ature", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "text", label: "text", variants: ["text"], meaning: "编织、文本",
            members: [
                RootFamilyEntry(word: "text", meaning: "文本、短信", parts: [(.root, "text", "编织的文字")]),
                RootFamilyEntry(word: "context", meaning: "语境、上下文", parts: [(.prefix, "con-", "共同"), (.root, "text", "编织在一起")]),
                RootFamilyEntry(word: "textbook", meaning: "教科书、课本", parts: [(.root, "text", "正文"), (.root, "book", "书")]),
                RootFamilyEntry(word: "texture", meaning: "质地、质感", parts: [(.root, "text", "织物结构"), (.suffix, "-ure", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "us", label: "us / util", variants: ["util"], meaning: "使用、实用",
            members: [
                RootFamilyEntry(word: "usual", meaning: "通常的、惯常的", parts: [(.root, "us", "使用/习惯"), (.suffix, "-ual", "形容词后缀")]),
                RootFamilyEntry(word: "usually", meaning: "通常、一般", parts: [(.root, "us", "习惯"), (.suffix, "-ually", "副词后缀")]),
                RootFamilyEntry(word: "unusual", meaning: "不寻常的、特别的", parts: [(.prefix, "un-", "否定"), (.root, "us", "习惯"), (.suffix, "-ual", "形容词后缀")]),
                RootFamilyEntry(word: "useful", meaning: "有用的、实用的", parts: [(.root, "us", "使用"), (.suffix, "-ful", "充满…的")]),
                RootFamilyEntry(word: "reuse", meaning: "复用、再次使用", parts: [(.prefix, "re-", "再次"), (.root, "us", "使用")]),
                RootFamilyEntry(word: "utilize", meaning: "利用、使用", parts: [(.root, "util", "实用"), (.suffix, "-ize", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "vac", label: "vac / van / void", variants: ["vac", "void"], meaning: "空、避开",
            members: [
                RootFamilyEntry(word: "vacation", meaning: "假期、度假", parts: [(.root, "vac", "空出/休息"), (.suffix, "-ation", "名词后缀")]),
                RootFamilyEntry(word: "vacant", meaning: "空的、空缺的", parts: [(.root, "vac", "空"), (.suffix, "-ant", "形容词后缀")]),
                RootFamilyEntry(word: "avoid", meaning: "避免、避开", parts: [(.prefix, "a-", "离开"), (.root, "void", "空/避让")]),
                RootFamilyEntry(word: "vanish", meaning: "消失", parts: [(.root, "van", "空/消散"), (.suffix, "-ish", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "var", label: "var", variants: ["var"], meaning: "变化、多样",
            members: [
                RootFamilyEntry(word: "vary", meaning: "变化、各不相同", parts: [(.root, "var", "变化")]),
                RootFamilyEntry(word: "various", meaning: "各种各样的", parts: [(.root, "var", "变化"), (.suffix, "-ious", "形容词后缀")]),
                RootFamilyEntry(word: "variety", meaning: "多样化、种类", parts: [(.root, "var", "变化"), (.suffix, "-iety", "名词后缀")]),
                RootFamilyEntry(word: "variable", meaning: "变量；多变的", parts: [(.root, "var", "变化"), (.suffix, "-iable", "可…的")])
            ]
        ),
        RootFamily(
            id: "merg", label: "merg / mers", variants: ["merg", "mers"], meaning: "沉入、浸入",
            members: [
                RootFamilyEntry(word: "merge", meaning: "合并、融合", parts: [(.root, "merg", "融在一起")]),
                RootFamilyEntry(word: "emerge", meaning: "浮现、出现", parts: [(.prefix, "e-", "向外"), (.root, "merg", "浮出")]),
                RootFamilyEntry(word: "emergency", meaning: "紧急情况", parts: [(.prefix, "e-", "突然出现"), (.root, "merg", "冒出"), (.suffix, "-ency", "名词后缀")]),
                RootFamilyEntry(word: "immerse", meaning: "沉浸于", parts: [(.prefix, "im-", "向内"), (.root, "mers", "浸入")])
            ]
        ),
        RootFamily(
            id: "mod", label: "mod", variants: ["mod"], meaning: "方式、尺度、适度",
            members: [
                RootFamilyEntry(word: "mode", meaning: "模式、方式", parts: [(.root, "mod", "方式")]),
                RootFamilyEntry(word: "model", meaning: "模型、榜样", parts: [(.root, "mod", "尺度"), (.suffix, "-el", "名词后缀")]),
                RootFamilyEntry(word: "modern", meaning: "现代的", parts: [(.root, "mod", "当下/时尚"), (.suffix, "-ern", "形容词后缀")]),
                RootFamilyEntry(word: "modify", meaning: "修改、调整", parts: [(.root, "mod", "尺度"), (.suffix, "-ify", "动词后缀")]),
                RootFamilyEntry(word: "moderate", meaning: "适度的、温和的", parts: [(.root, "mod", "尺度"), (.suffix, "-erate", "形容词后缀")]),
                RootFamilyEntry(word: "accommodate", meaning: "容纳、适应、提供住宿", parts: [(.prefix, "ac-", "朝向"), (.prefix, "com-", "共同"), (.root, "mod", "合适尺度"), (.suffix, "-ate", "动词后缀")])
            ]
        ),
        RootFamily(
            id: "part", label: "part", variants: ["part"], meaning: "部分、分开",
            members: [
                RootFamilyEntry(word: "apart", meaning: "分开、相距", parts: [(.prefix, "a-", "向一边"), (.root, "part", "分开")]),
                RootFamilyEntry(word: "depart", meaning: "出发、离开", parts: [(.prefix, "de-", "离开"), (.root, "part", "分开")]),
                RootFamilyEntry(word: "department", meaning: "部门、系", parts: [(.prefix, "de-", "划分"), (.root, "part", "部分"), (.suffix, "-ment", "名词后缀")]),
                RootFamilyEntry(word: "participate", meaning: "参与、参加", parts: [(.root, "part", "一份"), (.root, "cip", "拿"), (.suffix, "-ate", "动词后缀")]),
                RootFamilyEntry(word: "particular", meaning: "特定的、挑剔的", parts: [(.root, "part", "部分"), (.suffix, "-icular", "形容词后缀")]),
                RootFamilyEntry(word: "partner", meaning: "伙伴、搭档", parts: [(.root, "part", "分担一份"), (.suffix, "-ner", "人")])
            ]
        ),
        RootFamily(
            id: "path", label: "path / pass", variants: ["path"], meaning: "感受、经历",
            members: [
                RootFamilyEntry(word: "sympathy", meaning: "同情、慰问", parts: [(.prefix, "sym-", "共同"), (.root, "path", "感受"), (.suffix, "-y", "名词后缀")]),
                RootFamilyEntry(word: "empathy", meaning: "共情、感同身受", parts: [(.prefix, "em-", "进入"), (.root, "path", "感受"), (.suffix, "-y", "名词后缀")]),
                RootFamilyEntry(word: "compatible", meaning: "兼容的、合得来的", parts: [(.prefix, "com-", "共同"), (.root, "pat", "承受"), (.suffix, "-ible", "可…的")]),
                RootFamilyEntry(word: "passion", meaning: "热情、热爱", parts: [(.root, "pass", "强烈感受"), (.suffix, "-ion", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "aud", label: "aud", variants: ["aud"], meaning: "听、听觉",
            members: [
                RootFamilyEntry(word: "audio", meaning: "音频、声音的", parts: [(.root, "aud", "听"), (.suffix, "-io", "名词后缀")]),
                RootFamilyEntry(word: "audience", meaning: "观众、听众", parts: [(.root, "aud", "听"), (.suffix, "-ience", "集合名词")]),
                RootFamilyEntry(word: "audible", meaning: "听得见的", parts: [(.root, "aud", "听"), (.suffix, "-ible", "可…的")]),
                RootFamilyEntry(word: "audition", meaning: "试音、试镜", parts: [(.root, "aud", "听"), (.suffix, "-ition", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "phon", label: "phon", variants: ["phon"], meaning: "声音、语音",
            members: [
                RootFamilyEntry(word: "phone", meaning: "电话；打电话", parts: [(.root, "phon", "声音")]),
                RootFamilyEntry(word: "microphone", meaning: "麦克风", parts: [(.prefix, "micro-", "微小"), (.root, "phon", "声音")]),
                RootFamilyEntry(word: "telephone", meaning: "电话", parts: [(.prefix, "tele-", "远距离"), (.root, "phon", "声音")]),
                RootFamilyEntry(word: "phonetic", meaning: "语音的、音标的", parts: [(.root, "phon", "声音"), (.suffix, "-etic", "形容词后缀")]),
                RootFamilyEntry(word: "symphony", meaning: "交响乐", parts: [(.prefix, "sym-", "共同"), (.root, "phon", "声音"), (.suffix, "-y", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "graph", label: "graph / gram", variants: ["graph", "gram"], meaning: "写、画、记录",
            members: [
                RootFamilyEntry(word: "paragraph", meaning: "段落", parts: [(.prefix, "para-", "在旁边"), (.root, "graph", "写/标记")]),
                RootFamilyEntry(word: "photograph", meaning: "照片、摄影", parts: [(.prefix, "photo-", "光"), (.root, "graph", "画/记录")]),
                RootFamilyEntry(word: "biography", meaning: "传记", parts: [(.prefix, "bio-", "生命"), (.root, "graph", "写"), (.suffix, "-y", "名词后缀")]),
                RootFamilyEntry(word: "diagram", meaning: "图表、示意图", parts: [(.prefix, "dia-", "贯穿"), (.root, "gram", "画")]),
                RootFamilyEntry(word: "program", meaning: "节目、程序、计划", parts: [(.prefix, "pro-", "提前"), (.root, "gram", "写下")]),
                RootFamilyEntry(word: "grammar", meaning: "语法", parts: [(.root, "gram", "文字/书写规则"), (.suffix, "-mar", "名词后缀")])
            ]
        ),
        RootFamily(
            id: "sider", label: "sid / sed / sess", variants: ["sid", "sess"], meaning: "坐、停留",
            members: [
                RootFamilyEntry(word: "consider", meaning: "考虑、认为", parts: [(.prefix, "con-", "共同"), (.root, "sider", "星辰/端详")]),
                RootFamilyEntry(word: "considerate", meaning: "体贴的、周到的", parts: [(.prefix, "con-", "共同"), (.root, "sider", "端详/体察"), (.suffix, "-ate", "形容词后缀")]),
                RootFamilyEntry(word: "resident", meaning: "居民、常住的", parts: [(.prefix, "re-", "向后/留下"), (.root, "sid", "坐/居住"), (.suffix, "-ent", "人")]),
                RootFamilyEntry(word: "president", meaning: "总统、总裁", parts: [(.prefix, "pre-", "在前"), (.root, "sid", "坐镇"), (.suffix, "-ent", "人")]),
                RootFamilyEntry(word: "session", meaning: "一场、一段练习", parts: [(.root, "sess", "坐在一起"), (.suffix, "-ion", "名词后缀")]),
                RootFamilyEntry(word: "possess", meaning: "拥有、具备", parts: [(.prefix, "pos-", "能力"), (.root, "sess", "坐拥")])
            ]
        ),
        RootFamily(
            id: "simil", label: "simil / sembl", variants: ["simil", "sembl"], meaning: "相似、相同",
            members: [
                RootFamilyEntry(word: "similar", meaning: "相似的、类似的", parts: [(.root, "simil", "相似"), (.suffix, "-ar", "形容词后缀")]),
                RootFamilyEntry(word: "simulate", meaning: "模拟、模仿", parts: [(.root, "simul", "相似"), (.suffix, "-ate", "动词后缀")]),
                RootFamilyEntry(word: "simultaneous", meaning: "同时发生的", parts: [(.root, "simul", "同时/相同"), (.suffix, "-aneous", "形容词后缀")]),
                RootFamilyEntry(word: "resemble", meaning: "像、类似于", parts: [(.prefix, "re-", "再次"), (.root, "sembl", "相似")]),
                RootFamilyEntry(word: "assemble", meaning: "组装、集合", parts: [(.prefix, "as-", "朝向"), (.root, "sembl", "聚到一起")])
            ]
        ),
        RootFamily(
            id: "tact", label: "tact / tang / teg", variants: ["tact", "tang", "teg"], meaning: "接触、完整",
            members: [
                RootFamilyEntry(word: "contact", meaning: "联系、接触", parts: [(.prefix, "con-", "共同"), (.root, "tact", "接触")]),
                RootFamilyEntry(word: "intact", meaning: "完好无损的", parts: [(.prefix, "in-", "未"), (.root, "tact", "触碰")]),
                RootFamilyEntry(word: "integrate", meaning: "整合、融入", parts: [(.root, "integ", "完整"), (.suffix, "-rate", "动词后缀")]),
                RootFamilyEntry(word: "integrity", meaning: "正直、完整性", parts: [(.root, "integ", "完整"), (.suffix, "-rity", "名词后缀")]),
                RootFamilyEntry(word: "tangible", meaning: "可触摸的、切实的", parts: [(.root, "tang", "接触"), (.suffix, "-ible", "可…的")])
            ]
        ),
        RootFamily(
            id: "hesit", label: "hes / her", variants: ["hes", "her"], meaning: "黏住、停顿",
            members: [
                RootFamilyEntry(word: "hesitate", meaning: "犹豫、迟疑", parts: [(.root, "hes", "黏住/停顿"), (.suffix, "-itate", "动词后缀")]),
                RootFamilyEntry(word: "hesitation", meaning: "犹豫、停顿", parts: [(.root, "hes", "黏住"), (.suffix, "-itation", "名词后缀")]),
                RootFamilyEntry(word: "coherent", meaning: "连贯的、条理清晰的", parts: [(.prefix, "co-", "共同"), (.root, "her", "黏合"), (.suffix, "-ent", "形容词后缀")]),
                RootFamilyEntry(word: "adhere", meaning: "坚持、粘附", parts: [(.prefix, "ad-", "朝向"), (.root, "her", "黏住")])
            ]
        )
    ]
}
