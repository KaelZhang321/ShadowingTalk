import Foundation

/// 学习模式与跨模式切换纯策略（集中收口，供 SwiftUI 会话层与 XCTest 共用，避免散落 if-else 规则漂移）。
public enum ModePolicy {

    /// 从当前会话切换到另一小节时应使用的会话模式。
    /// - 无逐句字幕的区间泛听小节固定为 `.freeListen`；
    /// - 若当前会话本身处于 `.freeListen`（例如用户刚点过「区间精听」，或从区间小节切回普通小节），
    ///   绝不能把 `.freeListen` 继续带进带字幕小节，而应回到全局唯一学习轨道 `globalTrack`；
    /// - 若当前会话已经处于明确的训练模式（`.sevenStep` / `.ls100`，例如显式指定模式的练习会话），保持一致。
    public static func targetSectionMode(targetIsEmpty: Bool,
                                         sessionMode: PracticeMode,
                                         globalTrack: LearningTrack) -> PracticeMode {
        if targetIsEmpty { return .freeListen }
        if sessionMode == .freeListen { return globalTrack.practiceMode }
        return sessionMode
    }

    /// 新建会话时恢复到的合法七步步骤：普通七步夹紧 0...6；快练 3 步对齐到最接近的快练步骤索引对应步。
    public static func validResumeStep(_ raw: Int, quick: Bool) -> Int {
        if quick {
            let clamped = min(6, max(0, raw))
            return Steps.QUICK_STEPS.min(by: { abs($0 - clamped) < abs($1 - clamped) }) ?? 0
        }
        return min(6, max(0, raw))
    }

    /// 100LS 整节听读阶段（第1遍盲听、第2遍中文字幕、第5步盲跟百遍）保护原书理论，不允许单句/AB 自由循环工具抢占整节流程；
    /// 第3步英文字幕精学与第4步片段循环本身基于单句，允许单句循环与 AB 区间工具。
    public static func ls100AllowsLoopTools(_ stage: LS100Stage) -> Bool {
        switch stage {
        case .enSubtitle, .segmentDrill: return true
        case .blindPass, .zhSubtitle, .blindHundred: return false
        }
    }

    /// 100LS 第2遍中文字幕阶段：本节字幕未全部就绪且用户未显式允许提前播放时，挂起播放等待字幕。
    public static func shouldHoldForZhSubtitles(sessionMode: PracticeMode, lsStage: LS100Stage,
                                                zhReadyCount: Int, zhTotalCount: Int, allowEarly: Bool) -> Bool {
        guard sessionMode == .ls100, lsStage == .zhSubtitle, !allowEarly else { return false }
        guard zhTotalCount > 0 else { return false }
        return zhReadyCount < zhTotalCount
    }

    /// 原视频画面闸门：原视频仍在准备/首帧未上屏且用户未显式选择「不等画面先听声音」时，挂起声音等待画面。
    /// 画面加载失败会回退为纯音频模式（videoExpected=false），不阻塞正常跟读。
    public static func shouldHoldForOriginalVideo(videoExpected: Bool, videoReady: Bool, allowEarly: Bool) -> Bool {
        videoExpected && !videoReady && !allowEarly
    }

    /// 舞台底部控制条中央白圆钮图标：播放中显示暂停、暂停或未播显示播放（不再用重听箭头）。
    public static func transportCenterIcon(isPlaying: Bool) -> String {
        isPlaying ? "pause.fill" : "play.fill"
    }

    /// 100LS 阶段切换或句切换后的字幕模式：
    /// - 第1遍盲听、第5步盲跟：一律收回隐藏（临时亮英文核对只对当前这一次生效，切句/切阶段绝不把英文带过去）；
    /// - 第2遍中文字幕：只开中文；
    /// - 第3步/第4步：保留当前英文/词下释义，仅在隐藏或中文残留时切回英文。
    public static func ls100Subtitle(afterStageOrSentenceChangeIn stage: LS100Stage,
                                     current: SubtitleDisplayMode) -> SubtitleDisplayMode {
        switch stage {
        case .blindPass, .blindHundred: return .hidden
        case .zhSubtitle: return .chinese
        case .enSubtitle, .segmentDrill:
            return (current == .hidden || current == .chinese) ? .english : current
        }
    }

