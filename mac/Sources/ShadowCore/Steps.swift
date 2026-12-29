import Foundation

/// 复读次数配置：四个自动步骤（盲听 / 小声跟读 / 同步朗读 / 不看原文跟读）各 1–8 遍，默认 1/2/1/3。
public struct LoopConfig: Codable, Equatable {
    public static let MIN = 1, MAX = 8
    public static let KEYS = ["listen", "mumble", "sync", "free"]
    public static let NAMES = ["① 盲听", "② 小声跟读", "③ 同步朗读", "⑤ 不看原文跟读"]
    public static let PRESETS: [(String, String)] = [
        ("原配方 1/2/1/3（7 遍）", "1,2,1,3"),
        ("轻量 1/1/1/2（5 遍）", "1,1,1,2"),
        ("加量 2/2/2/4（10 遍）", "2,2,2,4"),
        ("每步 3 遍（12 遍）", "3,3,3,3")
    ]

    public var v: [Int] // listen, mumble, sync, free

    public init(listen: Int = 1, mumble: Int = 2, sync: Int = 1, free: Int = 3) {
        v = [Self.clamp(listen), Self.clamp(mumble), Self.clamp(sync), Self.clamp(free)]
    }

    public static func clamp(_ x: Int) -> Int { min(MAX, max(MIN, x)) }
    public func get(_ i: Int) -> Int { (0..<4).contains(i) ? v[i] : 0 }
    public func get(key: String) -> Int { Self.KEYS.firstIndex(of: key).map { v[$0] } ?? 0 }
    public mutating func set(_ i: Int, _ val: Int) { if (0..<4).contains(i) { v[i] = Self.clamp(val) } }
    public mutating func inc(_ i: Int, _ d: Int) { set(i, get(i) + d) }
    public var total: Int { v.reduce(0, +) }
    public var csv: String { v.map(String.init).joined(separator: ",") }
    public var slash: String { v.map(String.init).joined(separator: " / ") }

    public mutating func applyPreset(_ csv: String) -> Bool {
        let p = csv.split(separator: ",").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard p.count == 4, p.allSatisfy({ $0 != nil }) else { return false }
        v = p.map { Self.clamp($0!) }
        return true
    }

    enum CodingKeys: String, CodingKey { case listen, mumble, sync, free }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(listen: (try? c.decode(Int.self, forKey: .listen)) ?? 1,
                  mumble: (try? c.decode(Int.self, forKey: .mumble)) ?? 2,
                  sync: (try? c.decode(Int.self, forKey: .sync)) ?? 1,
                  free: (try? c.decode(Int.self, forKey: .free)) ?? 3)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v[0], forKey: .listen); try c.encode(v[1], forKey: .mumble)
        try c.encode(v[2], forKey: .sync); try c.encode(v[3], forKey: .free)
    }
}

public enum Steps {
    public static let COUNT = 7
    public static let BASE: [String?] = ["盲听", "小声跟读", "同步朗读", nil, "不看原文跟读", nil, nil]
    public static let USER_NAME: [String?] = [nil, nil, nil, "弄懂原文", nil, "单练难点", "录音对比"]
    public static let LOOP_INDEX = [0, 1, 2, -1, 3, -1, -1] // loopCfg index or -1
    public static let CC = [false, false, true, true, false, true, true]
    public static let USER = [false, false, false, true, false, true, true]
    public static let HINT = [
        "了解大意（字幕默认关闭，可随时点开）",
        "只抓节奏语调，不求清楚",
        "看原文与音频同时读",
        "勾选难读的句子，进入弄懂原文",
        "比音频晚 0.5–1 秒，紧紧跟上",
        "只重播被标记的句子",
        "边理解边跟读，点「跟读评分」或按 S 开始录音"
    ]
    public static let STAR_TYPES = ["连读", "弱读", "缩略", "闪音", "同化", "省音", "失去爆破", "h 脱落"]
    public static let STAR_VALS = ["★★★", "★★★", "★★★", "★★", "★★", "★★", "★★", "★"]

    // 快练 3 步：盲听(0) → 同步朗读(2) → 录音对比(6)
    public static let QUICK_STEPS = [0, 2, 6]
    public static let QUICK_NAMES = ["盲听", "同步朗读", "录音对比"]
    public static let QUICK_LOOPS = [1, 1, 0]

    public static func quickIndex(_ step: Int) -> Int { QUICK_STEPS.firstIndex(of: step) ?? -1 }
    public static func quickName(_ step: Int) -> String { let i = quickIndex(step); return i < 0 ? "" : QUICK_NAMES[i] }

    public static func name(_ step: Int, _ cfg: LoopConfig) -> String {
        guard (0..<COUNT).contains(step) else { return "" }
        if let b = BASE[step] {
            let li = LOOP_INDEX[step]
            return "\(b) \(li >= 0 ? cfg.get(li) : 0) 遍"
        }
        return USER_NAME[step] ?? ""
    }

    public static func loops(_ step: Int, _ cfg: LoopConfig) -> Int {
        guard (0..<COUNT).contains(step) else { return 0 }
        let li = LOOP_INDEX[step]
        return li >= 0 ? cfg.get(li) : 0
    }

