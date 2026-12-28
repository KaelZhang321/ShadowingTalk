import Foundation

// MARK: - 音频信号处理（纯 Swift，用于去头静音对齐、叠加波形与词级片段回放）

public enum AudioSignal {
    /// 与参考 Pcm16MonoAudio 一致的能量门限：int16 均方 > 90000（即 RMS ≈ 300 / 32768）
    public static let activeRms: Float = 300.0 / 32768.0

    public static func rmsSquared(_ slice: ArraySlice<Float>) -> Double {
        guard !slice.isEmpty else { return 0 }
        var sum = 0.0
        for v in slice { sum += Double(v) * Double(v) }
        return sum / Double(slice.count)
    }

    /// 只裁掉开头静音（3 个连续 10ms 有效帧判定发声起点，保留 40ms pre-roll 保护弱辅音），保留句中停顿与真实语速。
    /// 返回裁剪后的样本与在原数组中的起始样本下标（便于把句中片段映射回原录音时间轴）。
    public static func trimLeadingSilence(samples: [Float], sampleRate: Int) -> (samples: [Float], startOffsetSamples: Int) {
        let count = samples.count
        let frame = max(1, sampleRate / 100)
        guard sampleRate > 0, count >= frame else { return ([], 0) }
        let thresholdSq = Double(activeRms * activeRms)
        var activeFrames = 0
        var start = 0
        while start + frame <= count {
            let sq = rmsSquared(samples[start..<(start + frame)])
            activeFrames = sq > thresholdSq ? activeFrames + 1 : 0
            if activeFrames >= 3 {
                let cutFrameStart = start - frame * 2 // 当前已是第 3 个连续有效帧，回退到首个有效帧
                let firstActive = max(0, cutFrameStart)
                let withPreroll = max(0, firstActive - frame * 4)
                return (Array(samples[withPreroll..<count]), withPreroll)
            }
            start += frame
        }
        return ([], 0)
    }

    /// 只保留发声主体（去掉头尾静音，供计算真实发声跨度与时长比）
    public static func trimBothEnds(samples: [Float], sampleRate: Int) -> [Float] {
        let leading = trimLeadingSilence(samples: samples, sampleRate: sampleRate).samples
        guard !leading.isEmpty else { return [] }
        let frame = max(1, sampleRate / 100)
        let thresholdSq = Double(activeRms * activeRms)
        let count = leading.count
        var i = count
        while i >= frame {
            let start = i - frame
            if rmsSquared(leading[start..<i]) > thresholdSq {
                let endSample = min(count, i + frame * 2) // 尾部留 20ms 余量保护尾音
                return Array(leading[0..<endSample])
            }
            i -= frame
        }
        return leading
    }

    /// RMS 波形桶（返回 0…1 的原始 RMS 振幅，视图层用同一比例尺归一以保证两条波形真实可对比）
    public static func waveform(samples: [Float], buckets: Int = 192) -> [Double] {
        guard samples.count >= 2, buckets > 0 else { return [] }
        let n = min(buckets, samples.count)
        let window = max(1, samples.count / n)
        var out: [Double] = []
        out.reserveCapacity(n)
        for b in 0..<n {
            let start = b * window
            if start >= samples.count { break }
            let end = min(samples.count, start + window)
            out.append(sqrt(rmsSquared(samples[start..<end])))
        }
        return out
    }

    /// 参考 Pcm16MonoAudio.excerpt(range, paddingMs:)：按毫秒从原始录音中截取单词片段（带前后留白）
    public static func excerpt(samples: [Float], sampleRate: Int, startMs: Int, endMs: Int, paddingMs: Int = 0) -> [Float] {
        guard sampleRate > 0, endMs > startMs, !samples.isEmpty else { return [] }
        let durMs = Int(Double(samples.count) * 1000.0 / Double(sampleRate))
        let s = max(0, min(durMs, startMs - max(0, paddingMs)))
        let e = max(s, min(durMs, endMs + max(0, paddingMs)))
        guard e > s else { return [] }
        let i0 = max(0, min(samples.count, Int(Double(s) * Double(sampleRate) / 1000.0)))
        let i1 = max(i0, min(samples.count, Int(Double(e) * Double(sampleRate) / 1000.0)))
        return Array(samples[i0..<i1])
    }