    /// 学习页自动流程（点击播放、切句、切步骤/阶段、录音结束）决定字幕模式时的护栏：
    /// 只要用户在本页手动改动过字幕设置（`userCustomized == true`），一律保持用户当前选择，绝不自动重置。
    public static func resolveAutomaticSubtitleMode(
        suggested: SubtitleDisplayMode,
        current: SubtitleDisplayMode,
        userCustomized: Bool
    ) -> SubtitleDisplayMode {
        userCustomized ? current : suggested
    }

    /// 学习页自动切阶段/切模式时是否保留单句循环开关：
    /// 若用户手动开启了单句循环且目标阶段允许单句循环工具，则保持开启不自动关闭。
    public static func resolveAutomaticSingleLoop(
        currentLoop: Bool,
        userCustomized: Bool,
        stageAllowsLoop: Bool
    ) -> Bool {
        (userCustomized && stageAllowsLoop) ? currentLoop : false
    }

    /// 键盘 `,` / `.` 快进快退仅在自由精听或已开启 AB 循环时有意义（七步用 R 重听、←/→ 切句，避免跨句跳出步骤机区间）。
    public static func fineSeekAllowed(mode: PracticeMode, abLoopOn: Bool) -> Bool {
        mode == .freeListen || abLoopOn
    }

    /// 顶栏徽章文案：区间自由精听工具如实标注自身模式，不再顶着全局「100LS」或「七步」徽章误导用户。
    public static func topBarBadgeTitle(sessionMode: PracticeMode, globalTrack: LearningTrack) -> String {
        switch sessionMode {
        case .freeListen: return "区间自由精听"
        case .ls100: return "100LS 听说训练"
        case .sevenStep: return globalTrack == .sevenStep ? globalTrack.fullTitle : "七步影子跟读"
        }
    }

    /// 区间泛听（无逐句字幕）主按钮文案：不能出现「本句」字样。
    public static func intervalPrimaryTitle(playerPlaying: Bool, paused: Bool, streamFailed: Bool) -> String {
        if streamFailed { return "重试音频" }
        if playerPlaying { return "暂停区间" }
        return paused ? "继续区间" : "播放本区间"
    }

    /// 「继续上次学习」定位目标小节：优先按 `isRest` 决定先查区间小节还是正课字幕小节，找不到再回退另一组。
    public static func findLastSection(in sections: [CourseSection],
                                       restSections: [CourseSection],
                                       last: LastSession) -> CourseSection? {
        if last.isRest {
            return restSections.first(where: { $0.n == last.sec })
                ?? sections.first(where: { $0.n == last.sec })
        }
        return sections.first(where: { $0.n == last.sec })
            ?? restSections.first(where: { $0.n == last.sec })
    }

    /// 按主播放器绝对音频时钟（毫秒）匹配当前正在发声的字幕句下标（二分查找，O(log n)）。
    /// - `t = absMs - delayMs`：补偿用户设置的「字幕偏移」（音频时间轴与字幕时间轴对齐关系与卡片一致）；
    /// - 片头未第一句前落到第 1 句；句间停顿保持上一句，距下一句起点 <= 80ms 时提前切到下一句；超出末句仍停末句。
    public static func sentenceIndex(atAbsMs absMs: Double, delayMs: Int, sentenceStartsMs: [Int]) -> Int? {
        guard !sentenceStartsMs.isEmpty, absMs.isFinite else { return nil }
        let target = Int(absMs.rounded()) - delayMs + 80
        var lo = 0, hi = sentenceStartsMs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sentenceStartsMs[mid] <= target { lo = mid + 1 } else { hi = mid }
        }
        return max(0, min(sentenceStartsMs.count - 1, lo - 1))
    }

    public static func sentenceIndex(atAbsMs absMs: Double, delayMs: Int, sentences: [Sentence]) -> Int? {
        sentenceIndex(atAbsMs: absMs, delayMs: delayMs, sentenceStartsMs: sentences.map(\.startMs))
    }
}
