import XCTest
@testable import ShadowCore

final class V161QueueFeedbackTests: XCTestCase {
    func testPlayButtonStatesAreDistinctAndImmediate() {
        let idle = SentenceQueueFeedback.playButton(isCurrent: false, playerPlaying: false, preparing: false, paused: false, inSpeakWindow: false)
        XCTAssertEqual(idle.label, "播放本句")
        XCTAssertFalse(idle.filled)
        XCTAssertFalse(idle.showSpinner)

        let playing = SentenceQueueFeedback.playButton(isCurrent: true, playerPlaying: true, preparing: false, paused: false, inSpeakWindow: false)
        XCTAssertEqual(playing.label, "暂停本句")
        XCTAssertEqual(playing.icon, "pause.fill")
        XCTAssertTrue(playing.filled)
        XCTAssertEqual(playing.tone, "green")

        // 准备阶段即使 isPlaying 尚未变 true，也必须立即显示转圈准备态
        let preparing = SentenceQueueFeedback.playButton(isCurrent: true, playerPlaying: false, preparing: true, paused: false, inSpeakWindow: false)
        XCTAssertTrue(preparing.showSpinner)
        XCTAssertEqual(preparing.label, "正在准备音频…")
        XCTAssertEqual(preparing.tone, "amber")

        // 跟读窗口中原声已播完，按钮不应误显示「暂停」
        let speak = SentenceQueueFeedback.playButton(isCurrent: true, playerPlaying: false, preparing: false, paused: false, inSpeakWindow: true)
        XCTAssertEqual(speak.label, "重听本句")
        XCTAssertFalse(speak.filled)

        let paused = SentenceQueueFeedback.playButton(isCurrent: true, playerPlaying: false, preparing: false, paused: true, inSpeakWindow: false)
        XCTAssertEqual(paused.label, "重播本句")

        // 非当前行即使在播放也不应显示成当前行播放按钮
        let otherRow = SentenceQueueFeedback.playButton(isCurrent: false, playerPlaying: true, preparing: true, paused: false, inSpeakWindow: false)
        XCTAssertEqual(otherRow.label, "播放本句")
    }

    func testRecordButtonStatesAreUnmistakable() {
        let idle = SentenceQueueFeedback.recordButton(isThisRowRecording: false, isStarting: false, anyRecording: false, elapsedMs: 0)
        XCTAssertEqual(idle.label, "录音评分")
        XCTAssertEqual(idle.tone, "red")
        XCTAssertFalse(idle.filled)

        let starting = SentenceQueueFeedback.recordButton(isThisRowRecording: false, isStarting: true, anyRecording: false, elapsedMs: 0)
        XCTAssertTrue(starting.showSpinner)
        XCTAssertEqual(starting.label, "开启麦克风中…")

        let other = SentenceQueueFeedback.recordButton(isThisRowRecording: false, isStarting: false, anyRecording: true, elapsedMs: 1200)
        XCTAssertEqual(other.label, "换录这句")

        let recording = SentenceQueueFeedback.recordButton(isThisRowRecording: true, isStarting: false, anyRecording: true, elapsedMs: 3450)
        XCTAssertEqual(recording.icon, "stop.fill")
        XCTAssertTrue(recording.filled)
        XCTAssertEqual(recording.tone, "red")
        XCTAssertTrue(recording.label.contains("结束并评分"))
        XCTAssertTrue(recording.label.contains("3.5s"))
    }

    func testPlayProgressClampsSafely() {
        XCTAssertEqual(SentenceQueueFeedback.playProgress(currentAbsMs: 900, startMs: 1000, durMs: 2000), 0, accuracy: 0.0001)
        XCTAssertEqual(SentenceQueueFeedback.playProgress(currentAbsMs: 2000, startMs: 1000, durMs: 2000), 0.5, accuracy: 0.0001)
        XCTAssertEqual(SentenceQueueFeedback.playProgress(currentAbsMs: 9999, startMs: 1000, durMs: 2000), 1, accuracy: 0.0001)
        XCTAssertEqual(SentenceQueueFeedback.playProgress(currentAbsMs: 1200, startMs: 1000, durMs: 0), 0, accuracy: 0.0001)
    }

    func testLevelBarsReflectVoiceLevel() {
        let bars = SentenceQueueFeedback.levelBars(levels: [5, 25, 60, 100], count: 8)
        XCTAssertEqual(bars.count, 8)
        XCTAssertTrue(bars.allSatisfy { $0 >= 0.12 && $0 <= 1.0 })
        XCTAssertGreaterThan(bars[7], bars[6])
        XCTAssertGreaterThan(bars[6], bars[5])
        XCTAssertGreaterThan(bars[5], bars[4])
    }
}
