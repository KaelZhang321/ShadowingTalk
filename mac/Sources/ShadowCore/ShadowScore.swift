import Foundation

/// 跟读评分（本地节奏包络模型，与 TV core.ShadowScore 完全一致；不做音素级打分，不联网、不排名）。
public enum ShadowScore {
    public static let maxRhythm = 30, maxComplete = 20, maxFluency = 20, maxVolume = 15, maxOnset = 15
    public static let frameMs = 50
    public static let voiceLevel = 14 // 约 -36.7 dB
    public static let minAvgDb: Float = -56.0

    public struct Result {
        public var valid = false
        public var total = 0
        public var grade = "未检测到人声"
        public var rhythm = 0, complete = 0, fluency = 0, volume = 0, onset = 0
        public var refDurMs = 0, recDurMs = 0, refWpm = 0, recWpm = 0
        public var corr: Float = 0
        public var speechRatio: Float = 0
        public var pauseRatio: Float = 0
        public var pauseCount = 0
        public var tips: [String] = []
        public var recPath: String = ""
    }

    public static func score(s: Sentence, recDurMs: Int, onsetMs: Int, avgDb: Float, peakDb: Float,
                             pauseRatioIn: Float, env: [Int]) -> Result {
        var r = Result()
        r.refDurMs = max(1, s.durMs)
        r.recDurMs = recDurMs
        r.refWpm = !s.words.isEmpty ? Int(round(Double(s.words.count) / (Double(r.refDurMs) / 60000.0))) : 0

        if recDurMs <= 0 || env.isEmpty {
            r.tips = ["没有可用的录音数据：请点「开始跟读」重新录一遍。"]
            return r
        }

        // 自适应人声门限：低音量麦克风/安静环境也能检测到发声，避免“明明读了却不出分”
        let peakEnv = env.max() ?? 0
        let activeLevel = max(3, min(voiceLevel, Int(Float(peakEnv) * 0.5)))
        var active = 0, first = -1, last = -1
        for (i, lv) in env.enumerated() where lv >= activeLevel {
            active += 1
            if first < 0 { first = i }
            last = i
        }

        if active < 2 || avgDb <= minAvgDb || first < 0 {
            r.valid = false; r.total = 0; r.grade = "未检测到人声"
            r.tips = [
                "未检测到清晰人声：请确认 Mac 的麦克风已授权给本应用（系统设置 → 隐私与安全性 → 麦克风），并靠近麦克风朗读。",
                "也可以先用「重听原声 → 同步朗读」练节奏，评分如实不计分。"
            ]
            return r
        }

        let span = last - first + 1
        let activeInSpan = env[first...last].filter { $0 >= activeLevel }.count
        r.speechRatio = Float(activeInSpan) / Float(span)
        var pause = span > 0 ? Float(span - activeInSpan) / Float(span) : max(0, pauseRatioIn)
        if pauseRatioIn > 0, !env.isEmpty {
            pause = max(pause, min(1, pauseRatioIn * 0.5 + pause * 0.5))
        }
        r.pauseRatio = pause

        var pc = 0, gap = 0
        if first + 1 <= last - 1 {
            for i in (first + 1)..<last {
                if env[i] < activeLevel {
                    gap += 1
                    if gap == 4 { pc += 1 }
                } else { gap = 0 }
            }
        }
        r.pauseCount = pc

        let refFrames = max(1, Int(round(Double(r.refDurMs) / Double(frameMs))))
        let refMask = referenceRhythm(s: s, frames: refFrames)
        var user = [Float](repeating: 0, count: refFrames)
        for k in 0..<refFrames {
            let pos = refFrames == 1 ? Float(first) : Float(first) + Float(last - first) * (Float(k) / Float(refFrames - 1))
            let idx = max(0, min(env.count - 1, Int(round(pos))))
            user[k] = max(0, min(1, Float(env[idx] - activeLevel) / max(20, Float(peakEnv - activeLevel))))
        }
        let rawCorr = max(0, min(1, pearson(refMask, user)))
        r.corr = rawCorr
        // 节奏相关度底分 25%：真正读完整句但受语速/音色影响相关度偏低时，不再直接判 0 节奏分
        r.rhythm = Int(round(Float(maxRhythm) * clamp01(0.25 + 0.75 * rawCorr)))

        // 完整度按“有效发声跨度”而不是整段录音时长计算，去掉开头/结尾空白对分数的挤压
        let activeSpanMs = max(1, Int(round(Double(span) * Double(frameMs))))
        let ratio = Float(activeSpanMs) / Float(r.refDurMs)
        let durScore: Float
        if ratio >= 0.75 && ratio <= 1.40 { durScore = 1 }
        else if ratio < 0.75 { durScore = clamp01(1 - (0.75 - ratio) / 0.55) }
        else { durScore = clamp01(1 - (ratio - 1.40) / 0.95) }
        let covScore = clamp01((r.speechRatio - 0.10) / 0.45)
        r.complete = Int(round(Float(maxComplete) * (0.60 * durScore + 0.40 * covScore)))
        r.recWpm = !s.words.isEmpty && activeSpanMs > 0 ? Int(round(Double(s.words.count) / (Double(activeSpanMs) / 60000.0))) : 0

        r.fluency = Int(round(Float(maxFluency) * clamp01(1 - (pause - 0.25) / 0.62)))
        let vAvg = clamp01((avgDb + 54) / 26)
        let vPeak = clamp01((peakDb + 40) / 26)
        r.volume = Int(round(Float(maxVolume) * (0.65 * vAvg + 0.35 * vPeak)))
        let on: Float = onsetMs < 0 ? 0 : clamp01(1 - Float(max(0, onsetMs - 500)) / 2200)
        r.onset = Int(round(Float(maxOnset) * on))

        r.valid = true
        r.total = min(100, max(0, r.rhythm + r.complete + r.fluency + r.volume + r.onset))
        r.grade = r.total >= 90 ? "优秀" : (r.total >= 80 ? "良好" : (r.total >= 65 ? "合格" : "需加强"))

        var tips: [String] = []
        if Float(r.rhythm) < Float(maxRhythm) * 0.62 {
            tips.append("节奏：发声 / 停顿位置和原句错开较多，先「重听原声」跟着拍子打节奏，再开口跟读。")
        }
        if Float(r.complete) < Float(maxComplete) * 0.65 {
            tips.append(ratio < 0.80
                ? "完整度：录音比原句短不少，可能没读完就停了，试着把整句读完。"
                : "完整度：录音比原句长（或拖音），尽量贴近原句时长与速度。")
        }
        if Float(r.fluency) < Float(maxFluency) * 0.62 {
            tips.append("流利度：句中停顿偏多，把词块连起来读，减少词与词之间的停顿。")
        }
        if Float(r.volume) < Float(maxVolume) * 0.60 {
            tips.append("音量：声音偏小或离麦克风远，靠近麦克风并提高一点音量。")
        }
        if Float(r.onset) < Float(maxOnset) * 0.60 {
            tips.append("起音：开口偏慢，听完原声后尽快跟上；可先听 2 遍再录。")
        }
        if tips.isEmpty {
            tips.append(r.total >= 90 ? "节奏、完整度与流利度都很稳，保持这个状态再跟 2 遍。" : "整体不错，继续注意重读词和句末语调，再跟一遍会更稳。")
        }
        r.tips = Array(tips.prefix(3))
        return r
    }

