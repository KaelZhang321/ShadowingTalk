import Foundation

// MARK: - 100LS（100遍 Listening & Speaking）纯逻辑模型
// 严格对应张同完《我在100天内自学英文翻转人生》原书前五步字幕顺序与训练重心：
//   第1遍 关字幕完整看/听 → 第2遍 开中文字幕核对意思 → 第3遍 开英文字幕抄词查句
//   → 第4步 看英文字幕反复练没听清的片段/单句直到不卡词跟上原速 → 第5步 关字幕复诵剩余97遍凑满100遍。
// 与「七步跟读」互不混排：全局模式选定后，练习页只呈现当前学习路线的控件与字幕状态。

public enum LS100Phase: String, Codable {
    case idle, listen, speak, done
}

public enum LS100Stage: Int, Codable, CaseIterable, Identifiable {
    case blindPass = 0         // 第 1 遍：关掉所有字幕完整观看/收听，不暂停、不查词
    case zhSubtitle = 1        // 第 2 遍：打开中文字幕，确认上一遍没听懂的部分（隐藏英文）
    case enSubtitle = 2        // 第 3 遍：切换成英文字幕，查生词、抄句、AI 深解语法与连读
    case segmentDrill = 3      // 第 4 步：开英文字幕逐句/逐片段反复听说，直到不结巴卡词、跟上原速
    case blindHundred = 4      // 第 5 步：关掉所有字幕复诵剩余 97 遍（第 4–100 遍），完成 100LS

    public var id: Int { rawValue }
    public var stepNumber: Int { rawValue + 1 }
    public var title: String {
        switch self {
        case .blindPass: return "第1遍 · 无字幕盲听"
        case .zhSubtitle: return "第2遍 · 中文字幕核对"
        case .enSubtitle: return "第3遍 · 英文字幕精学"
        case .segmentDrill: return "第4步 · 片段听说循环"
        case .blindHundred: return "第5步 · 关字幕97遍"
        }
    }
    public var shortTitle: String {
        switch self {
        case .blindPass: return "无字幕第1遍"
        case .zhSubtitle: return "中文字幕"
        case .enSubtitle: return "英文字幕"
        case .segmentDrill: return "片段循环"
        case .blindHundred: return "97遍盲跟"
        }
    }
    public var desc: String {
        switch self {
        case .blindPass:
            return "关掉所有字幕一口气看完本节（第 1 遍）。听不懂也坚持到最后，不暂停、不查词，先用画面与声音抓剧情大意。"
        case .zhSubtitle:
            return "打开中文字幕观看第 2 遍，核对刚才没听懂的部分（英文隐藏，避免依赖文字）。中文字幕由本机模型离线翻译生成。"
        case .enSubtitle:
            return "切换成英文字幕精学第 3 遍：点单词查义、点「AI 解析」拆解语法结构、连读弱读与吞音未发音词，把没听懂的表达记下来。"
        case .segmentDrill:
            return "对照英文字幕逐句反复练习（可选 1/3/5/10/30 遍，吃力时先调 0.75× 语速再回原速），练到不结巴卡词、完全跟上演员速度。"
        case .blindHundred:
            return "关掉所有字幕跟读本节，每次观看影片或聆听音频二选一并大声复诵，完成剩余 97 次听说，凑满 100LS 总训练量。可点「核对一句」临时亮英文。"
        }
    }

    /// 进入阶段时的默认字幕状态：无字幕步隐藏、第2遍仅中文、第3/4步仅英文
    public var defaultSubtitleMode: SubtitleDisplayMode {
        switch self {
        case .blindPass, .blindHundred: return .hidden
        case .zhSubtitle: return .chinese
        case .enSubtitle, .segmentDrill: return .english
        }
    }
    public var defaultSubtitleHidden: Bool { defaultSubtitleMode == .hidden }
    public var needsEnglishSubsAllowed: Bool { self == .enSubtitle || self == .segmentDrill }
}

public struct LS100SentenceProgress: Codable, Equatable {
    public var listenCount: Int
    public var speakCount: Int

    public init(listenCount: Int = 0, speakCount: Int = 0) {
        self.listenCount = max(0, listenCount)
        self.speakCount = max(0, speakCount)
    }

    public var completedPasses: Int { min(listenCount, speakCount) }

    public mutating func creditListen() { listenCount += 1 }
    public mutating func creditSpeak(by n: Int = 1) { speakCount += max(1, n) }

    public func isTargetMet(target: Int) -> Bool { completedPasses >= max(1, target) }
}

public struct LS100SectionProgress: Codable, Equatable {
    public var stage: Int
    public var sentenceIndex: Int
    public var bySentence: [String: LS100SentenceProgress]   // 兼容保留：单句听/说累计统计
    public var targetPasses: Int                             // 第 5 步剩余盲跟目标（默认 97 遍）
    public var autoSpeakWindow: Bool
    public var showSubtitleOnSpeak: Bool
    // v1.6.0 新增（带默认回退解码，兼容 v1.5 存档）
    public var segmentTarget: Int                            // 第 4 步单句循环目标遍数（默认 10 遍）
    public var drillBySentence: [String: Int]                // 第 4 步各句已完成循环遍数
    public var blindPassCount: Int                           // 第 5 步已完成盲跟复诵遍数

