import Foundation

/// 腾讯云口语评测（SOE-N）结果模型与词级着色/诊断规则。
/// MatchTag 约定（腾讯云）：0 匹配、1 多读/杂音、2 漏读、3 错读、4 未录入。
public struct SOEPhoneInfo: Codable, Equatable {
    public var phone: String
    public var refPhone: String
    public var accuracy: Double
    public var stress: Int
    public var detectedStress: Int
    public var matchTag: Int

    public init(phone: String = "", refPhone: String = "", accuracy: Double = 0,
                stress: Int = 0, detectedStress: Int = 0, matchTag: Int = 0) {
        self.phone = phone; self.refPhone = refPhone; self.accuracy = accuracy
        self.stress = stress; self.detectedStress = detectedStress; self.matchTag = matchTag
    }
}

public struct SOEWordResult: Codable, Equatable, Identifiable {
    public var id: String { "\(beginMs)_\(refWord)_\(word)" }
    public var word: String
    public var refWord: String
    public var accuracy: Double
    public var fluency: Double
    public var matchTag: Int
    public var tagName: String
    public var beginMs: Int
    public var endMs: Int
    public var phones: [SOEPhoneInfo]

    public init(word: String, refWord: String = "", accuracy: Double = 0, fluency: Double = 0,
                matchTag: Int = 0, tagName: String = "match", beginMs: Int = 0, endMs: Int = 0,
                phones: [SOEPhoneInfo] = []) {
        self.word = word; self.refWord = refWord; self.accuracy = accuracy; self.fluency = fluency
        self.matchTag = matchTag; self.tagName = tagName; self.beginMs = beginMs; self.endMs = endMs
        self.phones = phones
    }

    enum CodingKeys: String, CodingKey {
        case word, refWord, accuracy, fluency, matchTag, tagName, beginMs, endMs, phones
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        word = (try? c.decode(String.self, forKey: .word)) ?? ""
        refWord = (try? c.decode(String.self, forKey: .refWord)) ?? word
        accuracy = (try? c.decode(Double.self, forKey: .accuracy)) ?? 0
        fluency = (try? c.decode(Double.self, forKey: .fluency)) ?? 0
        matchTag = (try? c.decode(Int.self, forKey: .matchTag)) ?? 0
        tagName = (try? c.decode(String.self, forKey: .tagName)) ?? "match"
        beginMs = (try? c.decode(Int.self, forKey: .beginMs)) ?? 0
        endMs = (try? c.decode(Int.self, forKey: .endMs)) ?? 0
        phones = (try? c.decode([SOEPhoneInfo].self, forKey: .phones)) ?? []
    }

    /// 需要重点重练的词（漏读/错读，或匹配但发音分偏低）
    public var needsPractice: Bool {
        if matchTag == 1 { return false }
        return matchTag == 2 || matchTag == 3 || accuracy < 70
    }

    public var tagLabel: String {
        switch matchTag {
        case 0: return accuracy < 70 ? "发音偏弱" : "匹配"
        case 1: return "多读/杂音"
        case 2: return "漏读"
        case 3: return "错读"
        default: return "未录入"
        }
    }

    /// 建议语义色 key：green / orange / red / gray（UI 层映射到 Theme 色，核心层不依赖 SwiftUI）
    public var colorKey: String {
        switch matchTag {
        case 1: return "gray"
        case 2, 3: return "red"
        case 0: return accuracy < 70 ? "orange" : "green"
        default: return "orange"
        }
    }
}

public struct SOEEvaluation: Codable, Equatable {
    public var ok: Bool
    public var provider: String
    public var refText: String
    public var overall: Double
    public var accuracy: Double
    public var fluency: Double
    public var completion: Double
    public var grade: String
    public var words: [SOEWordResult]
    public var lowWords: [String]
    public var extraWords: [String]
    public var durationSec: Double
    public var evalMode: Int

