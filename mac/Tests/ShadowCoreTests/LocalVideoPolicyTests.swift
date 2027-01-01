import XCTest
@testable import ShadowCore

final class LocalVideoPolicyTests: XCTestCase {
    func testSupportedExtensionsAndMimeTypes() {
        XCTAssertTrue(LocalVideoPolicy.isSupportedVideoExtension("mp4"))
        XCTAssertTrue(LocalVideoPolicy.isSupportedVideoExtension(".MOV"))
        XCTAssertTrue(LocalVideoPolicy.isSupportedVideoExtension("m4v"))
        XCTAssertFalse(LocalVideoPolicy.isSupportedVideoExtension("mkv"))
        XCTAssertFalse(LocalVideoPolicy.isSupportedVideoExtension("webm"))
        XCTAssertFalse(LocalVideoPolicy.isSupportedVideoExtension("avi"))

        XCTAssertEqual(LocalVideoPolicy.mimeType(forExtension: "mov"), "video/quicktime")
        XCTAssertEqual(LocalVideoPolicy.mimeType(forExtension: "mp4"), "video/mp4")
        XCTAssertEqual(LocalVideoPolicy.mimeType(forExtension: "m4v"), "video/mp4")
    }

    func testSafeFileNameSanitizesSpecialCharactersAndPreservesChinese() {
        let name1 = LocalVideoPolicy.safeFileName(title: "TED: How to Speak / 演讲技巧!", videoId: "imp_v123abc", fileExtension: "MOV")
        XCTAssertTrue(name1.hasSuffix("_imp_v123abc.mov"))
        XCTAssertFalse(name1.contains("/"))
        XCTAssertFalse(name1.contains(":"))
        XCTAssertTrue(name1.contains("演讲技巧"))

        let name2 = LocalVideoPolicy.safeFileName(title: "   ///   ", videoId: "imp_v999", fileExtension: "mkv")
        XCTAssertEqual(name2, "video_imp_v999.mp4")
    }

    func testDiskSpaceMarginCalculation() {
        let fileSize: Int64 = 500 * 1024 * 1024
        let withAudio = LocalVideoPolicy.requiredFreeBytes(forTotalFileBytes: fileSize, includeAudioMargin: true)
        let withoutAudio = LocalVideoPolicy.requiredFreeBytes(forTotalFileBytes: fileSize, includeAudioMargin: false)
        XCTAssertEqual(withAudio, fileSize + 100 * 1024 * 1024 + 200 * 1024 * 1024)
        XCTAssertEqual(withoutAudio, fileSize + 200 * 1024 * 1024)
    }

    func testVideoDecodingBackwardCompatibilityAndLocalVideoFields() throws {
        let legacyJSON = """
        {"id":"abc123","title":"Legacy","audioSource":"youtube","audioPlayable":true}
        """.data(using: .utf8)!
        let legacy = try JSONDecoder().decode(Video.self, from: legacyJSON)
        XCTAssertFalse(legacy.isLocalVideo)
        XCTAssertEqual(legacy.localVideoPath, "")
        XCTAssertNil(legacy.enrichmentStatus)

        let localJSON = """
        {
          "id":"imp_v123",
          "title":"Local Movie Clip",
          "audioSource":"local",
          "audioPlayable":true,
          "sourceType":"local_video",
          "localVideoPath":"/Users/test/Pictures/ShadowingTalkVideo/clip.mov",
          "videoMime":"video/quicktime",
          "videoCodec":"HEVC",
          "videoWidth":1920,
          "videoHeight":1080,
          "fileSizeBytes":209715200,
          "mediaHash":"deadbeef",
          "videoMd5":"0123456789abcdef0123456789abcdef",
          "enrichmentStatus":{
            "state":"enriching",
            "zhDone":10,
            "zhTotal":40,
            "lessonsDone":10,
            "lessonsTotal":40,
            "mindMapReady":true,
            "currentSection":2
          }
        }
        """.data(using: .utf8)!
        let local = try JSONDecoder().decode(Video.self, from: localJSON)
        XCTAssertTrue(local.isLocalVideo)
        XCTAssertTrue(local.isCustomImport)
        XCTAssertEqual(local.videoCodec, "HEVC")
        XCTAssertEqual(local.videoMd5, "0123456789abcdef0123456789abcdef")
        XCTAssertEqual(local.enrichmentStatus?.state, "enriching")
        XCTAssertEqual(local.enrichmentStatus?.progressFraction ?? 0, 0.25, accuracy: 0.001)
        XCTAssertNotNil(LocalVideoPolicy.findDuplicate(mediaHash: "deadbeef", in: [legacy, local]))
        XCTAssertNotNil(LocalVideoPolicy.findDuplicate(mediaHash: "", videoMd5: "0123456789ABCDEF0123456789ABCDEF", in: [legacy, local]))
        XCTAssertNil(LocalVideoPolicy.findDuplicate(mediaHash: "other", videoMd5: "ffffffffffffffffffffffffffffffff", in: [legacy, local]))
    }