    /// 线性插值重采样（用于测试与轻量波形处理；正式导出用 AVAssetReader 高质量重采样）
    public static func resampleLinear(samples: [Float], fromRate: Int, toRate: Int) -> [Float] {
        guard fromRate > 0, toRate > 0, !samples.isEmpty else { return [] }
        if fromRate == toRate { return samples }
        let outCount = max(1, Int(round(Double(samples.count) * Double(toRate) / Double(fromRate))))
        var out = [Float](repeating: 0, count: outCount)
        let scale = Double(fromRate) / Double(toRate)
        for i in 0..<outCount {
            let pos = Double(i) * scale
            let idx = Int(pos)
            let frac = Float(pos - Double(idx))
            let a = samples[min(samples.count - 1, idx)]
            let b = samples[min(samples.count - 1, idx + 1)]
            out[i] = a + (b - a) * frac
        }
        return out
    }

    /// 解析 16-bit PCM 单声道/多声道 WAV 为单声道 Float 数组（读取本机录音做波形与词级 excerpt）
    public static func parseWavPCM16(_ data: Data) -> (samples: [Float], sampleRate: Int)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 44,
              String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF",
              String(bytes: bytes[8..<12], encoding: .ascii) == "WAVE" else { return nil }
        func u16(_ off: Int) -> Int { Int(bytes[off]) | (Int(bytes[off + 1]) << 8) }
        func u32(_ off: Int) -> Int { Int(bytes[off]) | (Int(bytes[off + 1]) << 8) | (Int(bytes[off + 2]) << 16) | (Int(bytes[off + 3]) << 24) }
        var offset = 12
        var sampleRate = 0, channels = 1, bits = 0, format = 0
        var pcmStart = -1, pcmSize = 0
        while offset + 8 <= bytes.count {
            let id = String(bytes: bytes[offset..<(offset + 4)], encoding: .ascii) ?? ""
            let size = u32(offset + 4)
            let start = offset + 8
            guard start + size <= bytes.count else { break }
            if id == "fmt " && size >= 16 {
                format = u16(start); channels = u16(start + 2)
                sampleRate = u32(start + 4); bits = u16(start + 14)
            } else if id == "data" {
                pcmStart = start; pcmSize = size
            }
            offset = start + size + (size % 2)
        }
        guard format == 1, bits == 16, sampleRate > 0, channels >= 1, pcmStart >= 0 else { return nil }
        let frames = pcmSize / (2 * channels)
        var mono = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            var sum = 0.0
            for c in 0..<channels {
                let p = pcmStart + (i * channels + c) * 2
                let v = Int16(bitPattern: UInt16(bytes[p]) | (UInt16(bytes[p + 1]) << 8))
                sum += Double(v) / 32768.0
            }
            mono[i] = Float(sum / Double(channels))
        }
        return (mono, sampleRate)
    }

    public static func makeWavData(samples: [Float], sampleRate: Int) -> Data {
        let count = max(1, samples.count)
        var data = Data()
        let byteRate = UInt32(sampleRate * 2)
        let dataSize = UInt32(count * 2)
        func u32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        data.append("RIFF".data(using: .ascii)!)
        u32(36 + dataSize)
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(byteRate); u16(2); u16(16)
        data.append("data".data(using: .ascii)!)
        u32(dataSize)
        for i in 0..<count {
            let s = i < samples.count ? max(-1.0, min(1.0, samples[i])) : 0
            let v = Int16(clamping: Int32((s * 32767.0).rounded()))
            u16(UInt16(bitPattern: v).littleEndian)
        }
        return data
    }
}