    public init(ok: Bool = true, provider: String = "tencent-soe", refText: String = "",
                overall: Double = 0, accuracy: Double = 0, fluency: Double = 0, completion: Double = 0,
                grade: String = "", words: [SOEWordResult] = [], lowWords: [String] = [],
                extraWords: [String] = [], durationSec: Double = 0, evalMode: Int = 1) {
        self.ok = ok; self.provider = provider; self.refText = refText
        self.overall = overall; self.accuracy = accuracy; self.fluency = fluency
        self.completion = completion; self.grade = grade; self.words = words
        self.lowWords = lowWords; self.extraWords = extraWords
        self.durationSec = durationSec; self.evalMode = evalMode
    }

    enum CodingKeys: String, CodingKey {
        case ok, provider, refText, overall, accuracy, fluency, completion, grade
        case words, lowWords, extraWords, durationSec, evalMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? false
        provider = (try? c.decode(String.self, forKey: .provider)) ?? "tencent-soe"
        refText = (try? c.decode(String.self, forKey: .refText)) ?? ""
        overall = (try? c.decode(Double.self, forKey: .overall)) ?? 0
        accuracy = (try? c.decode(Double.self, forKey: .accuracy)) ?? 0
        fluency = (try? c.decode(Double.self, forKey: .fluency)) ?? 0
        completion = (try? c.decode(Double.self, forKey: .completion)) ?? 0
        grade = (try? c.decode(String.self, forKey: .grade)) ?? ""
        words = (try? c.decode([SOEWordResult].self, forKey: .words)) ?? []
        lowWords = (try? c.decode([String].self, forKey: .lowWords)) ?? []
        extraWords = (try? c.decode([String].self, forKey: .extraWords)) ?? []
        durationSec = (try? c.decode(Double.self, forKey: .durationSec)) ?? 0
        evalMode = (try? c.decode(Int.self, forKey: .evalMode)) ?? 1
    }

    public var overallInt: Int { Int(overall.rounded()) }

    /// 腾讯云评分等级转整数供本地 Theme.scoreColor 使用
    public var overallScoreInt: Int { overallInt }

    public func practiceAdvice() -> [String] {
        var out: [String] = []
        if !lowWords.isEmpty {
            out.append("重点回听并重练：\(lowWords.prefix(6).joined(separator: " · "))（先听示范，再单独慢读这 \(min(6, lowWords.count)) 个词）")
        }
        if !extraWords.isEmpty {
            out.append("检测到多余发声/重复：\(extraWords.prefix(5).joined(separator: " "))，跟读时尽量从第一个词干净起音")
        }
        if completion < 85 {
            out.append("完整度 \(Int(completion.rounded()))% 偏低：留意虚词和词尾 -ed/-s 不要整段略过")
        }
        if fluency < 80 && completion >= 85 {
            out.append("流利度 \(Int(fluency.rounded()))%：减少词间断顿，把辅元连读点一口气滑过去")
        }
        if out.isEmpty {
            out.append("整体发音清晰完整，可尝试原速影子跟读进一步巩固节奏")
        }
        return out
    }
}

public struct SOEPublicConfig: Codable, Equatable {
    public var configured: Bool
    public var enabled: Bool
    public var appId: String
    public var appIdTail: String
    public var secretIdMask: String
    public var engineType: String

    public init(configured: Bool = false, enabled: Bool = true, appId: String = "",
                appIdTail: String = "", secretIdMask: String = "", engineType: String = "16k_en") {
        self.configured = configured; self.enabled = enabled; self.appId = appId
        self.appIdTail = appIdTail; self.secretIdMask = secretIdMask; self.engineType = engineType
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configured = (try? c.decode(Bool.self, forKey: .configured)) ?? false
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        appId = (try? c.decode(String.self, forKey: .appId)) ?? ""
        appIdTail = (try? c.decode(String.self, forKey: .appIdTail)) ?? ""
        secretIdMask = (try? c.decode(String.self, forKey: .secretIdMask)) ?? ""
        engineType = (try? c.decode(String.self, forKey: .engineType)) ?? "16k_en"
    }
}
