import XCTest
@testable import ShadowCore

final class PlaybackFollowTests: XCTestCase {
    private let starts = [10_000, 12_000, 14_000, 16_000]

    func testSentenceIndexBeforeFirstAndAfterLastClampsToEdges() {
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 5_000, delayMs: 0, sentenceStartsMs: starts), 0)
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 9_919, delayMs: 0, sentenceStartsMs: starts), 0)
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 99_000, delayMs: 0, sentenceStartsMs: starts), 3)
        XCTAssertNil(ModePolicy.sentenceIndex(atAbsMs: 10_000, delayMs: 0, sentenceStartsMs: []))
        XCTAssertNil(ModePolicy.sentenceIndex(atAbsMs: .nan, delayMs: 0, sentenceStartsMs: starts))
    }

    func testSentenceIndexInsideSentencesAndGaps() {
        // 句内与句间停顿均保持当前句
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 10_050, delayMs: 0, sentenceStartsMs: starts), 0)
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 11_500, delayMs: 0, sentenceStartsMs: starts), 0)
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 12_100, delayMs: 0, sentenceStartsMs: starts), 1)
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 13_900, delayMs: 0, sentenceStartsMs: starts), 1)
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 14_050, delayMs: 0, sentenceStartsMs: starts), 2)
        // 距下一句起点 <= 80ms 时提前切到下一句（口播先行体验）
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 11_919, delayMs: 0, sentenceStartsMs: starts), 0)
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 11_920, delayMs: 0, sentenceStartsMs: starts), 1)
    }

    func testSentenceIndexRespectsSubtitleDelayCompensation() {
        // 字幕偏移 +200ms：字幕 startMs=10000 对应音频绝对时钟 10200ms
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 10_300, delayMs: 200, sentenceStartsMs: starts), 0)
        // 提前量 80ms 后切句点为 12000 + 200 - 80 = 12120ms
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 12_119, delayMs: 200, sentenceStartsMs: starts), 0)
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 12_120, delayMs: 200, sentenceStartsMs: starts), 1)
    }

    func testSentenceIndexMapsToRealSentenceList() {
        let sents = starts.map { Sentence(text: "A b", startMs: $0, endMs: $0 + 1200, durMs: 1200, words: [], changes: [], chunks: [], zh: "") }
        XCTAssertEqual(ModePolicy.sentenceIndex(atAbsMs: 14_500, delayMs: 0, sentences: sents), 2)
    }

    func testQueuePlayButtonDistinguishesRangeFollowFromSingleSentence() {
        let follow = SentenceQueueFeedback.playButton(isCurrent: true, playerPlaying: true, preparing: false, paused: false, inSpeakWindow: false, isRangeFollow: true)
        XCTAssertEqual(follow.label, "暂停跟播")
        XCTAssertTrue(follow.filled)
        let single = SentenceQueueFeedback.playButton(isCurrent: true, playerPlaying: true, preparing: false, paused: false, inSpeakWindow: false, isRangeFollow: false)
        XCTAssertEqual(single.label, "暂停本句")
        // 非当前行即使在跟播中也保持普通「播放本句」入口
        let other = SentenceQueueFeedback.playButton(isCurrent: false, playerPlaying: true, preparing: false, paused: false, inSpeakWindow: false, isRangeFollow: true)
        XCTAssertEqual(other.label, "播放本句")
        XCTAssertFalse(other.filled)
    }
}
