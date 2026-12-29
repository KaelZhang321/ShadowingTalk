import Foundation

// MARK: - 字幕多词选择状态机（纯逻辑，可单测）
//
// 规则：
// - 普通点击单词：不进入多选（返回 false），交给上层打开单词词卡 → 单词进生词本。
// - 开启「选短语」模式或按住 Shift 点击：
//   · 第一次点击记录起点锚点与 lastClicked；
//   · 第二次点击把起点到终点之间的连续单词全部选中（闭区间）；
//   · 再点击新词则开启一个新的起点；点击唯一已选词取消选择。
// - 普通点击后紧接着 Shift+点击另一个词，也能从上次点击的词开始框出连续范围。
// - 少于 2 个单词不允许作为短语保存（1 个词属于生词范畴）。

public struct PhraseSelectionState: Equatable {
    public private(set) var indices: Set<Int> = []
    public private(set) var sentenceIndex: Int? = nil
    public var modeEnabled: Bool = false
    private var anchor: Int? = nil
    private var lastClicked: Int? = nil

    public init() {}

    public var count: Int { indices.count }
    public var isEmpty: Bool { indices.isEmpty }
    public var sorted: [Int] { indices.sorted() }
    public var canSavePhrase: Bool { indices.count >= 2 }

    /// - Returns: true 表示本次点击已被多选逻辑消费；false 表示普通单词点击（应打开词卡）
    @discardableResult
    public mutating func handleTap(sentenceIdx: Int, wordIdx: Int, shift: Bool = false) -> Bool {
        if sentenceIndex != sentenceIdx {
            clearSelection()
            sentenceIndex = sentenceIdx
        }
        if !modeEnabled && !shift {
            lastClicked = wordIdx
            return false
        }
        // 再次点击唯一选中的词 → 取消选择
        if indices.count == 1, indices.contains(wordIdx), !shift {
            clearSelection()
            sentenceIndex = sentenceIdx
            return true
        }

        let start: Int
        if let a = anchor {
            start = a
        } else if indices.isEmpty {
            anchor = wordIdx; indices = [wordIdx]; lastClicked = wordIdx
            return true
        } else if shift, let lc = lastClicked {
            start = lc
        } else if shift, let f = indices.sorted().first {
            start = f
        } else {
            // 已有范围时非 Shift 再点 → 从当前词开启新的范围
            anchor = wordIdx; indices = [wordIdx]; lastClicked = wordIdx
            return true
        }
        let lo = min(start, wordIdx), hi = max(start, wordIdx)
        indices = Set(lo...hi)
        if !shift { anchor = nil } // 非 Shift 范围完成后释放锚点，下次点击重新开选
        lastClicked = wordIdx
        return true
    }

    public mutating func toggleMode() {
        modeEnabled.toggle()
        clearSelection()
    }

    public mutating func clearSelection() {
        indices = []
        anchor = nil
        lastClicked = nil
    }

    public mutating func resetAll() {
        modeEnabled = false
        clearSelection()
        sentenceIndex = nil
    }

    /// 选中词在句中对应的原始文本与首尾时间戳（用于区间试听）
    public func phraseText(words: [WordItem]) -> String {
        sorted.compactMap { $0 >= 0 && $0 < words.count ? words[$0].w : nil }.joined(separator: " ")
    }

    public func timeRangeMs(words: [WordItem], sentenceStartMs: Int) -> (startMs: Int, endMs: Int)? {
        guard let lo = sorted.first, let hi = sorted.last,
              lo >= 0, hi < words.count else { return nil }
        let startMs = sentenceStartMs + max(0, words[lo].t)
        let last = words[hi]
        // 末尾词没有时长字段时用下一个词起点估算，兜底 +450ms
        let dur: Int = hi + 1 < words.count ? max(200, words[hi + 1].t - last.t) : 450
        let endMs = sentenceStartMs + last.t + dur + 120
        return (startMs, max(startMs + 200, endMs))
    }
}