    func testSanitizeCourseTitleNormalizesWhitespaceAndLength() {
        XCTAssertNil(LocalVideoPolicy.sanitizeCourseTitle("   \n\t  "))
        XCTAssertEqual(LocalVideoPolicy.sanitizeCourseTitle("  疯狂动物城   Zootopia\n2016  "), "疯狂动物城 Zootopia 2016")
        let longTitle = String(repeating: "A", count: 160)
        XCTAssertEqual(LocalVideoPolicy.sanitizeCourseTitle(longTitle)?.count, 120)
    }

    func testEnrichmentBatchesAndInitialRange() {
        XCTAssertTrue(LocalVideoPolicy.enrichmentBatches(totalSections: 0).isEmpty)

        let shortBatches = LocalVideoPolicy.enrichmentBatches(totalSections: 14, batchSize: 20)
        XCTAssertEqual(shortBatches.map(\.id), ["1-14"])
        let shortInit = LocalVideoPolicy.defaultInitialEnrichmentRange(totalSections: 14, batchSize: 20)
        XCTAssertEqual(shortInit.start, 0)
        XCTAssertEqual(shortInit.end, 0)

        let longBatches = LocalVideoPolicy.enrichmentBatches(totalSections: 122, batchSize: 20)
        XCTAssertEqual(longBatches.map(\.id), ["1-20", "21-40", "41-60", "61-80", "81-100", "101-120", "121-122"])
        XCTAssertEqual(longBatches.first?.label, "1-20 节")
        XCTAssertEqual(longBatches.last?.sectionCount, 2)

        let longInit = LocalVideoPolicy.defaultInitialEnrichmentRange(totalSections: 122, batchSize: 20)
        XCTAssertEqual(longInit.start, 1)
        XCTAssertEqual(longInit.end, 20)
    }

    func testBatchProgressAndEnrichmentStatusRangeCodable() throws {
        let s1 = Sentence(text: "Hello world.", startMs: 1000, endMs: 2500, durMs: 1500, words: [], changes: [], chunks: [], zh: "你好世界。")
        let s2 = Sentence(text: "Welcome back.", startMs: 3000, endMs: 4500, durMs: 1500, words: [], changes: [], chunks: [], zh: "")
        let sec1 = CourseSection(id: "v-01", n: 1, startMs: 1000, endMs: 2500, startLabel: "00:01", endLabel: "00:02", durationSec: 1.5, sentenceCount: 1, wpm: 120, level: "A2", levelBasis: "", difficulty: "易", changes: [], sentences: [s1])
        let sec2 = CourseSection(id: "v-02", n: 2, startMs: 3000, endMs: 4500, startLabel: "00:03", endLabel: "00:04", durationSec: 1.5, sentenceCount: 1, wpm: 120, level: "A2", levelBasis: "", difficulty: "易", changes: [], sentences: [s2])
        let prog = LocalVideoPolicy.batchProgress(for: [sec1, sec2], readyLessonStartMs: [1000], startSection: 1, endSection: 20)
        XCTAssertEqual(prog.sectionsTotal, 2)
        XCTAssertEqual(prog.sectionsDone, 1)
        XCTAssertEqual(prog.sentencesTotal, 2)
        XCTAssertEqual(prog.sentencesDone, 1)

        let st = EnrichmentStatus(
            state: "enriching", zhDone: 40, zhTotal: 200, lessonsDone: 40, lessonsTotal: 200,
            mindMapReady: true, currentSection: 8, rangeStartSection: 1, rangeEndSection: 20, running: true
        )
        XCTAssertTrue(st.hasActiveRange)
        XCTAssertTrue(st.summaryLabel.contains("1-20 节"))
        let encoded = try JSONEncoder().encode(st)
        let decoded = try JSONDecoder().decode(EnrichmentStatus.self, from: encoded)
        XCTAssertEqual(decoded.rangeStartSection, 1)
        XCTAssertEqual(decoded.rangeEndSection, 20)

        let sync = CloudSyncStatus(
            state: "synced", stageMessage: "已同步", lastSyncedAt: 1_700_000_000,
            syncedSentences: 120, syncedZhDone: 120, syncedLessonsDone: 120,
            hasAudio: true, audioSizeBytes: 12_345_678, hasMindMap: true,
            lastError: "", serverBase: "http://152.136.109.23:8765"
        )
        XCTAssertTrue(sync.isSynced)
        XCTAssertEqual(sync.shortBadgeLabel, "云端已同步")
        let syncDecoded = try JSONDecoder().decode(CloudSyncStatus.self, from: JSONEncoder().encode(sync))
        XCTAssertEqual(syncDecoded.audioSizeBytes, 12_345_678)
        XCTAssertTrue(syncDecoded.hasAudio)
    }
}
