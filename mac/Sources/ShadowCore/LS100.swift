import Foundation

// MARK: - 100LS（100遍 Listening & Speaking）纯逻辑模型
// 复用现有播放、字幕、词卡、语速、循环与录音评分功能，仅调整学习推进逻辑。

public enum LS100Phase: String, Codable {
    case idle, listen, speak, done
}

public enum LS100Stage: Int, Codable, CaseIterable, Identifiable {
    case blindOverview = 0     // ① 无字幕盲听本节一遍，理解大意
    case transcriptStudy = 1   // ② 看字幕逐句精解、查生词与 AI 讲句
    case sentenceLoop = 2      // ③ 单句「盲听 → 开口跟读」循环至目标遍数（默认 100）
    case sectionShadowing = 3  // ④ 整节无字幕影子跟读验收

    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .blindOverview: return "① 盲听通览"
        case .transcriptStudy: return "② 字幕精解"
        case .sentenceLoop: return "③ 单句 100LS 循环"
        case .sectionShadowing: return "④ 整节盲跟验收"
        }
    }
    public var shortTitle: String {
        switch self {
        case .blindOverview: return "盲听通览"
        case .transcriptStudy: return "字幕精解"
        case .sentenceLoop: return "单句循环"
        case .sectionShadowing: return "整节盲跟"
        }
    }
    public var desc: String {
        switch self {
        case .blindOverview:
            return "不看字幕完整听一遍本节，抓剧情与整体节奏。字幕卡默认隐藏，听完点「下一步」或空格进入字幕精解。"
        case .transcriptStudy:
            return "打开字幕逐句听清意思：点字幕或右侧句子定位播放，点单词查词、看词下释义或 AI 讲句。理解后点「开始单句循环」。"
        case .sentenceLoop:
            return "每遍先盲听原声（字幕隐藏），再在跟读留白窗大声复述（也可点麦克风录音评分）。听与说各累计满目标遍数即过关。"
        case .sectionShadowing:
            return "字幕隐藏，从头连续盲听本节并影子跟读，检验能否脱稿脱口而出。完成后自动标记本节完成。"
        }
    }
    public var defaultSubtitleHidden: Bool { self != .transcriptStudy }
}

public struct LS100SentenceProgress: Codable, Equatable {
    public var listenCount: Int
    public var speakCount: Int

    public init(listenCount: Int = 0, speakCount: Int = 0) {
        self.listenCount = max(0, listenCount)
        self.speakCount = max(0, speakCount)
    }

    /// 100LS 的一遍完整训练 = 1 次听 + 1 次说都完成
    public var completedPasses: Int { min(listenCount, speakCount) }

    public mutating func creditListen() { listenCount += 1 }
    public mutating func creditSpeak(by n: Int = 1) { speakCount += max(1, n) }

    public func isTargetMet(target: Int) -> Bool { completedPasses >= max(1, target) }
}

public struct LS100SectionProgress: Codable, Equatable {
    public var stage: Int
    public var sentenceIndex: Int
    public var bySentence: [String: LS100SentenceProgress]
    public var targetPasses: Int
    public var autoSpeakWindow: Bool
    public var showSubtitleOnSpeak: Bool

    public init(stage: Int = LS100Stage.blindOverview.rawValue,
                sentenceIndex: Int = 0,
                bySentence: [String: LS100SentenceProgress] = [:],
                targetPasses: Int = 100,
                autoSpeakWindow: Bool = true,
                showSubtitleOnSpeak: Bool = true) {
        self.stage = min(LS100Stage.sectionShadowing.rawValue, max(0, stage))
        self.sentenceIndex = max(0, sentenceIndex)
        self.bySentence = bySentence
        self.targetPasses = Self.clampTarget(targetPasses)
        self.autoSpeakWindow = autoSpeakWindow
        self.showSubtitleOnSpeak = showSubtitleOnSpeak
    }

    public static func clampTarget(_ v: Int) -> Int { min(500, max(10, v)) }

    public var lsStage: LS100Stage { LS100Stage(rawValue: stage) ?? .blindOverview }

    public func progress(forSentence si: Int) -> LS100SentenceProgress {
        bySentence[String(si)] ?? LS100SentenceProgress()
    }

    public mutating func setProgress(_ p: LS100SentenceProgress, forSentence si: Int) {
        bySentence[String(si)] = p
    }

    public mutating func recordListen(si: Int) {
        var p = progress(forSentence: si)
        p.creditListen()
        setProgress(p, forSentence: si)
    }

    public mutating func recordSpeak(si: Int, by n: Int = 1) {
        var p = progress(forSentence: si)
        p.creditSpeak(by: n)
        setProgress(p, forSentence: si)
    }

    public mutating func resetSentence(_ si: Int) {
        bySentence.removeValue(forKey: String(si))
    }

    public mutating func setTarget(_ newValue: Int) {
        targetPasses = Self.clampTarget(newValue)
    }

    /// 单句循环中，完成一次「说」后的结果
    public enum SpeakOutcome: Equatable {
        case continueLoop(nextListenNumber: Int) // 继续下一遍听
        case reachedTarget                       // 达标，停在脱稿验收
    }

    public mutating func creditSpeakAndAdvance(si: Int, sentenceDurMs: Int, speed: Float, by n: Int = 1) -> SpeakOutcome {
        recordSpeak(si: si, by: n)
        let p = progress(forSentence: si)
        if p.isTargetMet(target: targetPasses) {
            return .reachedTarget
        }
        _ = sentenceDurMs
        _ = speed
        return .continueLoop(nextListenNumber: min(targetPasses, p.listenCount + 1))
    }

    /// 100LS 留白跟读窗时长（秒）：按句长与当前倍速缩放，限制在 1.5–30 秒
    public static func speakWindowSeconds(sentenceDurMs: Int, speed: Float, factor: Double = 1.35) -> Double {
        let base = Double(max(200, sentenceDurMs)) / 1000.0 * factor / Double(max(0.5, speed))
        return min(30.0, max(1.5, base))
    }
}

public struct LS100Archive: Codable, Equatable {
    public var sections: [String: LS100SectionProgress]

    public init(sections: [String: LS100SectionProgress] = [:]) {
        self.sections = sections
    }

    public static func key(vid: String, sec: Int) -> String { "\(vid)#\(sec)" }

    public static func decodeOrEmpty(_ data: Data?) -> LS100Archive {
        guard let data, let a = try? JSONDecoder().decode(LS100Archive.self, from: data) else {
            return LS100Archive()
        }
        return a
    }

    public func encodedData() -> Data? { try? JSONEncoder().encode(self) }
}
