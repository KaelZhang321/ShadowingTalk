import XCTest
@testable import ShadowCore

final class NativeSubtitlePipelineTests: XCTestCase {
    func testParseSRTAndVTTStripsTagsAndMergesOverlap() {
        let srt = """
        WEBVTT

        NOTE header note

        1
        00:00:01,000 --> 00:00:03,500
        - <i>Hello</i> everyone, welcome back.

        2
        00:00:03,200 --> 00:00:05,000
        Let's practice shadowing today.

        3
        00:00:06,000 --> 00:00:09,200
        What did you learn from this talk?
        """
        let cues = NativeSubtitlePipeline.parseSRT(srt)
        XCTAssertEqual(cues.count, 2)
        XCTAssertEqual(cues[0].startMs, 1000)
        XCTAssertEqual(cues[0].endMs, 5000)
        XCTAssertTrue(cues[0].text.contains("Hello everyone"))
        XCTAssertTrue(cues[0].text.contains("shadowing today"))
        XCTAssertFalse(cues[0].text.contains("<i>"))
        XCTAssertEqual(cues[1].startMs, 6000)
    }

    func testSplitPlainSentencesProtectsAbbreviations() {
        let text = "Dr. Smith went to the U.S. last year. He wanted to study better habits! How did you do it?"
        let sents = NativeSubtitlePipeline.splitPlainSentences(text)
        XCTAssertEqual(sents.count, 3)
        XCTAssertTrue(sents[0].contains("Dr. Smith"))
        XCTAssertTrue(sents[1].contains("better habits!"))
        XCTAssertTrue(sents[2].contains("How did you do it?"))
    }

    func testDetectChangesAndExtractChunksMatchPythonRules() {
        let words = NativeSubtitlePipeline.buildTimedWords(
            text: "Did you want to get better water in fact?",
            startMs: 0, endMs: 3200
        )
        let changes = NativeSubtitlePipeline.detectChanges(words: words)
        let types = Set(changes.map(\.type))
        XCTAssertTrue(types.contains("同化"))
        XCTAssertTrue(types.contains("缩略"))
        XCTAssertTrue(types.contains("闪音"))

        let chunks = NativeSubtitlePipeline.extractChunks(text: "Did you want to get better water in fact?")
        XCTAssertTrue(chunks.contains { $0.lowercased() == "want to" || $0.lowercased() == "in fact" })
    }

    func testAssembleFromWordTokensBuildsSectionsAndTimings() {
        let tokens: [NativeWordToken] = [
            NativeWordToken(text: "hello", startMs: 100, endMs: 400),
            NativeWordToken(text: "everyone,", startMs: 420, endMs: 850),
            NativeWordToken(text: "welcome", startMs: 880, endMs: 1200),
            NativeWordToken(text: "back.", startMs: 1220, endMs: 1600),
            NativeWordToken(text: "today", startMs: 2500, endMs: 2850),
            NativeWordToken(text: "we", startMs: 2870, endMs: 3000),
            NativeWordToken(text: "are", startMs: 3020, endMs: 3150),
            NativeWordToken(text: "going", startMs: 3170, endMs: 3450),
            NativeWordToken(text: "to", startMs: 3470, endMs: 3600),
            NativeWordToken(text: "learn", startMs: 3620, endMs: 3950),
            NativeWordToken(text: "English.", startMs: 3970, endMs: 4500),
        ]
        let video = NativeSubtitlePipeline.assembleFromWordTokens(
            vid: "imp_vnative1", title: "Native Test", channel: "本地视频",
            tokens: tokens, captionsKind: "Parakeet CoreML ANE", audioSource: "local"
        )
        XCTAssertNotNil(video)
        XCTAssertEqual(video?.totalSentences, 2)
        XCTAssertEqual(video?.sections.count, 1)
        XCTAssertEqual(video?.sections.first?.sentences.first?.text, "Hello everyone, welcome back.")
        XCTAssertFalse(video?.sections.first?.sentences.last?.words.isEmpty ?? true)
        XCTAssertTrue((video?.wpm ?? 0) >= 40)
    }

    func testAlignEventsWithASRMatchesTimestamps() {
        let events = [
            (startMs: 1000, durMs: 2200, text: "Hello world from native Swift"),
        ]
        let asr = [
            NativeWordToken(text: "hello", startMs: 1050, endMs: 1300),
            NativeWordToken(text: "world", startMs: 1350, endMs: 1700),
            NativeWordToken(text: "from", startMs: 1750, endMs: 2000),
            NativeWordToken(text: "native", startMs: 2050, endMs: 2500),
            NativeWordToken(text: "swift", startMs: 2550, endMs: 2950),
        ]
        let aligned = NativeSubtitlePipeline.alignEventsWithASR(events: events, asrWords: asr)
        XCTAssertEqual(aligned.count, 1)
        XCTAssertEqual(aligned[0].words?.count, 5)
        XCTAssertEqual(aligned[0].words?[0].t, 50)
        XCTAssertEqual(aligned[0].words?[4].t, 1550)
    }
}
