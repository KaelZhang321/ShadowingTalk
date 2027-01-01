import Foundation

/// 经过 VAD 检测或打包后的语音时间段（毫秒，基于统一 16 kHz 无压缩 PCM 采样域）。
public struct SpeechSegmentMs: Equatable, Sendable {
    public var startMs: Int
    public var endMs: Int

    public init(startMs: Int, endMs: Int) {
        self.startMs = startMs
        self.endMs = endMs
    }

    public var durationMs: Int { max(0, endMs - startMs) }
}

/// 经过间隙约束非对称精修与波谷/过零点吸附后的句子裁剪区间。
public struct AsymmetricSentenceClip: Equatable, Sendable {
    public var idx: Int
    public var text: String
    public var rawStartMs: Int
    public var rawEndMs: Int
    public var cutStartMs: Int
    public var cutEndMs: Int
    public var gapPrevMs: Int
    public var gapNextMs: Int
    public var tokens: [NativeWordToken]

    public init(idx: Int, text: String,
                rawStartMs: Int, rawEndMs: Int,
                cutStartMs: Int, cutEndMs: Int,
                gapPrevMs: Int, gapNextMs: Int,
                tokens: [NativeWordToken] = []) {
        self.idx = idx
        self.text = text
        self.rawStartMs = rawStartMs
        self.rawEndMs = rawEndMs
        self.cutStartMs = cutStartMs
        self.cutEndMs = cutEndMs
        self.gapPrevMs = gapPrevMs
        self.gapNextMs = gapNextMs
        self.tokens = tokens
    }

    public var rawDurationMs: Int { max(0, rawEndMs - rawStartMs) }
    public var cutDurationMs: Int { max(0, cutEndMs - cutStartMs) }

    /// 句首与前句紧贴（连读无静音缝）时返回 true，建议施加 10–12 ms 防爆音微淡入。
    public func needsTightFadeIn(thresholdMs: Int = 40) -> Bool { gapPrevMs < thresholdMs }

    /// 句尾与后句紧贴（连读无静音缝）时返回 true，建议施加 10–12 ms 防爆音微淡出。
    public func needsTightFadeOut(thresholdMs: Int = 40) -> Bool { gapNextMs < thresholdMs }
}