// MARK: - 词级识别对齐（基于 macOS 本机语音识别结果做词序对齐；诚实标注为词匹配而非音素评分）

public enum WordMatchStatus: String, Equatable {
    case matched      // 识别到且词形一致
    case missing      // 未识别到该参考词（可能漏读，或发音不清未被识别）
    case uncertain    // 该位置识别成了别的词（可能发音偏差或口音差异）
}

public struct RecognizedToken: Equatable {
    public var text: String
    public var startMs: Int
    public var endMs: Int
    public init(text: String, startMs: Int, endMs: Int) {
        self.text = text; self.startMs = startMs; self.endMs = endMs
    }
}

public struct AlignedRefWord: Equatable {
    public var index: Int
    public var text: String
    public var status: WordMatchStatus
    public var recognizedText: String?
    public var audioRange: (startMs: Int, endMs: Int)?

    public static func == (lhs: AlignedRefWord, rhs: AlignedRefWord) -> Bool {
        lhs.index == rhs.index && lhs.text == rhs.text && lhs.status == rhs.status &&
        lhs.recognizedText == rhs.recognizedText &&
        lhs.audioRange?.startMs == rhs.audioRange?.startMs && lhs.audioRange?.endMs == rhs.audioRange?.endMs
    }
}

public struct WordAlignmentResult: Equatable {
    public var words: [AlignedRefWord]
    public var extras: [RecognizedToken] // 多读出/重复读的词
    public var matchedCount: Int
    public var missingCount: Int
    public var uncertainCount: Int

    public var matchRate: Int {
        guard !words.isEmpty else { return 0 }
        return Int(round(Double(matchedCount) / Double(words.count) * 100.0))
    }
}

public enum WordAligner {
    public static func normalize(_ word: String) -> String {
        word.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map { String($0) }.joined()
    }

    public static func referenceWords(from s: Sentence) -> [String] {
        let fromWords = s.words.map { $0.w }.filter { !normalize($0).isEmpty }
        if !fromWords.isEmpty { return fromWords }
        return s.text.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !normalize($0).isEmpty }
    }

    /// 替换代价：完全相同 0；共享明显前缀（如 doing→do 的部分识别）0.6；其余不同词 1.15（小于一删一插的 2.0）
    public static func substitutionCost(_ a: String, _ b: String) -> Double {
        if a.isEmpty || b.isEmpty { return 1.15 }
        if a == b { return 0.0 }
        if a.hasPrefix(b) || b.hasPrefix(a) { return min(a.count, b.count) >= 2 ? 0.6 : 1.15 }
        let prefix = zip(a, b).prefix(while: { $0 == $1 }).count
        return prefix >= 3 ? 0.6 : 1.15
    }

    /// Needleman-Wunsch 全局词对齐：优先匹配相同词作锚点，减少把顺序正确的句子误判为大量替换
    public static func align(referenceWords ref: [String], tokens: [RecognizedToken]) -> WordAlignmentResult {
        let rNorm = ref.map(normalize)
        let tNorm = tokens.map { normalize($0.text) }
        let n = ref.count, m = tokens.count
        var dp = Array(repeating: Array(repeating: 0.0, count: m + 1), count: n + 1)
        if n > 0 { for i in 1...n { dp[i][0] = Double(i) } }
        if m > 0 { for j in 1...m { dp[0][j] = Double(j) } }
        if n > 0, m > 0 {
            for i in 1...n {
                for j in 1...m {
                    let costSub = Self.substitutionCost(rNorm[i - 1], tNorm[j - 1])
                    let del = dp[i - 1][j] + 1.0
                    let ins = dp[i][j - 1] + 1.0
                    dp[i][j] = min(del, ins, dp[i - 1][j - 1] + costSub)
                }
            }
        }

        var opAt: [Int: (status: WordMatchStatus, tokenIdx: Int?)] = [:]
        var extras: [RecognizedToken] = []
        var i = n, j = m
        while i > 0 || j > 0 {
            if i > 0, j > 0 {
                let costSub = Self.substitutionCost(rNorm[i - 1], tNorm[j - 1])
                if abs(dp[i][j] - (dp[i - 1][j - 1] + costSub)) < 1e-6 {
                    opAt[i - 1] = costSub == 0 ? (.matched, j - 1) : (.uncertain, j - 1)
                    i -= 1; j -= 1; continue
                }
            }
            if i > 0, abs(dp[i][j] - (dp[i - 1][j] + 1.0)) < 1e-6 {
                opAt[i - 1] = (.missing, nil)
                i -= 1; continue
            }
            if j > 0 {
                extras.append(tokens[j - 1])
                j -= 1
            }
        }
        extras.reverse()

        var words: [AlignedRefWord] = []
        var matched = 0, missing = 0, uncertain = 0
        for idx in 0..<n {
            let op = opAt[idx] ?? (.missing, nil)
            let range: (Int, Int)?
            switch op.status {
            case .matched:
                matched += 1
            case .missing:
                missing += 1
            case .uncertain:
                uncertain += 1
            }
            if let ti = op.tokenIdx, tokens.indices.contains(ti), tokens[ti].endMs > tokens[ti].startMs {
                range = (tokens[ti].startMs, tokens[ti].endMs)
            } else {
                range = nil // 漏读词不绑定邻近词音频，避免试听串词；UI 改用 TTS 示范该词读音
            }
            words.append(AlignedRefWord(index: idx, text: ref[idx], status: op.status,
                                        recognizedText: op.tokenIdx.flatMap { tokens.indices.contains($0) ? tokens[$0].text : nil },
                                        audioRange: range))
        }
        return WordAlignmentResult(words: words, extras: extras, matchedCount: matched,
                                   missingCount: missing, uncertainCount: uncertain)
    }
}

