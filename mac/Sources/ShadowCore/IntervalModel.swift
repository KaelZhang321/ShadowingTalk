import Foundation

/// 统一区间时间模型（对齐参考 shadowing-english `player_mock_state.dart` 的区间设计思想）：
/// - 区间本质是连续毫秒半开区间 [startMs, endMs)（B 点排他，包含句间真实停顿间隙）；
/// - 句子索引区间与毫秒区间双向推导：时间覆盖用重叠判定 `end > start && s.start < end`，句选映射用首句起点到末句终点；
/// - 字幕偏移 subtitleDelayMs 采用参考语义：`videoTime = subtitleTime + delay`（字幕相对音频延后/提前整体平移）；
/// - 跳转/拖动到循环区间外时 `leaveLoopIfOutside` 自动解除循环，避免用户被强制拉回 AB 区间。
public enum IntervalModel {
    public static let minGapMs = 200
    public static let maxSubtitleDelayMs = 3000

    /// 未解码本地 PCM 时的紧凑回退区间（严禁固定大尾垫，绝不越过下一句起点；有末词时间戳时按末词估算结束收紧）
    public static func tightSentenceRange(for s: Sentence, delayMs: Int = 0, nextStartMs: Int? = nil) -> (startMs: Int, endMs: Int) {
        let a = max(0, s.startMs + delayMs)
        let b = max(a + 200, s.endMs + delayMs)
        let start = max(0, a - 15)
        var end = b + 15
        if let lw = s.words.last {
            let letters = lw.w.lowercased().filter { $0.isLetter }.count
            if letters > 0 {
                let estDur = max(150, min(460, letters * 62 + 70))
                let wordEndCap = a + lw.t + estDur + 110
                end = min(end, max(start + 220, wordEndCap))
            }
        }
        if let na = nextStartMs, na > a + 300 {
            end = min(end, na - 25)
        }
        end = max(end, start + 240)
        return (start, end)
    }

    public static func clampSubtitleDelay(_ ms: Int) -> Int {
        let clamped = max(-maxSubtitleDelayMs, min(maxSubtitleDelayMs, ms))
        return (clamped / 100) * 100
    }

    /// 字幕对应在音频时间轴上的实际起止（与参考 videoStartMsForLine / videoEndMsForLine 一致）
    public static func audioRange(for s: Sentence, delayMs: Int = 0) -> (startMs: Int, endMs: Int) {
        (s.startMs + delayMs, s.endMs + delayMs)
    }

    /// 由连续毫秒区间推导覆盖到的句子下标闭区间（重叠判定，自动包含字幕间隙里的句子）
    public static func loopLineRange(sentences: [Sentence], startMs: Int?, endMs: Int?, delayMs: Int = 0) -> (first: Int, last: Int)? {
        guard let a = startMs, let b = endMs, b > a else { return nil }
        var first: Int? = nil
        var last: Int? = nil
        for (i, s) in sentences.enumerated() {
            if s.endMs + delayMs > a && s.startMs + delayMs < b {
                if first == nil { first = i }
                last = i
            }
        }
        guard let f = first, let l = last else { return nil }
        return (f, l)
    }

    /// 优先使用句选锚定索引（保证拖动微调后起点/终点标签稳定），否则由时间重叠推导
    public static func effectiveLoopLineRange(sentences: [Sentence], startMs: Int?, endMs: Int?,
                                               explicitFirst: Int? = nil, explicitLast: Int? = nil,
                                               delayMs: Int = 0) -> (first: Int, last: Int)? {
        if let f = explicitFirst, let l = explicitLast,
           f >= 0, l >= f, l < sentences.count,
           let a = startMs, let b = endMs, b > a {
            return (f, l)
        }
        return loopLineRange(sentences: sentences, startMs: startMs, endMs: endMs, delayMs: delayMs)
    }

