import XCTest
@testable import ShadowCore

final class ModeSwitchingAuditTests: XCTestCase {

    private func sec(_ n: Int, sentences: [Sentence]) -> CourseSection {
        CourseSection(id: "s\(n)", n: n, startMs: n * 10_000, endMs: n * 10_000 + 5_000,
                      startLabel: "", endLabel: "", durationSec: 5, sentenceCount: sentences.count,
                      wpm: 120, level: "B1", levelBasis: "", difficulty: "", changes: [], sentences: sentences)
    }

    private func sent(_ start: Int) -> Sentence {
        Sentence(text: "Hello world.", startMs: start, endMs: start + 1000, durMs: 1000, words: [], changes: [], chunks: [], zh: "")
    }

    // MARK: - 复现：录音不应篡改当前步骤与字幕开关

    func testBeginRecordingPreservesStepAndRepeatCount() {
        for step in [0, 1, 2, 4] {
            var p = PracticeState(s: 3, step: step)
            p.cc = Steps.CC[step]
            p.repeatCount = 1
            p.beginRecording()
            XCTAssertTrue(p.recording, "录音标志应打开")
            XCTAssertEqual(p.step, step, "从第 \(step + 1) 步录音后不应跳到录音对比第7步")
            XCTAssertEqual(p.cc, Steps.CC[step], "录音不应篡改步骤字幕开关 cc")
            XCTAssertEqual(p.repeatCount, 1, "录音不应清空当前遍数计数")
            p.endRecording()
            XCTAssertEqual(p.step, step, "录音结束出分后仍停留在原步骤")
            XCTAssertFalse(p.recording)
        }
    }

    // MARK: - 跨模式切小节

    func testTargetSectionModeNeverLeaksFreeListenIntoGlobalTrack() {
        // 区间泛听会话（freeListen）切到带字幕普通小节 -> 回到全局轨道
        XCTAssertEqual(ModePolicy.targetSectionMode(targetIsEmpty: false, sessionMode: .freeListen, globalTrack: .ls100), .ls100)
        XCTAssertEqual(ModePolicy.targetSectionMode(targetIsEmpty: false, sessionMode: .freeListen, globalTrack: .sevenStep), .sevenStep)
        // 无字幕区间泛听小节 -> 固定 freeListen
        XCTAssertEqual(ModePolicy.targetSectionMode(targetIsEmpty: true, sessionMode: .ls100, globalTrack: .ls100), .freeListen)
        // 显式训练会话保持一致
        XCTAssertEqual(ModePolicy.targetSectionMode(targetIsEmpty: false, sessionMode: .sevenStep, globalTrack: .ls100), .sevenStep)
        XCTAssertEqual(ModePolicy.targetSectionMode(targetIsEmpty: false, sessionMode: .ls100, globalTrack: .sevenStep), .ls100)
    }

    // MARK: - 恢复上次学习

    func testValidResumeStepClampsAndSnapsToQuickSteps() {
        XCTAssertEqual(ModePolicy.validResumeStep(-5, quick: false), 0)
        XCTAssertEqual(ModePolicy.validResumeStep(9, quick: false), 6)
        XCTAssertEqual(ModePolicy.validResumeStep(4, quick: false), 4)
        XCTAssertEqual(ModePolicy.validResumeStep(0, quick: true), 0)
        XCTAssertEqual(ModePolicy.validResumeStep(3, quick: true), 2)
        XCTAssertEqual(ModePolicy.validResumeStep(5, quick: true), 6)
    }

    func testFindLastSectionRespectsIsRestFlag() {
        let a = sec(1, sentences: [sent(0)])
        let b = sec(2, sentences: [sent(10_000)])
        let r1 = sec(101, sentences: [])
        let r2 = sec(2, sentences: []) // 构造同 n 冲突边界验证优先级
        var last = LastSession(vid: "v", sec: 2, s: 0, step: 4, isRest: true)
        XCTAssertTrue(ModePolicy.findLastSection(in: [a, b], restSections: [r1, r2], last: last)?.sentences.isEmpty == true)
        last.isRest = false
        XCTAssertFalse(ModePolicy.findLastSection(in: [a, b], restSections: [r1, r2], last: last)?.sentences.isEmpty == true)
        // isRest=true 但区间组无该编号时回退到正课
        last.sec = 1; last.isRest = true
        XCTAssertNotNil(ModePolicy.findLastSection(in: [a, b], restSections: [r1], last: last))
    }

    // MARK: - 100LS 阶段字幕纯净与循环工具边界