    public static func stars(_ type: String) -> String {
        for (i, t) in STAR_TYPES.enumerated() where t == type { return STAR_VALS[i] }
        return "★★"
    }

    public static func shortName(_ step: Int) -> String {
        if let b = BASE[step] { return b }
        return USER_NAME[step] ?? ""
    }
}

/// 跟读会话状态机（与 TV core.PracticeState 逐行等价）。
public struct PracticeState {
    public static let ACT_RELOOP = 0
    public static let ACT_NEXT_STEP = 1
    public static let ACT_FINISH = 2

    public var s: Int = 0
    public var step: Int = 0
    public var repeatCount: Int = 0
    public var cc: Bool = false
    public var quick: Bool = false
    public var playing: Bool = false
    public var paused: Bool = false
    public var recording: Bool = false
    public var speed: Float = 1.0
    public var elapsedMs: Double = 0

    public init(s: Int = 0, step: Int = 0) {
        self.s = s; self.step = max(0, min(6, step)); self.cc = Steps.CC[self.step]
    }

    public mutating func reset(s: Int, step: Int) {
        quick = false
        self.s = s; self.step = max(0, min(6, step))
        repeatCount = 0; elapsedMs = 0; playing = false; paused = false; recording = false
        speed = 1.0; cc = Steps.CC[self.step]
    }

    public mutating func resetQuick(s: Int) {
        quick = true
        self.s = s; self.step = Steps.QUICK_STEPS[0]
        repeatCount = 0; elapsedMs = 0; playing = false; paused = false; recording = false
        speed = 1.0; cc = Steps.CC[self.step]
    }

    public var stepNo: Int {
        if quick { let i = Steps.quickIndex(step); return (i < 0 ? 0 : i) + 1 }
        return step + 1
    }
    public var stepTotal: Int { quick ? Steps.QUICK_STEPS.count : Steps.COUNT }

    public func needLoops(_ cfg: LoopConfig) -> Int {
        if quick {
            let i = Steps.quickIndex(step)
            return i < 0 ? 1 : Steps.QUICK_LOOPS[i]
        }
        return max(0, Steps.loops(step, cfg))
    }

    public mutating func resetForStep() {
        repeatCount = 0; elapsedMs = 0; playing = false; paused = false; recording = false
    }

    @discardableResult
    public mutating func onLapComplete(_ cfg: LoopConfig) -> Int {
        if quick {
            let need = needLoops(cfg)
            repeatCount += 1
            if need > 0 && repeatCount < need { return Self.ACT_RELOOP }
            repeatCount = 0; playing = false; paused = false; elapsedMs = 0
            if step == Steps.QUICK_STEPS[0] {
                step = Steps.QUICK_STEPS[1]; cc = Steps.CC[step]
                return Self.ACT_NEXT_STEP
            }
            if step == Steps.QUICK_STEPS[1] {
                step = Steps.QUICK_STEPS[2]; cc = Steps.CC[step]
                return Self.ACT_NEXT_STEP
            }
            return Self.ACT_FINISH
        }
        let need = Steps.loops(step, cfg)
        repeatCount += 1
        if need > 0 && repeatCount < need { return Self.ACT_RELOOP }
        repeatCount = 0; playing = false; paused = false; elapsedMs = 0
        if step < 6 {
            step += 1; cc = Steps.CC[step]
            return Self.ACT_NEXT_STEP
        }
        return Self.ACT_FINISH
    }

    public mutating func hardDone() {
        if step == 3 { step = 4 } else if step == 5 { step = 6 } else { step = min(6, step + 1) }
        repeatCount = 0; elapsedMs = 0; playing = false; paused = false; recording = false
        cc = Steps.CC[step]
    }

    public mutating func nextSentence(_ n: Int) {
        guard n > 0 else { return }
        s = (s + 1) % n; repeatCount = 0; recording = false; playing = false; paused = false; elapsedMs = 0
        cc = Steps.CC[step]
    }

    public mutating func prevSentence(_ n: Int) {
        guard n > 0 else { return }
        s = (s + n - 1) % n; repeatCount = 0; recording = false; playing = false; paused = false; elapsedMs = 0
        cc = Steps.CC[step]
    }

    public mutating func jumpStep(_ target: Int) {
        guard (0..<7).contains(target) else { return }
        step = target; repeatCount = 0; elapsedMs = 0; playing = false; paused = false; recording = false
        cc = Steps.CC[step]
    }

    public mutating func beginRecording() {
        // 录音在任意学习模式/步骤下都是辅助工具：只切换录音与播放状态，绝不篡改当前步骤号、字幕开关或遍数计数
        recording = true; playing = false; paused = false; elapsedMs = 0
    }

    public mutating func endRecording() {
        recording = false; playing = false; paused = false
    }

    public var isPlayingNow: Bool { playing && !paused && !recording }
    public var isUserStep: Bool { (0..<7).contains(step) && Steps.USER[step] }
    public static func lapDurationMs(_ durMs: Int, _ speed: Float) -> Double {
        max(300, Double(durMs) / Double(max(0.1, speed)))
    }
}