    /// 参考 subtitle_list 的四态区间标签：单句 A—B / 首句 A · 循环起点 / 末句 B · 循环终点 / 中间 循环区间
    public static func loopLabel(forIndex idx: Int, sentences: [Sentence], startMs: Int?, endMs: Int?,
                                 explicitFirst: Int? = nil, explicitLast: Int? = nil, delayMs: Int = 0) -> String? {
        guard let range = effectiveLoopLineRange(sentences: sentences, startMs: startMs, endMs: endMs,
                                                 explicitFirst: explicitFirst, explicitLast: explicitLast,
                                                 delayMs: delayMs),
              idx >= range.first, idx <= range.last else { return nil }
        if range.first == range.last { return idx == range.first ? "A—B · 循环区间" : nil }
        if idx == range.first { return "A · 循环起点" }
        if idx == range.last { return "B · 循环终点" }
        return "循环区间"
    }

    /// 点击句子集合（顺序无关）映射为连续区间 [首句起点, 末句终点)，自然保留中间句与句间停顿
    public static func rangeForLines(sentences: [Sentence], first: Int, last: Int, delayMs: Int = 0) -> (startMs: Int, endMs: Int)? {
        guard !sentences.isEmpty else { return nil }
        let lo = max(0, min(sentences.count - 1, min(first, last)))
        let hi = max(0, min(sentences.count - 1, max(first, last)))
        let start = sentences[lo].startMs + delayMs
        let end = sentences[hi].endMs + delayMs
        guard end > start else { return nil }
        return (start, end)
    }

    /// 选句模式两步点击状态机：第一次点定锚点，第二次点定另一端（自动 min/max），完成后下一次点击开启新区间
    public static func selectionStep(anchor: Int?, first: Int?, last: Int?, tap idx: Int) -> (anchor: Int?, first: Int, last: Int) {
        guard let anchor else { return (idx, idx, idx) }
        return (nil, min(anchor, idx), max(anchor, idx))
    }

    /// 参考 leaveLoopIfOutside：目标时间落在 [start, end) 外才退出循环
    public static func shouldExitLoopOnSeek(targetMs: Int, startMs: Int?, endMs: Int?) -> Bool {
        guard let s = startMs, let e = endMs, e > s else { return false }
        return targetMs < s || targetMs >= e
    }

    /// 参考 selectLine / leaveLoopIfOutside：点选句子时若该句与 AB 区间无交集则解除循环；有交集则保留循环
    public static func shouldKeepLoopOnJump(sentence: Sentence, startMs: Int?, endMs: Int?, delayMs: Int = 0) -> Bool {
        guard let a = startMs, let b = endMs, b > a else { return false }
        return sentence.endMs + delayMs > a && sentence.startMs + delayMs < b
    }

    /// 拖动 A/B 手柄时的边界调整（保证最小长度 minGap，不交换手柄归属）
    public static func adjustedRange(movingA: Bool, newValue: Int, currentA: Int, currentB: Int,
                                     minMs: Int, maxMs: Int, minGap: Int = minGapMs) -> (startMs: Int, endMs: Int) {
        let loBound = max(0, minMs)
        let hiBound = max(loBound + minGap, maxMs)
        if movingA {
            let a = max(loBound, min(newValue, currentB - minGap))
            return (a, currentB)
        } else {
            let b = min(hiBound, max(newValue, currentA + minGap))
            return (currentA, b)
        }
    }

    /// 参考 previewLoopRange：B 为排他终点，拖 B 预览最后一瞬（end-1），拖 A 预览起点
    public static func previewTargetMs(startMs: Int, endMs: Int, movedStart: Bool) -> Int {
        movedStart ? startMs : max(startMs, endMs - 1)
    }

    /// 当前句在字幕偏移后的播放区间（带 lead/tail 保护，且限制不小于最小长度）
    public static func paddedRange(for s: Sentence, leadMs: Int, tailMs: Int, delayMs: Int = 0) -> (startMs: Int, endMs: Int) {
        let s0 = max(0, s.startMs + delayMs - leadMs)
        let e0 = max(s0 + 200, s.endMs + delayMs + tailMs)
        return (s0, e0)
    }

    /// 参考 _displayEndMsFor 的最小可读时长：900 + 词数*360，夹在 1400…5200ms，且不越过下一句起点
    public static func minimumReadableDurationMs(wordCount: Int) -> Int {
        min(5200, max(1400, 900 + max(1, wordCount) * 360))
    }
}