// MARK: - 发音要领提示库（结合词级识别结果、语料音变标注与节奏评分给出具体可执行建议）

public enum PronunciationTips {
    public static func articulationHint(for phone: String) -> String? {
        let p = phone.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let table: [String: String] = [
            "θ": "舌尖轻搭在上下门牙之间，留细缝送气，声带不振动，不要用 s 代替。",
            "ð": "舌尖轻搭在上下门牙之间，留细缝送气的同时让声带振动。",
            "f": "上齿轻触下唇内侧，让气流从唇齿缝里挤出，不要双唇闭合发成 p。",
            "v": "上齿轻触下唇并带动声带振动，句尾 v 不要加成汉语「乌」。",
            "s": "舌尖靠近上齿龈后方留窄缝送气，保持扁平细长气流。",
            "z": "舌尖位置同 s，但声带要振动。",
            "ʃ": "嘴唇略圆略前突，舌尖抬向上齿龈后，发出宽而柔和的摩擦声。",
            "tʃ": "先短暂堵住气流再释放摩擦，像一声短促的「吃」去掉韵母。",
            "dʒ": "位置同 tʃ，但声带同步振动，注意不要读成重读的「借」。",
            "ŋ": "嘴巴微张，舌尖放下，舌根抬起贴软腭让声音走鼻腔，末尾不要再加 g 的爆破音。",
            "r": "舌尖向后卷起悬空，不要碰到上腭，避免读成汉语「日」或「勒」。",
            "l": "舌尖抵住上齿龈，舌身下凹让气流从两侧通过；词尾暗 l 保持舌尖贴上齿龈。",
            "æ": "嘴张得比 /e/ 更大，嘴角向两边略拉，声音扁平靠前。",
            "ə": "舌头放松放平，音量轻、时值短，重音外的非重读音节一带而过。",
            "ɪ": "嘴角微松，舌位比 /iː/ 低而短，不要把短音读成拉长的「伊」。"
        ]
        return table[p]
    }