/// 论文级视频/音频按句精准截取核心算法库（纯 Swift、零 Python/网络/第三方模型依赖）：
/// 1. 自适应底噪 RMS 滞回 VAD（无 CoreML Silero 模型时的确定性本地兜底）
/// 2. WhisperX 风格 VAD Cut & Merge + 超长段末尾 5s 能量谷安全拆分（`packVadSegments`）
/// 3. 论文级五步时间戳修复（偏差补偿、越界钳制、`<50 ms` 静音确认幻觉过滤、单调性修复、零时长碰撞修复）
/// 4. 中英双语标点切句 + 归一化字符游标回映（`splitSentencesZhEn` / `mapSentencesToTokens`）
/// 5. 间隙约束非对称裁剪 + 10ms/2ms RMS 能量谷 + 过零点微吸附（`buildAsymmetricClips` / `snapToEnergyValleyAndZeroCrossing`）
/// 6. 孤立短碎片按近邻间隙条件合并（`mergeShortSentenceClips`）
public enum AlignmentRefinement {
    private static let terminalPunct: Set<Character> = ["。", "！", "？", "!", "?", "；", ";"]
    private static let abbrevWords: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "st", "vs", "etc", "jr", "sr",
        "u.s", "u.k", "a.m", "p.m", "e.g", "i.e", "no", "vol", "fig", "approx",
        "dept", "univ", "inc", "ltd", "corp", "co", "jan", "feb", "mar", "apr",
        "jun", "jul", "aug", "sep", "sept", "oct", "nov", "dec", "ph.d", "m.d",
    ]

    // MARK: - 1. 归一化文本匹配

    /// 保留 Unicode 字母（含 CJK 汉字/假名/谚文）、数字与撇号，对齐强对齐器 clean_token 行为。
    public static func normalizeForMatch(_ s: String) -> String {
        let unified = s
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .lowercased()
        var out = ""
        out.reserveCapacity(unified.count)
        for sc in unified.unicodeScalars {
            if sc == "'" || CharacterSet.alphanumerics.contains(sc) {
                out.unicodeScalars.append(sc)
            }
        }
        return out
    }

    // MARK: - 2. 纯 Swift 自适应底噪 RMS 滞回 VAD（离线零依赖）

    /// 对 16 kHz 单声道 Float PCM 执行自适应能量 VAD，产出语音活动段列表（毫秒）。
    /// 当本机未安装 Silero VAD CoreML 模型时作为确定性离线兜底，绝不阻塞下载。
    public static func detectAdaptiveSpeechSegments(
        samples: [Float],
        sampleRate: Int = 16_000,
        minSpeechMs: Int = 250,
        minSilenceMs: Int = 200,
        speechPadMs: Int = 30
    ) -> [SpeechSegmentMs] {
        let sr = max(8_000, sampleRate)
        let audioDurMs = Int((Double(samples.count) * 1000.0 / Double(sr)).rounded())
        guard samples.count >= sr / 5, audioDurMs > 0 else {
            return audioDurMs > 0 ? [SpeechSegmentMs(startMs: 0, endMs: audioDurMs)] : []
        }

        let winSamples = max(64, sr * 20 / 1000)   // 20 ms 窗
        let hopSamples = max(32, sr * 10 / 1000)   // 10 ms 帧移
        let frameCount = max(0, (samples.count - winSamples) / hopSamples + 1)
        guard frameCount > 0 else {
            return [SpeechSegmentMs(startMs: 0, endMs: audioDurMs)]
        }

        var dbFrames = [Double](repeating: -100.0, count: frameCount)
        let invWin = 1.0 / Double(winSamples)
        for i in 0..<frameCount {
            let start = i * hopSamples
            var sumSq = 0.0
            for k in 0..<winSamples {
                let v = Double(samples[start + k])
                sumSq += v * v
            }
            let rms = sqrt(sumSq * invWin)
            dbFrames[i] = 20.0 * log10(max(1e-6, rms))
        }

        // 3 点滑动平滑（30 ms）抑制单帧瞬态毛刺
        var smooth = [Double](repeating: -100.0, count: frameCount)
        for i in 0..<frameCount {
            let lo = max(0, i - 1)
            let hi = min(frameCount - 1, i + 1)
            var acc = 0.0
            for j in lo...hi { acc += dbFrames[j] }
            smooth[i] = acc / Double(hi - lo + 1)
        }

        let sortedDB = smooth.sorted()
        let noiseFloor = sortedDB[max(0, min(sortedDB.count - 1, Int(Double(sortedDB.count - 1) * 0.15)))]
        let speechPeak = sortedDB[max(0, min(sortedDB.count - 1, Int(Double(sortedDB.count - 1) * 0.90)))]
        let dynRange = speechPeak - noiseFloor

        // 动态范围极小：纯静音返回空，持续人声/强音返回整段
        if dynRange < 6.0 {
            return speechPeak > -42.0 ? [SpeechSegmentMs(startMs: 0, endMs: audioDurMs)] : []
        }

        let enterThresh = max(-48.0, noiseFloor + max(6.0, dynRange * 0.30))
        let exitThresh = max(-52.0, noiseFloor + max(3.0, dynRange * 0.16))
        let minSilenceFrames = max(1, minSilenceMs / 10)
        let minSpeechFrames = max(1, minSpeechMs / 10)

        var rawSegs: [(startFrame: Int, endFrame: Int)] = []
        var inSpeech = false
        var segStart = 0
        var silenceRun = 0

        for i in 0..<frameCount {
            let v = smooth[i]
            if !inSpeech {
                if v >= enterThresh {
                    inSpeech = true
                    segStart = i
                    silenceRun = 0
                }
            } else {
                if v < exitThresh {
                    silenceRun += 1
                    if silenceRun >= minSilenceFrames {
                        let segEnd = max(segStart + 1, i - silenceRun + 1)
                        if segEnd - segStart >= minSpeechFrames {
                            rawSegs.append((segStart, segEnd))
                        }
                        inSpeech = false
                        silenceRun = 0
                    }
                } else {
                    silenceRun = 0
                }
            }
        }
        if inSpeech {
            let segEnd = max(segStart + 1, frameCount - silenceRun)
            if segEnd - segStart >= minSpeechFrames {
                rawSegs.append((segStart, segEnd))
            }
        }

        if rawSegs.isEmpty {
            return speechPeak > -42.0 ? [SpeechSegmentMs(startMs: 0, endMs: audioDurMs)] : []
        }

        var out: [SpeechSegmentMs] = []
        for (idx, seg) in rawSegs.enumerated() {
            let sMs = max(0, seg.startFrame * 10 - speechPadMs)
            let eMs = min(audioDurMs, seg.endFrame * 10 + 10 + speechPadMs)
            if idx > 0, sMs <= out[out.count - 1].endMs {
                out[out.count - 1].endMs = max(out[out.count - 1].endMs, eMs)
            } else if eMs > sMs {
                out.append(SpeechSegmentMs(startMs: sMs, endMs: eMs))
            }
        }
        return out
    }

    // MARK: - 3. WhisperX 风格 VAD Cut & Merge + 能量谷安全拆分

    /// 在 `[lowMs, highMs]` 内按 20ms 窗 / 5ms 步长寻找最低 RMS 能量谷中心（毫秒）。
    public static func findMinRMSSplitMs(
        samples: [Float],
        sampleRate: Int = 16_000,
        lowMs: Int,
        highMs: Int,
        winMs: Double = 20.0,
        hopMs: Double = 5.0
    ) -> Int {
        let sr = max(8_000, sampleRate)
        let iLow = max(0, Int((Double(lowMs) * Double(sr) / 1000.0).rounded()))
        let iHigh = min(samples.count, Int((Double(highMs) * Double(sr) / 1000.0).rounded()))
        let win = max(32, Int((winMs * Double(sr) / 1000.0).rounded()))
        let hop = max(8, Int((hopMs * Double(sr) / 1000.0).rounded()))
        guard iHigh - iLow > win else {
            return (lowMs + highMs) / 2
        }

        var bestEnergy = Double.infinity
        var bestPos = (iLow + iHigh) / 2
        let invWin = 1.0 / Double(win)
        var p = iLow
        while p <= iHigh - win {
            var sumSq = 0.0
            for k in 0..<win {
                let v = Double(samples[p + k])
                sumSq += v * v
            }
            let rms = sqrt(sumSq * invWin)
            if rms < bestEnergy {
                bestEnergy = rms
                bestPos = p + win / 2
            }
            p += hop
        }
        return Int((Double(bestPos) * 1000.0 / Double(sr)).rounded())
    }

    /// WhisperX 风格 VAD Cut & Merge：
    /// - 在静音停顿处合并相邻语音段至 `<= maxChunkMs`（默认 35s，兼顾 Parakeet/Speech 精度与上下文）；
    /// - 若单段连续语音自身超过 `maxChunkMs`，在末尾 5s 窗口内寻找最低 RMS 能量谷安全拆分；
    /// - 在不越过邻块中点的前提下外扩微小余量 `chunkPadMs`（默认 80ms），避免截断首尾辅音。
    public static func packVadSegments(
        segments: [SpeechSegmentMs],
        audioDurMs: Int,
        samples: [Float]? = nil,
        sampleRate: Int = 16_000,
        maxChunkMs: Int = 35_000,
        maxMergeGapMs: Int = 2_000,
        chunkPadMs: Int = 80
    ) -> [SpeechSegmentMs] {
        guard audioDurMs > 0 else { return [] }
        let ordered = segments
            .map { SpeechSegmentMs(startMs: max(0, $0.startMs), endMs: min(audioDurMs, $0.endMs)) }
            .filter { $0.endMs > $0.startMs }
            .sorted { $0.startMs < $1.startMs }

        let base: [SpeechSegmentMs] = ordered.isEmpty
            ? [SpeechSegmentMs(startMs: 0, endMs: audioDurMs)]
            : ordered

        // 1) 在静音停顿处合并相邻语音段
        var merged: [SpeechSegmentMs] = []
        var curS = base[0].startMs
        var curE = base[0].endMs
        for seg in base.dropFirst() {
            if (seg.startMs - curE) <= maxMergeGapMs && (seg.endMs - curS) <= maxChunkMs {
                curE = max(curE, seg.endMs)
            } else {
                merged.append(SpeechSegmentMs(startMs: curS, endMs: curE))
                curS = seg.startMs
                curE = seg.endMs
            }
        }
        merged.append(SpeechSegmentMs(startMs: curS, endMs: curE))

        // 2) 超长连续语音在末尾 5s 窗口内按最低 RMS 能量谷安全拆分
        var safe: [SpeechSegmentMs] = []
        for seg in merged {
            var pos = seg.startMs
            while (seg.endMs - pos) > maxChunkMs {
                let winEnd = min(seg.endMs, pos + maxChunkMs)
                let tailWin = min(5_000, max(1_000, maxChunkMs / 4))
                let winStart = max(pos + 1_000, winEnd - tailWin)
                let splitT: Int
                if let wav = samples, !wav.isEmpty {
                    splitT = findMinRMSSplitMs(samples: wav, sampleRate: sampleRate, lowMs: winStart, highMs: winEnd)
                } else {
                    splitT = winEnd
                }
                let clampedSplit = max(pos + 500, min(seg.endMs - 50, splitT))
                safe.append(SpeechSegmentMs(startMs: pos, endMs: clampedSplit))
                pos = clampedSplit
            }
            if seg.endMs > pos + 50 {
                safe.append(SpeechSegmentMs(startMs: pos, endMs: seg.endMs))
            }
        }

        // 3) 不越过邻块中点的安全微小外扩
        var padded: [SpeechSegmentMs] = []
        for i in 0..<safe.count {
            let s = safe[i].startMs
            let e = safe[i].endMs
            let prevE = i > 0 ? safe[i - 1].endMs : 0
            let nextS = i + 1 < safe.count ? safe[i + 1].startMs : audioDurMs
            let ps: Int
            if i > 0 {
                let midPrev = prevE + max(0, s - prevE) / 2
                ps = max(midPrev, s - chunkPadMs)
            } else {
                ps = max(0, s - chunkPadMs)
            }
            let pe: Int
            if i + 1 < safe.count {
                let midNext = e + max(0, nextS - e) / 2
                pe = min(midNext, e + chunkPadMs)
            } else {
                pe = min(audioDurMs, e + chunkPadMs)
            }
            padded.append(SpeechSegmentMs(startMs: ps, endMs: max(ps + 50, pe)))
        }
        return padded
    }

    // MARK: - 4. 论文级五步时间戳修复（含 Issue #197 零时长碰撞修复 & <50ms 静音幻觉过滤）

    /// `biasOffsetMs` 符号约定：`bias = 预测时间 - 真实时间`（偏晚为正，偏早为负）。
    /// 依次执行：
    /// 1) 系统性偏差全局扣除；
    /// 2) 钳制到 `[0, audioDurMs]`；
    /// 3) CrisperWhisper `< 50 ms` 且低能量静音确认的幻觉短 token 剔除（真实短词与口语填充词保留）；
    /// 4) 单调性与重叠修复（中点切分）；
    /// 5) 零时长碰撞修复（`endMs <= startMs`）：优先向两侧空闲间隙扩展，其次借用邻词至多 35%。
    public static func repairAlignedTokens(
        tokens: [NativeWordToken],
        audioDurMs: Int,
        biasOffsetMs: Int = 0,
        minWordDurMs: Int = 40,
        dropShortArtifactMs: Int = 50,
        samples: [Float]? = nil,
        sampleRate: Int = 16_000,
        silenceRMSThresh: Double = 0.005
    ) -> [NativeWordToken] {
        guard !tokens.isEmpty else { return [] }
        let durCap = max(
            audioDurMs,
            tokens.map { max(0, $0.endMs - biasOffsetMs) }.max() ?? 0
        )
        let effectiveCap = audioDurMs > 0 ? audioDurMs : durCap

        // 1) 偏差扣除 + 2) 钳制到 [0, effectiveCap]
        var spans: [NativeWordToken] = []
        spans.reserveCapacity(tokens.count)
        for tok in tokens {
            let trimmed = tok.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            var sAdj = max(0, min(effectiveCap, tok.startMs - biasOffsetMs))
            var eAdj = max(0, min(effectiveCap, tok.endMs - biasOffsetMs))
            if eAdj < sAdj {
                let mid = (sAdj + eAdj) / 2
                sAdj = mid
                eAdj = mid
            }
            spans.append(NativeWordToken(text: trimmed, startMs: sAdj, endMs: eAdj))
        }
        guard !spans.isEmpty else { return [] }
        spans.sort { a, b in
            if a.startMs != b.startMs { return a.startMs < b.startMs }
            return a.endMs < b.endMs
        }

        // 3) 可选 CrisperWhisper <50ms 且低能量静音确认的幻觉短 token 剔除
        if let wav = samples, !wav.isEmpty, dropShortArtifactMs > 0 {
            let sr = max(8_000, sampleRate)
            var kept: [NativeWordToken] = []
            kept.reserveCapacity(spans.count)
            for sp in spans {
                let dur = sp.endMs - sp.startMs
                if dur > 0 && dur < dropShortArtifactMs {
                    let i0 = max(0, min(wav.count - 1, Int(Double(sp.startMs) * Double(sr) / 1000.0)))
                    let i1 = min(wav.count, max(i0 + 1, Int(Double(sp.endMs) * Double(sr) / 1000.0)))
                    var sumSq = 0.0
                    for k in i0..<i1 {
                        let v = Double(wav[k])
                        sumSq += v * v
                    }
                    let rms = sqrt(sumSq / Double(max(1, i1 - i0)))
                    if rms < silenceRMSThresh {
                        continue
                    }
                }
                kept.append(sp)
            }
            if !kept.isEmpty { spans = kept }
        }

        // 4) 单调性与重叠修复
        if spans.count > 1 {
            for i in 1..<spans.count {
                if spans[i].startMs < spans[i - 1].endMs {
                    let mid = (spans[i - 1].endMs + spans[i].startMs) / 2
                    spans[i - 1].endMs = max(spans[i - 1].startMs, mid)
                    spans[i].startMs = max(spans[i - 1].endMs, spans[i].startMs)
                    if spans[i].endMs < spans[i].startMs {
                        spans[i].endMs = spans[i].startMs
                    }
                }
            }
        }

        // 5) 零时长碰撞修复（endMs <= startMs）
        let n = spans.count
        for i in 0..<n {
            if spans[i].endMs - spans[i].startMs >= 1 {
                continue
            }
            let prevEnd = i > 0 ? spans[i - 1].endMs : 0
            let nextStart = i + 1 < n ? spans[i + 1].startMs : effectiveCap
            let t = spans[i].startMs
            let target = max(1, minWordDurMs)

            let leftFree = max(0, t - prevEnd)
            let rightFree = max(0, nextStart - t)
            if leftFree + rightFree >= 1 {
                var useLeft = min(leftFree, target / 2)
                let useRight = min(rightFree, target - useLeft)
                if useLeft + useRight < target {
                    useLeft = min(leftFree, target - useRight)
                }
                spans[i].startMs = t - useLeft
                spans[i].endMs = t + useRight
            } else {
                var need = target
                if i + 1 < n {
                    let rDur = spans[i + 1].endMs - spans[i + 1].startMs
                    if rDur > 40 {
                        let borrowR = min(need, Int((Double(rDur) * 0.35).rounded()))
                        if borrowR > 0 {
                            spans[i + 1].startMs += borrowR
                            spans[i].endMs += borrowR
                            need -= borrowR
                        }
                    }
                }
                if need > 0 && i > 0 {
                    let lDur = spans[i - 1].endMs - spans[i - 1].startMs
                    if lDur > 40 {
                        let borrowL = min(need, Int((Double(lDur) * 0.35).rounded()))
                        if borrowL > 0 {
                            spans[i - 1].endMs -= borrowL
                            spans[i].startMs -= borrowL
                        }
                    }
                }
            }
        }

        // 终态全局钳制与严格单调性守卫
        for i in 0..<n {
            spans[i].startMs = max(0, min(effectiveCap, spans[i].startMs))
            spans[i].endMs = max(spans[i].startMs, min(effectiveCap, spans[i].endMs))
            if i > 0 && spans[i].startMs < spans[i - 1].endMs {
                spans[i].startMs = spans[i - 1].endMs
                spans[i].endMs = max(spans[i].startMs, spans[i].endMs)
            }
        }
        return spans
    }

    // MARK: - 5. 中英文标点切句 & 归一化字符游标回映

    /// 按中英文句末标点切句，保留连续标点（`?!`、`...`）、小数点（`3.14`）及常见英文缩写（`Dr.`、`U.S.`）。
    public static func splitSentencesZhEn(_ text: String) -> [String] {
        let chars = Array(text)
        let n = chars.count
        guard n > 0 else { return [] }

        var parts: [String] = []
        var buf: [Character] = []

        for i in 0..<n {
            let ch = chars[i]
            buf.append(ch)
            if terminalPunct.contains(ch) {
                if i + 1 < n && terminalPunct.contains(chars[i + 1]) {
                    continue
                }
                let seg = String(buf).trimmingCharacters(in: .whitespacesAndNewlines)
                if !seg.isEmpty { parts.append(seg) }
                buf.removeAll(keepingCapacity: true)
            } else if ch == "." {
                let prevDigit = i > 0 && chars[i - 1].isNumber
                let nextDigit = i + 1 < n && chars[i + 1].isNumber
                if prevDigit && nextDigit { continue }
                let atEndOrSpace = (i == n - 1) || chars[i + 1].isWhitespace || chars[i + 1] == "\"" || chars[i + 1] == "”" || chars[i + 1] == ")"
                guard atEndOrSpace else { continue }
                let currentText = String(buf).trimmingCharacters(in: .whitespacesAndNewlines)
                let lastWord = (currentText.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: ".\"”’()"))
                    .lowercased()
                let isInitial = lastWord.count == 1 && (lastWord.first?.isLetter == true)
                if abbrevWords.contains(lastWord) || isInitial { continue }
                if !currentText.isEmpty { parts.append(currentText) }
                buf.removeAll(keepingCapacity: true)
            }
        }
        let tail = String(buf).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { parts.append(tail) }
        return parts
    }

    /// 通过归一化字符游标将带标点句子精确回映至去标点词元列表；块尾未消费 token 自动挂到末句防丢声。
    public static func mapSentencesToTokens(
        sentences: [String],
        tokens: [NativeWordToken]
    ) -> [(text: String, tokens: [NativeWordToken])] {
        guard !sentences.isEmpty, !tokens.isEmpty else { return [] }
        let tokenNorms = tokens.map { Array(normalizeForMatch($0.text)) }
        var tokIdx = 0
        var charInTok = 0
        var mapped: [(text: String, tokens: [NativeWordToken])] = []

        for sent in sentences {
            let target = Array(normalizeForMatch(sent))
            guard !target.isEmpty else { continue }
            var sentTokens: [NativeWordToken] = []
            var consumed = 0

            while tokIdx < tokens.count && consumed < target.count {
                let tn = tokenNorms[tokIdx]
                if tn.isEmpty {
                    tokIdx += 1
                    charInTok = 0
                    continue
                }
                let remTok = tn.count - charInTok
                let remTgt = target.count - consumed
                if charInTok == 0 {
                    sentTokens.append(tokens[tokIdx])
                }
                let take = min(remTok, remTgt)
                consumed += take
                charInTok += take
                if charInTok >= tn.count {
                    tokIdx += 1
                    charInTok = 0
                }
            }
            if !sentTokens.isEmpty {
                mapped.append((sent, sentTokens))
            }
        }

        if !mapped.isEmpty && tokIdx < tokens.count {
            mapped[mapped.count - 1].tokens.append(contentsOf: tokens[tokIdx...])
        }
        return mapped
    }

    // MARK: - 6. 合法静音区间能量谷 + 过零点微吸附 & 间隙约束非对称裁剪

    /// 在指定采样范围 `[minIdx, maxIdx]` 内吸附到最接近 `centerIdx` 的波形过零点（signbit 翻转点）。
    public static func snapSampleToZeroCrossing(
        samples: [Float],
        centerIdx: Int,
        minIdx: Int,
        maxIdx: Int
    ) -> Int {
        guard samples.count >= 2 else { return max(0, centerIdx) }
        let lo = max(0, min(samples.count - 2, minIdx))
        let hi = max(lo, min(samples.count - 1, maxIdx))
        guard hi > lo else { return max(0, min(samples.count - 1, centerIdx)) }

        var bestIdx: Int? = nil
        var bestDist = Int.max
        for i in lo..<hi {
            let a = samples[i]
            let b = samples[i + 1]
            if (a <= 0 && b > 0) || (a >= 0 && b < 0) {
                let d = abs(i - centerIdx)
                if d < bestDist {
                    bestDist = d
                    bestIdx = i
                }
            }
        }
        return bestIdx ?? max(lo, min(hi, centerIdx))
    }

    /// 在合法静音区间 `[minMs, maxMs]` 内按 10ms 窗 / 2ms 步长寻找最低 RMS 能量谷（偏爱靠近 `targetMs`），
    /// 并在谷底 ±(winMs/2) 内微吸附到最近波形过零点。
    public static func snapToEnergyValleyAndZeroCrossing(
        samples: [Float],
        sampleRate: Int = 16_000,
        windowStartMs: Int = 0,
        targetMs: Int,
        minMs: Int,
        maxMs: Int,
        winMs: Double = 10.0,
        hopMs: Double = 2.0
    ) -> Int {
        let loMs = min(minMs, maxMs)
        let hiMs = max(minMs, maxMs)
        let clampedTarget = max(loMs, min(hiMs, targetMs))
        guard hiMs > loMs + 1, !samples.isEmpty else {
            return clampedTarget
        }

        let sr = max(8_000, sampleRate)
        let iMin = max(0, min(samples.count - 1, Int((Double(loMs - windowStartMs) * Double(sr) / 1000.0).rounded())))
        let iMax = max(iMin, min(samples.count, Int((Double(hiMs - windowStartMs) * Double(sr) / 1000.0).rounded())))
        let targetSample = max(iMin, min(iMax, Int((Double(clampedTarget - windowStartMs) * Double(sr) / 1000.0).rounded())))
        let win = max(16, Int((winMs * Double(sr) / 1000.0).rounded()))
        let hop = max(8, Int((hopMs * Double(sr) / 1000.0).rounded()))

        if iMax - iMin <= win {
            let zc = snapSampleToZeroCrossing(samples: samples, centerIdx: targetSample, minIdx: iMin, maxIdx: max(iMin, iMax - 1))
            let zcMs = windowStartMs + Int((Double(zc) * 1000.0 / Double(sr)).rounded())
            return max(loMs, min(hiMs, zcMs))
        }

        var energies: [Double] = []
        var centers: [Int] = []
        let invWin = 1.0 / Double(win)
        var p = iMin
        while p <= iMax - win {
            var sumSq = 0.0
            for k in 0..<win {
                let v = Double(samples[p + k])
                sumSq += v * v
            }
            energies.append(sqrt(sumSq * invWin))
            centers.append(p + win / 2)
            p += hop
        }
        guard !energies.isEmpty else { return clampedTarget }

        let minE = energies.min() ?? 0.0
        let thresh = max(minE * 1.5, minE + 1e-4)
        var bestSample = centers[0]
        var bestDist = Int.max
        for (e, c) in zip(energies, centers) where e <= thresh {
            let d = abs(c - targetSample)
            if d < bestDist {
                bestDist = d
                bestSample = c
            }
        }

        let halfWin = win / 2
        let zcL = max(iMin, bestSample - halfWin)
        let zcR = min(max(iMin, iMax - 1), bestSample + halfWin)
        let finalSample = snapSampleToZeroCrossing(samples: samples, centerIdx: bestSample, minIdx: zcL, maxIdx: zcR)
        let finalMs = windowStartMs + Int((Double(finalSample) * 1000.0 / Double(sr)).rounded())
        return max(loMs, min(hiMs, finalMs))
    }

    /// 间隙约束非对称裁剪：
    /// 合法搜索窗口严格限制在相邻句间隙的中点以内（`[rs - 0.5*gapPrev, rs]` 与 `[re, re + 0.5*gapNext]`），
    /// 数学上彻底杜绝句尾偷取下一句开头 1–2 个词。
    public static func buildAsymmetricClips(
        mapped: [(text: String, tokens: [NativeWordToken])],
        audioDurMs: Int,
        samples: [Float]? = nil,
        sampleRate: Int = 16_000,
        maxPadBeforeMs: Int = 80,
        maxPadAfterMs: Int = 100
    ) -> [AsymmetricSentenceClip] {
        guard !mapped.isEmpty else { return [] }

        // 先做一次全局句间边界单调性守卫
        var safeMapped = mapped
        if safeMapped.count > 1 {
            for i in 1..<safeMapped.count {
                guard !safeMapped[i - 1].tokens.isEmpty, !safeMapped[i].tokens.isEmpty else { continue }
                let prevLastIdx = safeMapped[i - 1].tokens.count - 1
                if safeMapped[i].tokens[0].startMs < safeMapped[i - 1].tokens[prevLastIdx].endMs {
                    let mid = (safeMapped[i - 1].tokens[prevLastIdx].endMs + safeMapped[i].tokens[0].startMs) / 2
                    safeMapped[i - 1].tokens[prevLastIdx].endMs = max(safeMapped[i - 1].tokens[prevLastIdx].startMs, mid)
                    safeMapped[i].tokens[0].startMs = max(safeMapped[i - 1].tokens[prevLastIdx].endMs, safeMapped[i].tokens[0].startMs)
                    if safeMapped[i].tokens[0].endMs < safeMapped[i].tokens[0].startMs {
                        safeMapped[i].tokens[0].endMs = safeMapped[i].tokens[0].startMs
                    }
                }
            }
        }

        let effectiveDur = max(
            audioDurMs,
            safeMapped.compactMap { $0.tokens.last?.endMs }.max() ?? 0
        )
        let hasWav = (samples?.isEmpty == false)

        var clips: [AsymmetricSentenceClip] = []
        clips.reserveCapacity(safeMapped.count)
        for i in 0..<safeMapped.count {
            let (stext, toks) = safeMapped[i]
            guard let first = toks.first, let last = toks.last else { continue }
            let rs = first.startMs
            let re = max(rs, last.endMs)
            let prevEnd = i > 0 ? (safeMapped[i - 1].tokens.last?.endMs ?? 0) : 0
            let nextStart = (i + 1 < safeMapped.count) ? (safeMapped[i + 1].tokens.first?.startMs ?? effectiveDur) : effectiveDur

            let gapPrev = max(0, rs - prevEnd)
            let gapNext = max(0, nextStart - re)
            let halfPrev = gapPrev / 2
            let halfNext = gapNext / 2
            let allowBefore = min(maxPadBeforeMs, halfPrev)
            let allowAfter = min(maxPadAfterMs, halfNext)

            let cs: Int
            let ce: Int
            if hasWav, let wav = samples {
                // 严格将波谷/过零点搜索窗口限定在 [rs - allowBefore, rs] 与 [re, re + allowAfter]（最多 80ms / 100ms），
                // 严禁使用 halfPrev / halfNext（电影片头或长间奏间隙可达数十秒，会导致切点被远端纯静音拉走 15~20 秒）！
                cs = snapToEnergyValleyAndZeroCrossing(
                    samples: wav, sampleRate: sampleRate, windowStartMs: 0,
                    targetMs: rs - allowBefore, minMs: rs - allowBefore, maxMs: rs
                )
                ce = snapToEnergyValleyAndZeroCrossing(
                    samples: wav, sampleRate: sampleRate, windowStartMs: 0,
                    targetMs: re + allowAfter, minMs: re, maxMs: re + allowAfter
                )
            } else {
                cs = max(0, rs - allowBefore)
                ce = min(effectiveDur, re + allowAfter)
            }

            clips.append(AsymmetricSentenceClip(
                idx: clips.count,
                text: stext,
                rawStartMs: rs,
                rawEndMs: re,
                cutStartMs: cs,
                cutEndMs: max(cs + 1, ce),
                gapPrevMs: gapPrev,
                gapNextMs: gapNext,
                tokens: toks
            ))
        }
        return clips
    }

    // MARK: - 7. 孤立过短片段智能合并

    /// 合并孤立过短片段（如 `"Yeah."` / `"好。"`，默认 `< 600 ms`）到更近的相邻句，
    /// 仅当 `gap <= 350 ms` 且合并后总长 `<= 12,000 ms`，保持真实长停顿后的短句独立。
    public static func mergeShortSentenceClips(
        clips: [AsymmetricSentenceClip],
        minDurMs: Int = 600,
        maxMergeGapMs: Int = 350,
        maxMergedDurMs: Int = 12_000
    ) -> [AsymmetricSentenceClip] {
        guard clips.count > 1 else { return clips }
        var out = clips
        var changed = true

        func joinTexts(_ left: String, _ right: String) -> String {
            let l = left.trimmingCharacters(in: .whitespacesAndNewlines)
            let r = right.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !l.isEmpty else { return r }
            guard !r.isEmpty else { return l }
            let lastIsCJK = l.unicodeScalars.last.map { (0x3000...0x9FFF).contains($0.value) } ?? false
            let firstIsCJK = r.unicodeScalars.first.map { (0x3000...0x9FFF).contains($0.value) } ?? false
            return (lastIsCJK || firstIsCJK) ? (l + r) : (l + " " + r)
        }

        while changed && out.count > 1 {
            changed = false
            for i in 0..<out.count {
                let c = out[i]
                if c.rawDurationMs >= minDurMs { continue }
                let gapL = i > 0 ? (c.rawStartMs - out[i - 1].rawEndMs) : Int.max
                let gapR = i + 1 < out.count ? (out[i + 1].rawStartMs - c.rawEndMs) : Int.max
                let canL = i > 0 && gapL <= maxMergeGapMs && (c.rawEndMs - out[i - 1].rawStartMs) <= maxMergedDurMs
                let canR = i + 1 < out.count && gapR <= maxMergeGapMs && (out[i + 1].rawEndMs - c.rawStartMs) <= maxMergedDurMs

                if canL && (!canR || gapL <= gapR) {
                    let prev = out[i - 1]
                    out[i - 1] = AsymmetricSentenceClip(
                        idx: prev.idx,
                        text: joinTexts(prev.text, c.text),
                        rawStartMs: prev.rawStartMs,
                        rawEndMs: c.rawEndMs,
                        cutStartMs: prev.cutStartMs,
                        cutEndMs: c.cutEndMs,
                        gapPrevMs: prev.gapPrevMs,
                        gapNextMs: c.gapNextMs,
                        tokens: prev.tokens + c.tokens
                    )
                    out.remove(at: i)
                    changed = true
                    break
                } else if canR {
                    let nxt = out[i + 1]
                    out[i + 1] = AsymmetricSentenceClip(
                        idx: c.idx,
                        text: joinTexts(c.text, nxt.text),
                        rawStartMs: c.rawStartMs,
                        rawEndMs: nxt.rawEndMs,
                        cutStartMs: c.cutStartMs,
                        cutEndMs: nxt.cutEndMs,
                        gapPrevMs: c.gapPrevMs,
                        gapNextMs: nxt.gapNextMs,
                        tokens: c.tokens + nxt.tokens
                    )
                    out.remove(at: i)
                    changed = true
                    break
                }
            }
        }
        for i in 0..<out.count { out[i].idx = i }
        return out
    }

    // MARK: - 8. 2.000 s 合成音画同步校准夹具辅助

    /// 生成合成同步校准波形：默认 4.0s @16kHz，前 2.000s 静音，[2.000s, 2.050s) 1kHz 嘟声，其余静音。
    public static func makeSyntheticSyncFixtureSamples(
        totalDurationMs: Int = 4_000,
        beepStartMs: Int = 2_000,
        beepDurMs: Int = 50,
        sampleRate: Int = 16_000,
        amplitude: Float = 0.5
    ) -> [Float] {
        let totalN = max(1, totalDurationMs * sampleRate / 1000)
        var out = [Float](repeating: 0, count: totalN)
        let i0 = max(0, min(totalN, beepStartMs * sampleRate / 1000))
        let i1 = max(i0, min(totalN, (beepStartMs + beepDurMs) * sampleRate / 1000))
        for i in i0..<i1 {
            let t = Double(i - i0) / Double(sampleRate)
            out[i] = amplitude * Float(sin(2.0 * Double.pi * 1000.0 * t))
        }
        return out
    }

    /// 测量校准切片中 1kHz 嘟声的实际起音时间（毫秒，理想为 0 ms）。
    public static func measureBeepOnsetMs(
        samples: [Float],
        sampleRate: Int = 16_000,
        amplitudeThreshold: Float = 0.05
    ) -> Double? {
        guard !samples.isEmpty, sampleRate > 0 else { return nil }
        for (i, s) in samples.enumerated() where abs(s) > amplitudeThreshold {
            return Double(i) * 1000.0 / Double(sampleRate)
        }
        return nil
    }
}