    func testLS100SubtitleAfterSentenceChangeProtectsBlindStages() {
        XCTAssertEqual(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: .blindPass, current: .english), .hidden)
        XCTAssertEqual(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: .blindPass, current: .gloss), .hidden)
        XCTAssertEqual(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: .blindHundred, current: .gloss), .hidden)
        XCTAssertEqual(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: .zhSubtitle, current: .english), .chinese)
        XCTAssertEqual(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: .enSubtitle, current: .gloss), .gloss)
        XCTAssertEqual(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: .enSubtitle, current: .hidden), .english)
        XCTAssertEqual(ModePolicy.ls100Subtitle(afterStageOrSentenceChangeIn: .segmentDrill, current: .chinese), .english)
    }

    func testLS100LoopToolsOnlyInSentenceStages() {
        XCTAssertFalse(ModePolicy.ls100AllowsLoopTools(.blindPass))
        XCTAssertFalse(ModePolicy.ls100AllowsLoopTools(.zhSubtitle))
        XCTAssertFalse(ModePolicy.ls100AllowsLoopTools(.blindHundred))
        XCTAssertTrue(ModePolicy.ls100AllowsLoopTools(.enSubtitle))
        XCTAssertTrue(ModePolicy.ls100AllowsLoopTools(.segmentDrill))
    }

    // MARK: - 快捷键与顶栏徽章、区间按钮文案

    func testFineSeekAndBadgeAndIntervalTitles() {
        XCTAssertTrue(ModePolicy.fineSeekAllowed(mode: .freeListen, abLoopOn: false))
        XCTAssertTrue(ModePolicy.fineSeekAllowed(mode: .ls100, abLoopOn: true))
        XCTAssertFalse(ModePolicy.fineSeekAllowed(mode: .sevenStep, abLoopOn: false))
        XCTAssertEqual(ModePolicy.topBarBadgeTitle(sessionMode: .freeListen, globalTrack: .ls100), "区间自由精听")
        XCTAssertEqual(ModePolicy.topBarBadgeTitle(sessionMode: .ls100, globalTrack: .ls100), "100LS 听说训练")
        XCTAssertEqual(ModePolicy.intervalPrimaryTitle(playerPlaying: false, paused: false, streamFailed: false), "播放本区间")
        XCTAssertEqual(ModePolicy.intervalPrimaryTitle(playerPlaying: true, paused: false, streamFailed: false), "暂停区间")
        XCTAssertEqual(ModePolicy.intervalPrimaryTitle(playerPlaying: false, paused: true, streamFailed: false), "继续区间")
        XCTAssertEqual(ModePolicy.intervalPrimaryTitle(playerPlaying: false, paused: false, streamFailed: true), "重试音频")
    }

    func testUserCustomizedSettingsAreNeverOverwrittenAutomatically() {
        // 用户未手动改字幕时，自动流程应用阶段建议字幕
        XCTAssertEqual(ModePolicy.resolveAutomaticSubtitleMode(suggested: .hidden, current: .english, userCustomized: false), .hidden)
        XCTAssertEqual(ModePolicy.resolveAutomaticSubtitleMode(suggested: .chinese, current: .english, userCustomized: false), .chinese)

        // 用户手动改过字幕后，无论点击右侧播放、切句或切阶段，一律保持用户当前选择
        XCTAssertEqual(ModePolicy.resolveAutomaticSubtitleMode(suggested: .hidden, current: .english, userCustomized: true), .english)
        XCTAssertEqual(ModePolicy.resolveAutomaticSubtitleMode(suggested: .hidden, current: .gloss, userCustomized: true), .gloss)
        XCTAssertEqual(ModePolicy.resolveAutomaticSubtitleMode(suggested: .english, current: .hidden, userCustomized: true), .hidden)
        XCTAssertEqual(ModePolicy.resolveAutomaticSubtitleMode(suggested: .chinese, current: .english, userCustomized: true), .english)

        // 用户手动开单句循环后，在允许单句循环的阶段内保持开启
        XCTAssertTrue(ModePolicy.resolveAutomaticSingleLoop(currentLoop: true, userCustomized: true, stageAllowsLoop: true))
        XCTAssertFalse(ModePolicy.resolveAutomaticSingleLoop(currentLoop: true, userCustomized: false, stageAllowsLoop: true))
        XCTAssertFalse(ModePolicy.resolveAutomaticSingleLoop(currentLoop: true, userCustomized: true, stageAllowsLoop: false))
    }
}
