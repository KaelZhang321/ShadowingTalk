import Foundation

/// 单句列表按钮展示规格（纯逻辑，供 SwiftUI 渲染与单元测试共用）。
public struct QueueButtonSpec: Equatable, Sendable {
    public var icon: String
    public var label: String
    /// 语义色："green" / "red" / "blue" / "amber" / "gray"
    public var tone: String
    public var filled: Bool
    public var showSpinner: Bool

    public init(icon: String, label: String, tone: String, filled: Bool, showSpinner: Bool = false) {
        self.icon = icon
        self.label = label
        self.tone = tone
        self.filled = filled
        self.showSpinner = showSpinner
    }
}

public enum SentenceQueueFeedback {
    /// 行播放按钮：保证「正在准备」「正在播放（可暂停）」「跟读窗口（可重听）」「已暂停（可继续）」「未播放」五态可区分。
    public static func playButton(isCurrent: Bool,
                                  playerPlaying: Bool,
                                  preparing: Bool,
                                  paused: Bool,
                                  inSpeakWindow: Bool,
                                  isRangeFollow: Bool = false) -> QueueButtonSpec {
        if isCurrent && preparing {
            return QueueButtonSpec(icon: "", label: "正在准备音频…", tone: "amber", filled: false, showSpinner: true)
        }
        if isCurrent && inSpeakWindow {
            return QueueButtonSpec(icon: "speaker.wave.2.fill", label: "重听本句", tone: "blue", filled: false)
        }
        if isCurrent && playerPlaying {
            return QueueButtonSpec(icon: "pause.fill", label: isRangeFollow ? "暂停跟播" : "暂停本句", tone: "green", filled: true)
        }
        if isCurrent && paused {
            return QueueButtonSpec(icon: "play.fill", label: "重播本句", tone: "green", filled: false)
        }
        return QueueButtonSpec(icon: "play.fill", label: "播放本句", tone: "blue", filled: false)
    }

    /// 行录音按钮：录音中明确变为实心红色「结束并评分 + 实时秒数」，准备权限期间给转圈提示。
    public static func recordButton(isThisRowRecording: Bool,
                                    isStarting: Bool,
                                    anyRecording: Bool,
                                    elapsedMs: Int) -> QueueButtonSpec {
        if isThisRowRecording {
            let sec = String(format: "%.1f", Double(max(0, elapsedMs)) / 1000.0)
            return QueueButtonSpec(icon: "stop.fill", label: "结束并评分 \(sec)s", tone: "red", filled: true)
        }
        if isStarting {
            return QueueButtonSpec(icon: "", label: "开启麦克风中…", tone: "amber", filled: false, showSpinner: true)
        }
        if anyRecording {
            return QueueButtonSpec(icon: "mic.fill", label: "换录这句", tone: "gray", filled: false)
        }
        return QueueButtonSpec(icon: "mic.fill", label: "录音评分", tone: "red", filled: false)
    }

    /// 当前句播放进度（0…1），基于绝对音频时间轴位置计算。
    public static func playProgress(currentAbsMs: Double, startMs: Int, durMs: Int) -> Double {
        guard durMs > 0 else { return 0 }
        let p = (currentAbsMs - Double(startMs)) / Double(durMs)
        return min(1, max(0, p))
    }

    /// 实时电平映射为 N 根柱子的归一化高度（0…1），让录音界面直接看到声音起伏。
    public static func levelBars(levels: [Int], count: Int = 16) -> [CGFloat] {
        guard count > 0 else { return [] }
        let tail = Array(levels.suffix(count))
        let padded = Array(repeating: 0, count: max(0, count - tail.count)) + tail
        return padded.map { lv in
            let v = min(100, max(0, lv))
            // 轻量非线性拉伸，低音量说话时也能看到明显起伏
            let boosted = (Double(v) / 100.0).squareRoot()
            return CGFloat(min(1, max(0.12, boosted)))
        }
    }
}
