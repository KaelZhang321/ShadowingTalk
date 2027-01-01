import Foundation
import ShadowCore

// Offline exporter: takes a newline-separated word list and writes a compact
// lexicon JSON mirroring the Mac WordCardSheet's local insight fields.

func nullable(_ value: String?) -> Any {
    if let value, !value.isEmpty { return value }
    return NSNull()
}

func formattedJSON(_ entry: FormattedDictionaryEntry?) -> Any {
    guard let entry else { return NSNull() }
    return [
        "headword": nullable(entry.headword),
        "phonetics": nullable(entry.phonetics),
        "grammarNote": nullable(entry.grammarNote),
        "conciseMeaning": entry.conciseMeaning,
        "conciseLines": entry.conciseLines,
        "senses": entry.senses.map { sense in
            [
                "posSection": nullable(sense.posSection),
                "badge": sense.badge,
                "label": nullable(sense.label),
                "coreMeaning": sense.coreMeaning,
                "subMeanings": sense.subMeanings.map { sub in
                    [
                        "label": nullable(sub.label),
                        "meaning": sub.meaning,
                        "cue": nullable(sub.cue)
                    ]
                },
                "examples": sense.examples.map { example in
                    [
                        "english": example.english,
                        "chinese": nullable(example.chinese)
                    ]
                }
            ]
        }
    ]
}

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write(Data("usage: WordLexiconExport <words.txt> <lexicon.json>\n".utf8))
    exit(2)
}
let inputURL = URL(fileURLWithPath: args[1])
let outputURL = URL(fileURLWithPath: args[2])
let raw = try String(contentsOf: inputURL, encoding: .utf8)
let deck = Deck.loadBundled()
var terms = Set<String>()
for line in raw.split(whereSeparator: \.isNewline) {
    let value = WordResolver.normWord(String(line))
    if !value.isEmpty { terms.insert(value) }
}
for key in deck.words.keys { terms.insert(key) }

var words: [String: Any] = [:]
for term in terms.sorted() {
    let insight = WordInsightBuilder.build(deck: deck, raw: term)
    let entry = insight.deckInfo.e
    let morphology = insight.morphology
    words[term] = [
        "raw": insight.raw,
        "lemma": insight.lemma,
        "partOfSpeech": nullable(entry?.ps),
        "note": nullable(insight.deckInfo.note),
        "ipa": insight.ipa,
        "primaryMeaning": insight.primaryMeaning,
        "meaningSource": insight.meaningSource.displayName,
        "fullZh": nullable(entry?.zh),
        "morphemes": insight.combinedMorphemes.map { part in
            [
                "kind": part.kind.rawValue,
                "kindName": part.kind.displayName,
                "text": part.text,
                "meaning": part.meaning
            ]
        },
        "rootLabel": nullable(morphology?.rootLabel),
        "relatedWords": insight.relatedWords.map { item in
            [
                "word": item.word,
                "meaning": item.meaning,
                "breakdown": item.breakdown
            ]
        },
        "formatted": formattedJSON(insight.formatted)
    ]
}
let root: [String: Any] = [
    "version": 1,
    "entries": words.count,
    "words": words
]
let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
try data.write(to: outputURL, options: .atomic)
FileHandle.standardError.write(Data("wrote \(words.count) words, \(data.count) bytes\n".utf8))