    public static func referenceRhythm(s: Sentence, frames: Int) -> [Float] {
        var m = [Float](repeating: 0, count: max(1, frames))
        if s.words.isEmpty {
            if s.durMs > 0 { for i in m.indices { m[i] = 1 } }
            return m
        }
        let dur = max(1, s.durMs)
        for (i, w) in s.words.enumerated() {
            let start = max(0, min(dur, w.t))
            let next = i + 1 < s.words.count ? s.words[i + 1].t : dur
            let end = max(start + 1, min(dur, next))
            let occ: Float = i + 1 < s.words.count ? 0.72 : 1.0
            let from = Int(floor(Double(start) * Double(frames) / Double(dur)))
            let to = Int(ceil(Double(start) + Double(end - start) * Double(occ)) * Double(frames) / Double(dur))
            let last = max(from + 1, to)
            for k in from..<last where k >= 0 && k < m.count { m[k] = 1 }
        }
        return m
    }

    public static func rmsToLevel(_ rms: Double) -> Int {
        let db = 20 * log10(max(rms, 1e-5) / 32768.0)
        let v = Int(round((db + 42.0) / 38.0 * 100.0))
        return max(0, min(100, v))
    }

    private static func pearson(_ a: [Float], _ b: [Float]) -> Float {
        let n = min(a.count, b.count)
        if n <= 1 { return 0 }
        var ma = 0.0, mb = 0.0
        for i in 0..<n { ma += Double(a[i]); mb += Double(b[i]) }
        ma /= Double(n); mb /= Double(n)
        var num = 0.0, da = 0.0, db = 0.0
        for i in 0..<n {
            let x = Double(a[i]) - ma, y = Double(b[i]) - mb
            num += x * y; da += x * x; db += y * y
        }
        if da < 1e-9 || db < 1e-9 { return 0 }
        return Float(num / (da.squareRoot() * db.squareRoot()))
    }

    private static func clamp01(_ v: Float) -> Float { min(1, max(0, v)) }
}
