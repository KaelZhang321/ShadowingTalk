import Foundation

/// 英文发音词典（CMU Pronouncing Dictionary，ARPAbet 音素，含词重音数字）。
/// 只在需要连读/同化/失去爆破标注时懒加载；用于替代容易误判的纯拼写规则。
enum EnglishPronunciationLexicon {
    static let phonemeTable: [String: [String]] = {
        guard let url = Bundle.module.url(forResource: "cmudict", withExtension: "dict")
                ?? Bundle.main.url(forResource: "cmudict", withExtension: "dict"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return [:]
        }
        var table: [String: [String]] = [:]
        table.reserveCapacity(135_000)
        for rawLine in text.split(whereSeparator: \.isNewline) {
            if rawLine.hasPrefix(";;;") { continue }
            let parts = rawLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            var word = String(parts[0]).lowercased()
            if let paren = word.firstIndex(of: "(") { word = String(word[..<paren]) }
            if table[word] == nil {
                table[word] = parts.dropFirst().map(String.init)
            }
        }
        return table
    }()

    static func phonemes(for raw: String) -> [String]? {
        guard !raw.isEmpty else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        var candidates: [String] = [lower]
        let cleaned = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:\"“”‘’()[]{}<>…—-"))
        if !cleaned.isEmpty, cleaned != lower { candidates.append(cleaned) }
        let normalized = WordResolver.normWord(trimmed)
        if !normalized.isEmpty, !candidates.contains(normalized) { candidates.append(normalized) }
        if normalized.hasSuffix("'s") {
            let base = String(normalized.dropLast(2))
            if !base.isEmpty, !candidates.contains(base) { candidates.append(base) }
        }
        let noApos = normalized.replacingOccurrences(of: "'", with: "")
        if !noApos.isEmpty, !candidates.contains(noApos) { candidates.append(noApos) }
        let table = phonemeTable
        for c in candidates {
            if let p = table[c] { return p }
        }
        return nil
    }

    static func basePhone(_ phone: String) -> String {
        String(phone.filter { !$0.isNumber })
    }
}