    public init(stage: Int = LS100Stage.blindPass.rawValue,
                sentenceIndex: Int = 0,
                bySentence: [String: LS100SentenceProgress] = [:],
                targetPasses: Int = 97,
                autoSpeakWindow: Bool = true,
                showSubtitleOnSpeak: Bool = true,
                segmentTarget: Int = 10,
                drillBySentence: [String: Int] = [:],
                blindPassCount: Int = 0) {
        self.stage = min(LS100Stage.blindHundred.rawValue, max(0, stage))
        self.sentenceIndex = max(0, sentenceIndex)
        self.bySentence = bySentence
        self.targetPasses = Self.clampBlindTarget(targetPasses)
        self.autoSpeakWindow = autoSpeakWindow
        self.showSubtitleOnSpeak = showSubtitleOnSpeak
        self.segmentTarget = Self.clampSegmentTarget(segmentTarget)
        self.drillBySentence = drillBySentence
        self.blindPassCount = max(0, blindPassCount)
    }

    enum CodingKeys: String, CodingKey {
        case stage, sentenceIndex, bySentence, targetPasses, autoSpeakWindow, showSubtitleOnSpeak
        case segmentTarget, drillBySentence, blindPassCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stage = min(LS100Stage.blindHundred.rawValue, max(0, (try? c.decode(Int.self, forKey: .stage)) ?? 0))
        sentenceIndex = max(0, (try? c.decode(Int.self, forKey: .sentenceIndex)) ?? 0)
        bySentence = (try? c.decode([String: LS100SentenceProgress].self, forKey: .bySentence)) ?? [:]
        // v1.5 的 targetPasses 默认是 100（单句循环 100 遍），v1.6 用 targetPasses 表示第 5 步剩余 97 遍；
        // 仅当解码到旧默认 100 时映射为 97，其余自定义值保留。
        let rawTP = (try? c.decode(Int.self, forKey: .targetPasses)) ?? 97
        targetPasses = Self.clampBlindTarget(rawTP == 100 ? 97 : rawTP)
        autoSpeakWindow = (try? c.decode(Bool.self, forKey: .autoSpeakWindow)) ?? true
        showSubtitleOnSpeak = (try? c.decode(Bool.self, forKey: .showSubtitleOnSpeak)) ?? true
        segmentTarget = Self.clampSegmentTarget((try? c.decode(Int.self, forKey: .segmentTarget)) ?? 10)
        drillBySentence = (try? c.decode([String: Int].self, forKey: .drillBySentence)) ?? [:]
        blindPassCount = max(0, (try? c.decode(Int.self, forKey: .blindPassCount)) ?? 0)
    }

    public static func clampBlindTarget(_ v: Int) -> Int { min(300, max(10, v)) }
    public static func clampSegmentTarget(_ v: Int) -> Int { min(100, max(1, v)) }
    public static func clampTarget(_ v: Int) -> Int { clampBlindTarget(v) }

    public var lsStage: LS100Stage { LS100Stage(rawValue: stage) ?? .blindPass }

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
        drillBySentence.removeValue(forKey: String(si))
    }

    public mutating func setTarget(_ newValue: Int) {
        targetPasses = Self.clampBlindTarget(newValue)
    }

    public mutating func setSegmentTarget(_ newValue: Int) {
        segmentTarget = Self.clampSegmentTarget(newValue)
    }

    public func drillPasses(si: Int) -> Int { max(0, drillBySentence[String(si)] ?? 0) }

    public mutating func creditDrill(si: Int, by n: Int = 1) {
        drillBySentence[String(si)] = max(0, drillPasses(si: si) + max(1, n))
    }

    public func isDrillTargetMet(si: Int) -> Bool { drillPasses(si: si) >= segmentTarget }

    public mutating func creditBlindRound() {
        blindPassCount = min(targetPasses, blindPassCount + 1)
    }

    public var isBlindTargetMet: Bool { blindPassCount >= targetPasses }

    /// 本小节在 100LS 理论中的总遍数进度估算（前 3 遍 + 第 5 步盲跟遍数，用于展示 0–100）
    public var overallHundredCount: Int { min(100, 3 + blindPassCount) }

    public enum SpeakOutcome: Equatable {
        case continueLoop(nextPassNumber: Int)
        case reachedTarget
    }

    /// 第 4 步片段/单句跟读完成一次后的推进：默认下一遍继续循环，达到 segmentTarget 即达标
    public mutating func creditDrillAndAdvance(si: Int) -> SpeakOutcome {
        creditDrill(si: si, by: 1)
        let done = drillPasses(si: si)
        if done >= segmentTarget {
            return .reachedTarget
        }
        return .continueLoop(nextPassNumber: done + 1)
    }

    public mutating func creditSpeakAndAdvance(si: Int, sentenceDurMs: Int, speed: Float, by n: Int = 1) -> SpeakOutcome {
        recordSpeak(si: si, by: n)
        let p = progress(forSentence: si)
        if p.isTargetMet(target: targetPasses) {
            return .reachedTarget
        }
        _ = sentenceDurMs
        _ = speed
        return .continueLoop(nextPassNumber: min(targetPasses, p.listenCount + 1))
    }

    /// 留白跟读窗时长（秒）：按句长与当前倍速缩放，限制在 1.5–30 秒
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