    /// 针对常见拼写特征的发音提醒（词中 th、-ng 尾、sh/ch、t/d 后 -ed 规则等）
    public static func wordSpellingHint(for rawWord: String) -> String? {
        let w = WordAligner.normalize(rawWord)
        if w.count < 2 { return nil }
        if w.hasSuffix("tion") || w.hasSuffix("sion") { return "词尾 -tion/-sion 读成清晰的 /ʃən/，核心是一个舌位靠后的 sh 音加轻弱元音。" }
        if w.contains("th") { return "含 th 的词注意舌尖轻咬齿间送气（清音 /θ/ 或浊音 /ð/），不要直接用 s/z 替代。" }
        if w.hasSuffix("ng") && w.count >= 4 { return "词尾 -ng 舌根抬到软腭收尾，后面不要再多带出一个 g 或「哥」的元音。" }
        if w.hasSuffix("ed") && w.count >= 4 {
            let stem = String(w.dropLast(2))
            if stem.hasSuffix("t") || stem.hasSuffix("d") { return "词尾 -ed 在 /t/ 或 /d/ 后读成独立一拍 /ɪd/，要听出这最后一个轻音节。" }
            if let last = stem.last, "pbfkqscgh".contains(last) { return "词尾 -ed 在清辅音后读轻短的 /t/，不要额外加元音读成「埃德」。" }
            return "词尾 -ed 在浊音后读浊辅音 /d/，声带收尾振动、不要加元音。"
        }
        if w.hasPrefix("sh") { return "sh 音嘴唇略圆前突，舌身放松，不要读成又扁又尖的 s。" }
        if w.hasPrefix("ch") { return "ch 音先阻后擦、短促干脆，词尾 ch 不要拖出额外元音。" }
        return nil
    }

    public static func coachingTips(alignment: WordAlignmentResult?, score: ShadowScore.Result?, sentence: Sentence, maxTips: Int = 3) -> [String] {
        var tips: [String] = []
        if let al = alignment {
            let problemWords = al.words.filter { $0.status == .missing || $0.status == .uncertain }
            if !problemWords.isEmpty {
                let missingNames = al.words.filter { $0.status == .missing }.prefix(3).map(\.text)
                if !missingNames.isEmpty {
                    tips.append("未识别到「\(missingNames.joined(separator: " / "))」：可能漏读，或重音/尾音太轻没被机器听清；先听原声把这些词读饱满。")
                } else {
                    let pairs = problemWords.prefix(2).map { "\($0.text)→\($0.recognizedText ?? "其他")" }.joined(separator: "，")
                    tips.append("有 \(al.uncertainCount) 处识别成了别的词（\(pairs)）：对照原声检查元音口型与尾辅音。")
                }
                // 与语料自带音变提示联动
                for w in problemWords.prefix(2) {
                    let key = WordAligner.normalize(w.text)
                    if let ch = sentence.changes.first(where: { let f = WordAligner.normalize($0.from); return !f.isEmpty && !key.isEmpty && ($0.from.count >= 2) && (f.contains(key) || WordAligner.normalize($0.to).contains(key) || key.contains(f)) }) {
                        tips.append("语料音变提示（\(ch.type)）：\(ch.hint.isEmpty ? "\(ch.from) → \(ch.to)" : ch.hint)")
                        break
                    }
                    if let h = wordSpellingHint(for: w.text) {
                        tips.append("「\(w.text)」：\(h)")
                        break
                    }
                }
            } else if al.extras.count >= 2 {
                tips.append("识别出较多额外词（如 \(al.extras.prefix(3).map(\.text).joined(separator: " "))）：放慢语速，按意群干净起音，减少重复或口头禅填充。")
            }
        }
        if tips.count < 2, let sc = score {
            for t in sc.tips where tips.count < 2 {
                if !tips.contains(t) { tips.append(t) }
            }
        }
        if tips.isEmpty {
            tips.append("词序与识别匹配良好；再对照叠加波形检查句中停顿位置和重读词力度，争取一次比一次贴近原声。")
        }
        return Array(tips.prefix(maxTips))
    }
}
