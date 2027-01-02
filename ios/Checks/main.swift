import Foundation

func expectReject(_ address: String, local: Bool = true) {
    do { _ = try CloudConfiguration(address: address, token: "test-only", allowLocalHTTP: local); fatalError("Unexpected accepted URL: \(address)") }
    catch { }
}
do {
    let cloud = try CloudConfiguration(address: "https://library.example", token: "test-only", allowLocalHTTP: false)
    precondition(cloud.request(["materials", "sample", "media"]).url!.absoluteString == "https://library.example/api/cloud/v1/materials/sample/media")
    precondition(cloud.request(["health"]).value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
    _ = try CloudConfiguration(address: "http://192.168.1.10:8766", token: "test-only", allowLocalHTTP: true)
    expectReject("https://library.example/subpath")
    expectReject("http://192.168.1.10:8766", local: false)
    expectReject("http://8.8.8.8")
    expectReject("http://localhost:8766")
    expectReject("http://example.local:8766")
    expectReject("https://user:password@library.example")
    expectReject("https://library.example?token=secret")
    let manifest = """
    {"id":"test","title":"Original","version":2,"updatedAt":"2027-01-01T00:00:00Z","media":null,"sections":[]}
    """
    let decoded = try JSONDecoder().decode(Material.self, from: Data(manifest.utf8))
    precondition(decoded.media == nil && decoded.sections.isEmpty && decoded.version == 2)
    let namedLikeDemo = Material(id: "builtin-daily", title: "Cloud media", version: 1, updatedAt: "", media: .init(filename: "x.mp3", contentType: "audio/mpeg", bytes: 3, sha256: "abc"), sections: [])
    precondition(!namedLikeDemo.isDemo)
    precondition(DemoLibrary.items.count == 6 && DemoLibrary.items.allSatisfy { $0.isDemo && $0.media == nil && $0.sentences.count >= 3 })
    for step in 0..<7 {
        precondition(!TrainingPolicy.creditSevenLap(track: .seven, step: step, completedFullPass: false))
        precondition(TrainingPolicy.creditSevenLap(track: .seven, step: step, completedFullPass: true) == [0,1,2,4].contains(step))
        precondition(!TrainingPolicy.creditSevenLap(track: .hundred, step: step, completedFullPass: true))
    }
    precondition(TrainingPolicy.hundredRequiresFullPass(step: 2))
    precondition(TrainingPolicy.sevenTargets == [1, 2, 1, 0, 3, 0, 0])
    precondition(TrainingPolicy.sevenSubtitles == [false, false, true, true, false, true, true])
    precondition(TrainingPolicy.sevenTarget(step: 4) == 3 && TrainingPolicy.sevenTarget(step: 9) == 0)
    precondition(TrainingPolicy.subtitleVisible(track: .seven, step: 0, reveal: false) == false)
    precondition(TrainingPolicy.subtitleVisible(track: .seven, step: 3, reveal: false) == true)
    precondition(TrainingPolicy.subtitleVisible(track: .hundred, step: 1, reveal: false) == true)
    precondition(TrainingPolicy.englishAllowed(track: .hundred, step: 1, reveal: true) == false)
    precondition(TrainingPolicy.englishAllowed(track: .hundred, step: 2, reveal: false) == true)
    precondition(TrainingPolicy.subtitleVisible(track: .hundred, step: 0, reveal: true) == true)
    precondition(OfflineAvailability.textOnly.isUsable && OfflineAvailability.ready.isUsable)
    precondition(OfflineAvailability.stale(offlineVersion: 1).offlineVersion == 1)
    precondition(!OfflineAvailability.notDownloaded.isUsable && OfflineAvailability.notDownloaded.offlineVersion == nil)
    let migrated = SavedExpression.migrateLegacy("first line\n\n first line \nsecond")
    precondition(migrated.count == 2 && migrated.allSatisfy { $0.kind == .sentence })
    let legacyData = try JSONEncoder().encode(migrated)
    precondition(SavedExpression.decodeItems(legacyData) == migrated)
    precondition(SavedExpression.decodeItems(Data("bad".utf8)).isEmpty)
    let cards = [
        ReviewCard(id: "a", kind: .word, text: "A", translation: nil, sourceTitle: nil, isDemo: false),
        ReviewCard(id: "b", kind: .phrase, text: "B", translation: nil, sourceTitle: nil, isDemo: false),
        ReviewCard(id: "c", kind: .sentence, text: "C", translation: nil, sourceTitle: nil, isDemo: false)
    ]
    var review = ReviewSession(cards: cards)
    review.rate(.again)
    precondition(review.queue.map(\.id) == ["b", "c", "a"] && review.reviewed == 1 && review.reinserted == 1)
    review.rate(.hard)
    precondition(review.queue.map(\.id) == ["c", "a", "b"] && review.reinserted == 2)
    review.rate(.good)
    precondition(review.queue.map(\.id) == ["a", "b"])
    precondition(ReviewCard.demo.count == 3 && ReviewCard.demo.allSatisfy(\.isDemo))
    precondition(ReviewCard.demo.map(\.text) == Material.demo.sentences.map(\.text))
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: temporary) }
    try Data("abc".utf8).write(to: temporary)
    try FileIntegrity.verify(temporary, media: .init(filename: "../untrusted.wav", contentType: "audio/wav", bytes: 3, sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
    do { try FileIntegrity.verify(temporary, media: .init(filename: "x", contentType: "audio/wav", bytes: 4, sha256: "bad")); fatalError("Bad length accepted") } catch { }
    do { try FileIntegrity.verify(temporary, media: .init(filename: "x", contentType: "audio/wav", bytes: 3, sha256: "bad")); fatalError("Bad hash accepted") } catch { }
    precondition(LinkageStatus.localOnly.headline == "本机学习 · 尚未支持跨端同步")
    precondition(LinkageStatus.synced(deviceName: "Kael 的 MacBook Pro", minutesAgo: 2).headline == "已与「Kael 的 MacBook Pro」同步 · 2 分钟前")
    precondition(LinkageStatus.syncing.headline == "正在同步学习进度…")
    precondition(LinkageStatus.offline(pending: 3).headline == "当前离线，学习记录将在联网后同步")
    precondition(LinkageStatus.pending(4).headline == "有 4 项记录待同步" && LinkageStatus.pending(4).actionTitle == "立即同步")
    let conflict = LinkageStatus.conflict(macSentence: 12, localSentence: 5)
    precondition(conflict.headline == "这门课在 Mac 上学到了第 12 句，比这里更新")
    precondition(conflict.actionTitle == "从 Mac 的位置继续" && conflict.conflictAlternative == "保留这里的进度")
    precondition(LinkageStatus.unpaired.headline == "连接 Mac，让课程和进度保持一致" && LinkageStatus.unpaired.actionTitle == "扫码连接")
    precondition(LinkageStatus.pairingExpired.headline == "二维码已过期（10 分钟有效）" && LinkageStatus.pairingExpired.actionTitle == "在 Mac 上刷新")
    precondition(LinkageStatus.revoked.headline == "此手机已在 Mac 上取消配对" && LinkageStatus.revoked.actionTitle == "重新扫码")
    precondition(LinkageEnvironment.current == .localOnly && LinkageEnvironment.copy(for: conflict) == conflict.headline)
    precondition(LinkageStatus.allCasesForCheck.filter(\.isImplemented) == [.localOnly])
    precondition(LinkageCapability.allCases.count == 10)
    precondition(LinkageCapability.recording.stateLabel == "已上线")
    precondition(LinkageCapability.annotations.stateLabel == "已上线")
    precondition(LinkageCapability.pairing.stateLabel == "已上线")
    precondition(LinkageCapability.progress.stateLabel == "已上线")
    precondition(LinkageCapability.expressions.stateLabel == "已上线")
    precondition(LinkageCapability.reviewSync.stateLabel == "已上线")
    precondition(LinkageCapability.sendToPhone.stateLabel == "已上线")
    precondition(LinkageCapability.push.stateLabel.contains("本地提醒已上线"))
    precondition(LinkageCapability.allCases.allSatisfy { !$0.detail.isEmpty && !$0.title.isEmpty })
    let annotated = """
    {"id":"mac-course","title":"Mac 课程","version":2,"updatedAt":"2027-01-01T00:00:00Z","media":null,
     "sections":[{"id":"s1","title":"Section 1","startMs":0,"endMs":4000,"wpm":120,"level":"B1",
       "sentences":[{"id":"s1-0","text":"Check it out.","translation":"来看看。","startMs":0,"endMs":4000,"durMs":4000,
         "words":[{"w":"Check","t":0,"e":900},{"w":"it","t":900,"e":1400},{"w":"out.","t":1400,"e":2600}],
         "changes":[{"type":"连读","from":"check it","to":"","hint":"辅音+元音连读"}],
         "chunks":["Check it out"]}]}]}
    """
    let annotatedMaterial = try JSONDecoder().decode(Material.self, from: Data(annotated.utf8))
    precondition(annotatedMaterial.hasStudyAnnotations && annotatedMaterial.annotatedSentenceCount == 1)
    let sentence = annotatedMaterial.sentences[0]
    precondition(sentence.words?.count == 3 && sentence.words?[1].w == "it")
    precondition(sentence.wordIndex(atMilliseconds: 1000) == 1)
    precondition(sentence.changes(for: "Check,").first?.type == "连读" && sentence.chunks == ["Check it out"])
    precondition(annotatedMaterial.sections[0].hasStudyAnnotations && annotatedMaterial.sections[0].wpm == 120)
    let legacyMaterial = Material.demo
    precondition(!legacyMaterial.hasStudyAnnotations && legacyMaterial.sentences[0].words == nil)
    let lexiconPath = "ios/Resources/lexicon.json"
    if let data = FileManager.default.contents(atPath: lexiconPath) {
        let lexicon = try LexiconStore.load(data: data)
        precondition(lexicon.entries == lexicon.words.count && lexicon.words.count > 3000)
        let education = LexiconStore.lookup("Education,", in: lexicon)
        precondition(education?.primaryMeaning.isEmpty == false && education?.formatted != nil)
        precondition(education?.morphemes.isEmpty == false && education?.relatedWords.isEmpty == false)
        let fear = LexiconStore.lookup("fear", in: lexicon)
        precondition(fear?.ipa.isEmpty == false && fear?.formatted?.senses.isEmpty == false)
    }
    precondition(LexiconStore.normalize("  Don't! ") == "don't")
    let soeJSON = """
    {"ok":true,"provider":"tencent-soe","refText":"What are you becoming?","overall":86.4,"accuracy":88.1,"fluency":82.0,"completion":95.0,"grade":"优秀",
     "words":[{"word":"becoming","refWord":"becoming","accuracy":57.2,"fluency":80.0,"matchTag":0,"tagName":"match","beginMs":1200,"endMs":1800,"phones":[]},
              {"word":"what","refWord":"what","accuracy":0,"fluency":0,"matchTag":2,"tagName":"miss","beginMs":0,"endMs":0,"phones":[]}],
     "lowWords":["becoming","what"],"extraWords":[],"durationSec":2.5,"evalMode":1}
    """
    let soe = try JSONDecoder().decode(SOEEvaluation.self, from: Data(soeJSON.utf8))
    precondition(soe.ok && soe.overallInt == 86 && soe.grade == "优秀" && soe.words.count == 2)
    precondition(soe.words[0].needsPractice && soe.words[0].tagLabel == "发音偏弱" && soe.words[0].colorKey == "orange")
    precondition(soe.words[1].needsPractice && soe.words[1].tagLabel == "漏读" && soe.words[1].colorKey == "red")
    precondition(soe.overallInt >= 85 && !soe.practiceAdvice().isEmpty)
    
    let accountJSON = """
    {"ok":true,"token":"tok","expiresAt":123,"user":{"id":"usr_1","email":"a@b.com","username":"K"}}
    """
    let auth = try JSONDecoder().decode(AccountAuthResponse.self, from: Data(accountJSON.utf8))
    precondition(auth.user.email == "a@b.com" && auth.token == "tok")
    let snapshotJSON = """
    {"schemaVersion":1,"device":"mac","platform":"macOS","updatedAt":1798784920.23,"progress":{"last":{}},"courseLibrary":{"entries":{}},"growth":{"extraSentenceDays":{}},"ls100":{"sections":{}},"vocab":{},"phrases":{"order":[],"items":{}},"review":[],"srs":[],"attempts":[],"lessons":[]}
    """
    let snapshot = try JSONDecoder().decode(LearningProgressSnapshot.self, from: Data(snapshotJSON.utf8))
    precondition(snapshot.schemaVersion == 1 && snapshot.platform == "macOS" && snapshot.device == "mac")
    let roundtrip = try JSONDecoder().decode(LearningProgressSnapshot.self, from: try JSONEncoder().encode(snapshot))
    precondition(roundtrip.schemaVersion == 1 && roundtrip.platform == "macOS" && roundtrip.device == "mac")
    let pullPayload: [String: Any] = ["ok": true, "hasData": true, "revision": 2, "updatedAt": 1798784920.23, "device": "mac", "platform": "macOS", "payload": try JSONSerialization.jsonObject(with: Data(snapshotJSON.utf8))]
    let pull = try JSONDecoder().decode(AccountSyncPullResponse.self, from: try JSONSerialization.data(withJSONObject: pullPayload))
    precondition(pull.hasData && pull.revision == 2 && pull.payload?.schemaVersion == 1)

    // P0: CloudSyncEngine bidirectional merge, conflict detection, tombstone delete, lossless Mac preservation
    let baseTime = Date(timeIntervalSince1970: 1_800_000_000)
    let localProg = LocalProgress(track: .hundred, step: 3, sentence: 5, sevenLaps: 1, drillLaps: ["s0": 8], blindRounds: 12, updatedAt: baseTime.addingTimeInterval(200))
    let remoteProg = LocalProgress(track: .hundred, step: 3, sentence: 11, sevenLaps: 2, drillLaps: ["s0": 5, "s1": 10], blindRounds: 25, updatedAt: baseTime.addingTimeInterval(300))
    var remoteStats = LocalStudyStats()
    remoteStats.dailySeconds["2027-01-02"] = 900
    let deletedWord = SavedExpression(id: UUID(), kind: .word, text: "obsolete", translation: "过时的", sourceTitle: "Test", createdAt: baseTime, updatedAt: baseTime)
    let keptWord = SavedExpression(id: UUID(), kind: .word, text: "resilient", translation: "有韧性的", sourceTitle: "Test", createdAt: baseTime, updatedAt: baseTime.addingTimeInterval(50))
    let remoteBuilt = CloudSyncEngine.buildSnapshot(
        base: snapshot,
        device: "Kael Mac",
        mergedProgress: ["srvA:course1:__full__": remoteProg],
        mergedStats: remoteStats,
        mergedFavorites: ["course1", "course2"],
        mergedFavoriteTombstones: [:],
        mergedExpressions: [deletedWord, keptWord],
        mergedExpressionTombstones: [:]
    )
    var localStats = LocalStudyStats()
    localStats.dailySeconds["2027-01-02"] = 400
    localStats.dailySeconds["2027-01-01"] = 600
    let syncInput = CloudSyncEngine.SyncInput(
        serverKey: "srvB",
        localDevice: "Luna iPhone",
        localProgress: ["srvB:course1:__full__": localProg],
        localStats: localStats,
        localFavorites: ["course1"],
        localFavoriteTombstones: ["course2": baseTime.addingTimeInterval(400).timeIntervalSince1970],
        localExpressions: [keptWord],
        localExpressionTombstones: [deletedWord.normalizedKey: baseTime.addingTimeInterval(400).timeIntervalSince1970],
        materialTitles: ["course1": "Daily Talk"],
        lastSyncedAt: baseTime.addingTimeInterval(100).timeIntervalSince1970,
        hasLocalDirtyChanges: true
    )
    let merged = CloudSyncEngine.merge(local: syncInput, remote: remoteBuilt, remoteDevice: "Kael Mac")
    precondition(merged.conflicts.count == 1 && merged.conflicts[0].materialTitle == "Daily Talk")
    precondition(merged.conflicts[0].localProgress.blindRounds == 25 && merged.conflicts[0].localProgress.drillLaps["s0"] == 8 && merged.conflicts[0].localProgress.drillLaps["s1"] == 10)
    precondition(merged.mergedStats.dailySeconds["2027-01-02"] == 900 && merged.mergedStats.dailySeconds["2027-01-01"] == 600)
    precondition(merged.mergedFavorites == ["course1"])
    precondition(merged.mergedExpressions.map(\.text) == ["resilient"])
    if case .object(let progressObj) = merged.snapshotToPush.progress {
        precondition(progressObj["last"] != nil && progressObj["iosSync"] != nil)
    } else {
        fatalError("Mac progress.last was not preserved losslessly")
    }

    // P1: FSRS-6 21-parameter math & cross-device SRS sync bridge
    let fsrs = FSRS6Engine()
    let todayDay = 20_800
    let previews = fsrs.previewAll(stability: 0, difficulty: 0, lastReviewDay: 0, today: todayDay)
    precondition(previews[.again]!.intervalSeconds < previews[.hard]!.intervalSeconds)
    precondition(previews[.hard]!.intervalSeconds < previews[.good]!.intervalSeconds)
    precondition(previews[.again]!.dueDay == todayDay && previews[.good]!.dueDay > todayDay)
    let firstGood = fsrs.review(stability: 0, difficulty: 0, lastReviewDay: 0, today: todayDay, rating: .good)
    let laterGood = fsrs.review(stability: firstGood.stability, difficulty: firstGood.difficulty, lastReviewDay: todayDay, today: firstGood.dueDay, rating: .good)
    precondition(laterGood.stability > firstGood.stability && laterGood.dueDay > firstGood.dueDay)
    let laterAgain = fsrs.review(stability: laterGood.stability, difficulty: laterGood.difficulty, lastReviewDay: firstGood.dueDay, today: laterGood.dueDay, rating: .again)
    precondition(laterAgain.stability <= laterGood.stability && laterAgain.dueDay == laterGood.dueDay)
    let srsCardLocal = SrsCard(id: "word:resilient", kind: .word, text: "resilient", translation: "有韧性的", sourceTitle: "Daily", stability: firstGood.stability, difficulty: firstGood.difficulty, reps: 1, lapses: 0, lastReviewDay: todayDay, dueDay: firstGood.dueDay, updatedAt: 1000)
    let srsCardRemote = SrsCard(id: "word:resilient", kind: .word, text: "resilient", translation: "有韧性的", sourceTitle: "Daily", stability: laterGood.stability, difficulty: laterGood.difficulty, reps: 2, lapses: 0, lastReviewDay: firstGood.dueDay, dueDay: laterGood.dueDay, updatedAt: 2000)
    let remoteSRSJSON = FSRS6SyncBridge.encodeToJSONValue([srsCardRemote])
    let mergedSRS = FSRS6SyncBridge.merge(local: [srsCardLocal.id: srsCardLocal], remoteJSON: remoteSRSJSON)
    precondition(mergedSRS["word:resilient"]?.reps == 2 && mergedSRS["word:resilient"]?.dueDay == laterGood.dueDay)

    // P2: Account multi-device sessions & cloud-token rotation decoding
    let sessionsJSON = """
    {"ok":true,"items":[{"id":"abcd1234ef567890","platform":"iOS","device":"Luna_iphone","createdAt":100,"lastSeenAt":200,"expiresAt":999,"current":true}]}
    """
    let decodedSessions = try JSONDecoder().decode(AccountSessionsResponse.self, from: Data(sessionsJSON.utf8))
    precondition(decodedSessions.items.count == 1 && decodedSessions.items[0].current && decodedSessions.items[0].device == "Luna_iphone")
    let rotateJSON = """
    {"ok":true,"cloudToken":"new-rotated-cloud-token-12345678901234567890"}
    """
    let decodedRotate = try JSONDecoder().decode(AccountRotateCloudTokenResponse.self, from: Data(rotateJSON.utf8))
    precondition(decodedRotate.cloudToken.count >= 32)

    // LLM OpenAI-compatible protocol config & parser checks
    precondition(LLMProvider.defaultProvider == .deepseek)
    let dsURL = try LLMProtocol.chatCompletionsURL(from: LLMProvider.deepseek.defaultBaseURL).absoluteString
    let dsRootURL = try LLMProtocol.chatCompletionsURL(from: "https://api.deepseek.com").absoluteString
    let qwenURL = try LLMProtocol.chatCompletionsURL(from: LLMProvider.qwen.defaultBaseURL).absoluteString
    let doubaoURL = try LLMProtocol.chatCompletionsURL(from: LLMProvider.doubao.defaultBaseURL).absoluteString
    let dsFullURL = try LLMProtocol.chatCompletionsURL(from: "https://api.deepseek.com/v1/chat/completions/").absoluteString
    precondition(dsURL == "https://api.deepseek.com/v1/chat/completions")
    precondition(dsRootURL == "https://api.deepseek.com/v1/chat/completions")
    precondition(qwenURL == "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions")
    precondition(doubaoURL == "https://ark.cn-beijing.volces.com/api/v3/chat/completions")
    precondition(dsFullURL == "https://api.deepseek.com/v1/chat/completions")
    do { _ = try LLMProtocol.chatCompletionsURL(from: "http://api.deepseek.com/v1"); fatalError("HTTP LLM URL accepted") } catch {}
    do { _ = try LLMProtocol.chatCompletionsURL(from: "https://api.deepseek.com/v1?key=1"); fatalError("Query LLM URL accepted") } catch {}
    let openaiReply = """
    {"id":"cmpl-1","model":"deepseek-chat","choices":[{"message":{"role":"assistant","content":"<think>reasoning</think>### 1. 核心表达\\n- **check it out**：快来看看"}}]}
    """
    let parsedLLM = try LLMProtocol.extractAssistantContent(from: Data(openaiReply.utf8))
    precondition(parsedLLM.model == "deepseek-chat" && parsedLLM.text.hasPrefix("### 1. 核心表达") && !parsedLLM.text.contains("<think>"))

print("PASS: URL/root/HTTP credential rules; request contract; draft decoding; six original themes; length and SHA-256 integrity; full-unit training credit policy; subtitle rules; offline states; saved-expression migration; review reinsertion; linkage status copy and capability boundaries; Mac annotation manifest decoding; Mac lexicon lookup; SOE result decoding; CloudSyncEngine bidirectional merge & conflict detection; FSRS-6 21-param engine & SRS sync bridge; P2 multi-device sessions & token rotation; LLM OpenAI protocol & parser")
} catch { fatalError(error.localizedDescription) }
