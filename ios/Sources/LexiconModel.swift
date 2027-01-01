import Foundation

/// Bundled Mac dictionary insights (generated offline by mac/Sources/WordLexiconExport).
/// Mirrors the local data used by the Mac WordCardSheet: Anki deck, supplemental
/// lexicon, macOS system dictionary senses and morphology/related words.
struct Lexicon: Decodable {
    struct Morpheme: Decodable, Hashable {
        let kind: String
        let kindName: String
        let text: String
        let meaning: String
    }
    struct RelatedWord: Decodable, Hashable {
        let word: String
        let meaning: String
        let breakdown: String
    }
    struct DictionaryExample: Decodable, Hashable {
        let english: String
        let chinese: String?
    }
    struct DictionarySubMeaning: Decodable, Hashable {
        let label: String?
        let meaning: String
        let cue: String?
    }
    struct DictionarySense: Decodable, Hashable {
        let posSection: String?
        let badge: String
        let label: String?
        let coreMeaning: String
        let subMeanings: [DictionarySubMeaning]
        let examples: [DictionaryExample]
    }
    struct DictionaryEntry: Decodable, Hashable {
        let headword: String?
        let phonetics: String?
        let grammarNote: String?
        let conciseMeaning: String
        let conciseLines: [String]
        let senses: [DictionarySense]
    }
    struct Word: Decodable, Hashable {
        let raw: String
        let lemma: String
        let partOfSpeech: String?
        let note: String?
        let ipa: String
        let primaryMeaning: String
        let meaningSource: String
        let fullZh: String?
        let morphemes: [Morpheme]
        let rootLabel: String?
        let relatedWords: [RelatedWord]
        let formatted: DictionaryEntry?
    }
    let version: Int
    let entries: Int
    let words: [String: Word]

    static let empty = Lexicon(version: 1, entries: 0, words: [:])
}

enum LexiconStore {
    private static let loaded: Lexicon = loadBundled()

    static var shared: Lexicon { loaded }

    static func load(data: Data) throws -> Lexicon {
        try JSONDecoder().decode(Lexicon.self, from: data)
    }

    private static func loadBundled() -> Lexicon {
        guard let url = Bundle.main.url(forResource: "lexicon", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let value = try? load(data: data) else {
            return .empty
        }
        return value
    }

    static func normalize(_ raw: String) -> String {
        let lowered = raw.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "`", with: "'")
        let chars = Array(lowered)
        func isWord(_ c: Character) -> Bool { (c >= "a" && c <= "z") || c == "'" }
        var a = 0, b = chars.count
        while a < b && !isWord(chars[a]) { a += 1 }
        while b > a && !isWord(chars[b - 1]) { b -= 1 }
        return a < b ? String(chars[a..<b]) : ""
    }

    static func lookup(_ raw: String, in lexicon: Lexicon = LexiconStore.shared) -> Lexicon.Word? {
        let key = normalize(raw)
        guard !key.isEmpty else { return nil }
        if let direct = lexicon.words[key] { return direct }
        let candidates: [String] = [
            key.hasSuffix("'s") ? String(key.dropLast(2)) : key,
            key.hasSuffix("ies") ? String(key.dropLast(3)) + "y" : key,
            key.hasSuffix("es") ? String(key.dropLast(2)) : key,
            key.hasSuffix("s") ? String(key.dropLast(1)) : key,
            key.hasSuffix("ing") ? String(key.dropLast(3)) : key,
            key.hasSuffix("ed") ? String(key.dropLast(2)) : key
        ]
        for candidate in candidates {
            if let found = lexicon.words[candidate] { return found }
        }
        return lexicon.words.values.first { $0.lemma == key }
    }
}
