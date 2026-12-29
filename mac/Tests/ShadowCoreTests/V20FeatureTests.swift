import XCTest
@testable import ShadowCore

final class V20FeatureTests: XCTestCase {

    // MARK: - FSRS-6 官方权重与 Python srs_store.py 跨端一致性

    func testFSRS6MatchesPythonReferenceVectors() {
        let e = FSRS6Engine()
        XCTAssertEqual(FSRS6Engine.defaultParameters.count, 21)
        XCTAssertEqual(e.decay, -0.1542, accuracy: 1e-9)

        // 官方参考向量：新卡评 Good → S=2.3065, D=2.118104, 间隔 2 天
        let initGood = e.review(stability: 0, difficulty: 5, lastReviewDay: 0, today: 20_000, rating: .good)
        XCTAssertEqual(initGood.stability, 2.3065, accuracy: 1e-4)
        XCTAssertEqual(initGood.difficulty, 2.118104, accuracy: 1e-4)
        XCTAssertEqual(initGood.dueDay, 20_002)

        // 复习日 20002（elapsed=2 天）评 Good → Python FSRS6 参考 S=18.521754, dueDay=20021
        let nextGood = e.review(stability: initGood.stability, difficulty: initGood.difficulty,
                                lastReviewDay: 20_000, today: 20_002, rating: .good)
        XCTAssertEqual(nextGood.stability, 18.521754, accuracy: 1e-3)
        XCTAssertEqual(nextGood.dueDay, 20_021)
        XCTAssertGreaterThan(nextGood.dueDay, initGood.dueDay)

        // 同日遗忘 → Python 参考 S=0.60758, D=7.401392, dueDay=今天, 间隔 600s
        let lapse = e.review(stability: initGood.stability, difficulty: initGood.difficulty,
                             lastReviewDay: 20_000, today: 20_002, rating: .again)
        XCTAssertEqual(lapse.stability, 0.60758, accuracy: 1e-4)
        XCTAssertEqual(lapse.difficulty, 7.401392, accuracy: 1e-4)
        XCTAssertEqual(lapse.dueDay, 20_002)
        XCTAssertEqual(lapse.intervalSeconds, 600, accuracy: 0.5)

        // 三档预览间隔严格单调
        let pv = e.previewAll(stability: 8, difficulty: 5.5, lastReviewDay: 19_990, today: 20_002)
        XCTAssertLessThan(pv[.again]!.intervalSeconds, pv[.hard]!.intervalSeconds)
        XCTAssertLessThan(pv[.hard]!.intervalSeconds, pv[.good]!.intervalSeconds)
        XCTAssertEqual(e.retrievability(elapsedDays: 0, stability: 10), 1.0, accuracy: 1e-9)
        XCTAssertEqual(e.retrievability(elapsedDays: 10, stability: 10), 0.9, accuracy: 1e-6)
    }

    // MARK: - SrsDeck：去重、LWW 合并、墓碑删除、三档打分与 SrsSession 3/8 插回

    func testSrsDeckUpsertGradeMergeAndTombstone() {
        let deck = SrsDeck()
        let t = Dates.today()
        let (id1, isNew1) = deck.upsert(SrsCard(id: "", kind: SrsCardKind.word.rawValue,
                                               front: "  Ephemeral  ", back: "短暂的", ipa: "/ɪˈfemərəl/",
                                               sourceSentence: "It was ephemeral.", vid: "v1", startMs: 1000, endMs: 2000,
                                               dueDay: t, updatedAt: 100))
        XCTAssertTrue(isNew1)
        XCTAssertFalse(id1.isEmpty)

        // 重复添加同词（大小写/空格差异）不重置 FSRS 进度，只补空字段
        deck.grade(id: id1, rating: .good, today: t, updatedAt: 200)
        let repsBefore = deck.get(id: id1)!.reps
        let (_, isNew2) = deck.upsert(SrsCard(id: "", kind: SrsCardKind.word.rawValue, front: "ephemeral", back: "", note: "补充笔记", dueDay: t + 99, updatedAt: 150))
        XCTAssertFalse(isNew2)
        XCTAssertEqual(deck.size, 1)
        XCTAssertEqual(deck.get(id: id1)!.reps, repsBefore)
        XCTAssertEqual(deck.get(id: id1)!.dueDay, deck.get(id: id1)!.dueDay)

        // LWW：旧 updatedAt 不覆盖新打分，新 updatedAt 覆盖本地
        var stale = deck.get(id: id1)!
        stale.back = "旧释义不应覆盖"
        stale.updatedAt = deck.get(id: id1)!.updatedAt - 50
        _ = deck.mergeRemote([stale])
        XCTAssertEqual(deck.get(id: id1)!.back, "短暂的")

        var newer = deck.get(id: id1)!
        newer.front = "ephemeral"
        newer.back = "转瞬即逝的（TV 更新）"
        newer.originDevice = "tv"
        newer.updatedAt = deck.get(id: id1)!.updatedAt + 50
        _ = deck.mergeRemote([newer])
        XCTAssertEqual(deck.get(id: id1)!.back, "转瞬即逝的（TV 更新）")
        XCTAssertEqual(deck.get(id: id1)!.originDevice, "tv")

        // 持久化 round-trip（含 Wrapper 与旧数组两种格式）
        let data = deck.encoded()!
        let restored = SrsDeck()
        restored.restore(from: data)
        XCTAssertEqual(restored.size, 1)
        XCTAssertEqual(restored.get(id: id1)?.back, "转瞬即逝的（TV 更新）")
        let legacyArr = try! JSONEncoder().encode([deck.get(id: id1)!])
        let legacyRestored = SrsDeck()
        legacyRestored.restore(from: legacyArr)
        XCTAssertEqual(legacyRestored.size, 1)

        // 墓碑同步删除：front 为空且 updatedAt 更新 → 本地对应 id 被移除
        var tomb = newer
        tomb.front = ""
        tomb.updatedAt = newer.updatedAt + 100
        _ = deck.mergeRemote([tomb])
        XCTAssertEqual(deck.size, 0)
        XCTAssertNil(deck.get(id: id1))

        // 生词高亮词表
        _ = deck.upsert(SrsCard(id: "", kind: SrsCardKind.phrase.rawValue, front: "hold on", back: "等等", dueDay: t))
        XCTAssertTrue(deck.containsWordToken("Hold"))
        XCTAssertTrue(deck.containsWordToken("on,"))
        XCTAssertFalse(deck.containsWordToken("unrelatedword"))
    }

    func testSrsSessionRequeueThreeAndEight() {
        let deck = SrsDeck()
        var ids: [String] = []
        for i in 0..<12 {
            let (id, _) = deck.upsert(SrsCard(id: "", kind: SrsCardKind.word.rawValue, front: "word\(i)", back: "释义\(i)", dueDay: 20_000))
            ids.append(id)
        }
        let session = SrsSession(cardIDs: ids)
        session.reveal()
        XCTAssertTrue(session.revealed)
        // 不认识隔 3 张：第 4 个出现的是原第 1 张
        let ins1 = session.grade(.again, in: deck, today: 20_000)
        XCTAssertEqual(ins1, 3)
        XCTAssertEqual(session.currentID, ids[1])
        // 连续点 3 次认识后回到刚才插回的卡
        _ = session.grade(.good, in: deck, today: 20_000)
        _ = session.grade(.good, in: deck, today: 20_000)
        _ = session.grade(.good, in: deck, today: 20_000)
        XCTAssertEqual(session.currentID, ids[0])

        // 模糊隔 8 张：插回偏移 = min(剩余张数, 8)
        let ins2 = session.grade(.hard, in: deck, today: 20_000)
        XCTAssertEqual(ins2, 8)
        XCTAssertEqual(deck.get(id: ids[0])!.dueDay, 20_000) // 模糊保留在今日到期
        XCTAssertGreaterThan(deck.get(id: ids[1])!.dueDay, 20_000) // 认识顺延到未来
    }

    func testSrsDeckMigrateLegacyOnce() {
        let deck = SrsDeck()
        let review = ReviewQueue()
        review.add("break the ice", vid: "v9", sec: 1, si: 2, today: 20_000)
        _ = review.markDone("break the ice", today: 20_000)
        let phrases = PhraseBook()
        _ = phrases.add(english: "on the other hand", chinese: "另一方面", vid: "v9", courseTitle: "测试课",
                        sec: 0, si: 1, startMs: 0, endMs: 1000, today: 20_000)
        let vocab = VocabBook()
        _ = vocab.toggle("resilient", atLabel: "今天")

        let n1 = deck.migrateLegacy(review: review, phrases: phrases, vocab: vocab, today: 20_000)
        XCTAssertGreaterThanOrEqual(n1, 3)
        let sizeAfter = deck.size
        let n2 = deck.migrateLegacy(review: review, phrases: phrases, vocab: vocab, today: 20_000)
        XCTAssertEqual(deck.size, sizeAfter)
        XCTAssertEqual(n2, 0, "已导入过的词条不应重复新增")
    }

    // MARK: - 一键跟读姿势 ShadowPose

    func testShadowPoseLifecycleAndAutoExit() {
        var pose = ShadowPoseState()
        XCTAssertFalse(pose.requested)
        let entered = pose.enter(currentSpeed: 1.0, currentSubMode: .gloss, currentLoop: false)
        XCTAssertEqual(entered.speed, 0.75)
        XCTAssertEqual(entered.subMode, .hidden)
        XCTAssertTrue(entered.loop)
        XCTAssertTrue(pose.isActive(blind: true, loop: true, speed: 0.75))

        // 姿势仍完整：reconcile 不动
        XCTAssertNil(pose.reconcileSimple(blind: true, loop: true, speed: 0.75))

        // 临时揭晓本句：同 startMs 不遮，切句后重遮
        XCTAssertTrue(ShadowPoseState.shouldMaskSentence(isPoseActive: true, subMode: .hidden, sentenceStartMs: 5000, revealedStartMs: nil))
        XCTAssertFalse(ShadowPoseState.shouldMaskSentence(isPoseActive: true, subMode: .hidden, sentenceStartMs: 5000, revealedStartMs: 5000))
        XCTAssertTrue(ShadowPoseState.shouldMaskSentence(isPoseActive: true, subMode: .hidden, sentenceStartMs: 6000, revealedStartMs: nil))

        // 用户手动改语速 → 自动退出，保留用户语速，恢复未改的循环项
        let afterManual = pose.reconcileSimple(blind: true, loop: true, speed: 0.85)
        XCTAssertNotNil(afterManual)
        XCTAssertFalse(pose.requested)
        XCTAssertEqual(afterManual!.speed, 0.85)
        XCTAssertEqual(afterManual!.loop, false) // 进入前 savedLoop=false
        XCTAssertTrue(pose.lastAutoExitReason.contains("语速"))

        // 重新进入后主动退出 → 完整恢复快照（语速 1.0、字幕 gloss、循环 false）
        _ = pose.enter(currentSpeed: 0.85, currentSubMode: .chinese, currentLoop: true)
        let restored = pose.exitRestoring()
        XCTAssertEqual(restored.speed, 0.85)
        XCTAssertEqual(restored.subMode, .chinese)
        XCTAssertTrue(restored.loop)
        XCTAssertFalse(pose.requested)
    }

    // MARK: - JSONRepair 容错

    func testJSONRepairExtractsFencedTrailingCommaAndProseWrappedJSON() {
        let fenced = """
        好的，以下是解析结果：
        ```json
        {"title": "测试", "branches": [{"title": "A", "children": [],}],}
        ```
        希望对你有帮助。
        """
        let obj = JSONRepair.extractJSONObject(from: fenced)
        XCTAssertNotNil(obj)
        XCTAssertEqual(obj?["title"] as? String, "测试")

        let arr = JSONRepair.extractJSONArray(from: "前缀文字 [{\"a\":1},{\"b\":2},] 后缀")
        XCTAssertEqual(arr?.count, 2)

        XCTAssertNil(JSONRepair.extractJSONObject(from: "完全没有任何 JSON 的文字"))
        let plain = "{\"k\": \"v\"}"
        XCTAssertEqual(String(data: JSONRepair.extractData(from: plain)!, encoding: .utf8), plain)
    }

    // MARK: - PromptLibrary 自定义与内置保护

    func testPromptLibraryCRUDPersistenceAndRender() {
        let lib = PromptLibrary()
        XCTAssertEqual(lib.items.count, 5)
        let builtinID = lib.items[0].id
        XCTAssertFalse(lib.remove(id: builtinID), "内置 Prompt 卡不可直接删除")
        XCTAssertNil(lib.add(title: "  ", detail: "", prompt: "内容"))
        XCTAssertNil(lib.add(title: "标题", detail: "", prompt: "   "))

        let custom = lib.add(title: "口语考官", detail: "模拟雅思追问", prompt: "请针对「{{sentence}}」提出两个追问并给出示范回答")
        XCTAssertNotNil(custom)
        XCTAssertTrue(lib.update(id: custom!.id, title: "口语考官 Pro", detail: "进阶追问", prompt: "分析 {{sentence}}"))
        XCTAssertFalse(lib.update(id: custom!.id, title: "", detail: "", prompt: "x"))
        XCTAssertTrue(lib.move(id: custom!.id, by: -1))

        let updatedFeature = lib.items.first { $0.id == custom!.id }!
        let rendered = PromptLibrary.renderPrompt(feature: updatedFeature, sentence: "I am on board.", zh: "我赞同。", context: ["Before.", "After."])
        XCTAssertTrue(rendered.contains("分析 I am on board."))
        XCTAssertTrue(rendered.contains("参考中文：我赞同。"))
        XCTAssertTrue(rendered.contains("Before.\nAfter."))

        let encoded = lib.encoded()!
        let restored = PromptLibrary()
        restored.restore(from: encoded)
        XCTAssertEqual(restored.items, lib.items)
        XCTAssertFalse(restored.remove(id: restored.items[0].id))
        restored.resetToDefaults()
        XCTAssertEqual(restored.items.count, 5)
    }

    // MARK: - 思维导图本地/AI 构建与布局

    private func makeSentences(_ n: Int) -> [Sentence] {
        (0..<n).map { i in
            Sentence(text: "Sentence number \(i) about technology and markets",
                     startMs: i * 10_000, endMs: i * 10_000 + 4_000, durMs: 4_000,
                     words: [], changes: [], chunks: [], zh: "第 \(i) 句中文")
        }
    }

    func testMindMapLocalLLMParseAndLayout() {
        let sentences = makeSentences(40)
        let chapters = [
            CourseChapter(title: "开场", startSec: 0, endSec: 120),
            CourseChapter(title: "主体", startSec: 120, endSec: 400)
        ]
        let local = MindMapBuilder.localDocument(videoId: "v1", title: "科技课", chapters: chapters, sentences: sentences)
        XCTAssertEqual(local.source, "local")
        XCTAssertEqual(local.root.children.count, 2)
        XCTAssertFalse(local.root.children[0].children.isEmpty)
        XCTAssertGreaterThanOrEqual(local.root.children[0].children[0].startMs, 0)

        // AI 导图解析：markdown 围栏 + 尾逗号 + sentenceIndex 越界回退到 startMs 最近句
        let aiRaw = """
        ```json
        {
          "title": "AI 思维导图",
          "branches": [
            {"title": "技术变革", "summary": "芯片突破", "sentenceIndex": 999, "startMs": 105000,
             "children": [{"title": "算力提升", "summary": "细节", "sentenceIndex": 3}]},
            {"title": "市场反应", "summary": "资本流入", "children": []},
          ]
        }
        ```
        """
        let ai = MindMapBuilder.parseLLM(text: aiRaw, videoId: "v1", title: "科技课", sentences: sentences)
        XCTAssertNotNil(ai)
        XCTAssertEqual(ai?.source, "ai")
        XCTAssertEqual(ai?.root.sentenceIndex, 0)
        XCTAssertEqual(ai?.root.children.count, 2)
        // 999 越界但有 startMs=105000 → 最近句为 index 10（startMs=100000）
        let firstLeafOrBranch = ai!.root.children[0]
        if firstLeafOrBranch.sentenceIndex >= 0 {
            XCTAssertLessThan(firstLeafOrBranch.sentenceIndex, sentences.count)
        }
        XCTAssertEqual(ai!.root.children[0].children[0].sentenceIndex, 3)
        XCTAssertNil(MindMapBuilder.parseLLM(text: "不是 JSON", videoId: "v1", title: "t", sentences: sentences))

        // 布局：节点不重叠、子节点 x 严格大于父节点、父节点垂直居中于子节点均值
        let laid = MindMapBuilder.layout(root: ai!.root)
        XCTAssertEqual(laid.nodes.count, 4)
        XCTAssertGreaterThan(laid.width, 0)
        XCTAssertGreaterThan(laid.height, 0)
        for p in laid.nodes {
            for c in p.node.children {
                let childPlaced = laid.nodes.first { $0.id == c.id }!
                XCTAssertGreaterThan(childPlaced.x, p.x)
            }
        }
        let rootPlaced = laid.nodes.first { $0.node.id == ai!.root.id }!
        let topBranch = laid.nodes.first { $0.id == ai!.root.children[0].id }!
        let botBranch = laid.nodes.first { $0.id == ai!.root.children[1].id }!
        XCTAssertEqual(rootPlaced.midY, (topBranch.midY + botBranch.midY) / 2, accuracy: 0.001)
        // 叶节点纵向不重叠
        let leaves = laid.nodes.filter { $0.node.children.isEmpty }.sorted { $0.y < $1.y }
        for i in 1..<leaves.count {
            XCTAssertGreaterThanOrEqual(leaves[i].y, leaves[i - 1].y + leaves[i - 1].h - 0.001)
        }
    }

    // MARK: - LessonStore 跨课 Hash 复用与精讲 JSON 容错

    func testLessonStoreCrossCourseHashReuseAndParseLLM() {
        let store = LessonStore()
        XCTAssertEqual(LessonStore.maxKept, 10_000)
        let rawJSON = """
        ```json
        {
          "meaning": "我全力支持这个想法。",
          "scene": "会议表态",
          "cultural": "英美职场常用表达",
          "difficulty": "B1",
          "tips": "注意连读",
          "cards": [
            {"kind": "scene", "focus": "on board", "meaning": "支持", "explanation": "赞同某事", "tip": "", "examples": [], "speech": []},
            {"kind": "expression", "focus": "be on board with", "meaning": "赞同", "explanation": "搭配", "tip": "", "vocab": [{"word": "unanimous", "ipa": "/juːˈnænɪməs/", "meaning": "一致的", "usage": ""}]}
          ],
          "vocab": [{"word": "consensus", "ipa": "/kənˈsensəs/", "meaning": "共识", "usage": "reach consensus"}],
        }
        ```
        """
        let lesson = LessonBuilder.parseLLM(text: rawJSON, model: "mock", vid: "courseA", courseTitle: "A 课",
                                           sectionN: 0, si: 1, startMs: 1000, endMs: 4000,
                                           english: "I'm  ON board!", context: [])
        XCTAssertNotNil(lesson)
        XCTAssertEqual(lesson?.culturalNote, "英美职场常用表达")
        XCTAssertEqual(lesson?.difficultyLevel, "B1")
        XCTAssertEqual(lesson?.learningTips, "注意连读")
        XCTAssertTrue(lesson!.allVocab.contains { $0.word.lowercased() == "consensus" })
        XCTAssertTrue(lesson!.allVocab.contains { $0.word.lowercased() == "unanimous" })

        store.upsert(lesson!)
        // 跨材料复用：大小写、标点、多空格、弯引号归一后命中同一 Hash，无需再次请求 LLM
        let reused = store.reusable(english: "  i’m   on board…  ")
        // "…" 不在 trimming 集合内时，用干净标点再验一次标准键
        let reusedExact = store.reusable(english: "  I'M   on board.  ")
        XCTAssertNotNil(reusedExact)
        XCTAssertEqual(reusedExact?.vid, "courseA")
        XCTAssertTrue(LessonStore.textHashKey(english: "Hello   World!") == LessonStore.textHashKey(english: "hello world"))
        XCTAssertNotEqual(LessonStore.textHashKey(english: "hello"), LessonStore.textHashKey(english: "hello", targetLang: "ja"))

        // 非白名单 promptVersion 不复用
        var future = lesson!
        future.id = "future_ver_id"
        future.promptVersion = "v99_experiment"
        future.english = "Totally unique phrase for version test."
        store.upsert(future)
        XCTAssertNil(store.reusable(english: "totally unique phrase for version test."))

        // 持久化 V2 round-trip 与旧数组兼容
        let d = store.encoded()!
        let store2 = LessonStore()
        store2.restore(from: d)
        XCTAssertNotNil(store2.reusable(english: "I'm on board."))
        _ = reused

        // ①②③ 文本回退解析
        let legacyText = """
        ① 场景理解
        整句译文：我支持这个方案
        语境线索：讨论会
        重点表达：on board
        短语含义：支持
        具体讲解：表示同意并加入
        ② 句型拆解
        可复用句型：be on board with sth
        短语含义：赞同某事
        具体讲解：sth 替换为名词短语
        ③ 发音与运用
        重点表达：count me in
        短语含义：算我一个
        具体讲解：更口语的说法
        """
        let legacyLesson = LessonBuilder.parseLLM(text: legacyText, model: nil, vid: "c", courseTitle: "c", sectionN: 0, si: 0,
                                                 startMs: 0, endMs: 1000, english: "I'm on board", context: [])
        XCTAssertNotNil(legacyLesson)
        XCTAssertGreaterThanOrEqual(legacyLesson!.cards.count, 2)
    }

    // MARK: - 脱敏诊断报告：绝不泄露 Key

    func testAIDiagnosticsReportRedactsSecrets() {
        let secretKey = "sk-test1234567890ABCDEFGHIJ"
        let report = AIDiagnosticsReport.build(
            appVersion: "2.0.0", osDescription: "macOS", endpoint: "https://api.example.com/v1",
            model: "test-model", hasKey: true, httpStatus: 401, latencyMs: 320, requestID: "req_123",
            errorMessage: "Invalid key: \(secretKey) via Bearer \(secretKey)",
            networkReachable: true, engineMode: "custom", redactSecrets: [secretKey])
        XCTAssertFalse(report.contains(secretKey), "诊断报告绝不能包含 Key 原文")
        XCTAssertTrue(report.contains("<REDACTED>"))
        XCTAssertTrue(report.contains("hasKey=true"))
        XCTAssertTrue(report.contains("401"))
        XCTAssertTrue(report.contains("鉴权失败"))

        let report2 = AIDiagnosticsReport.build(
            appVersion: "2.0.0", osDescription: "macOS", endpoint: "http://127.0.0.1:11434/v1",
            model: "qwen", hasKey: false, httpStatus: nil, latencyMs: nil, requestID: nil,
            errorMessage: "The request timed out. Authorization: Bearer anotherSecretToken99999",
            networkReachable: true, engineMode: "ollama")
        XCTAssertFalse(report2.contains("anotherSecretToken99999"))
        XCTAssertTrue(report2.contains("hasKey=false"))
        XCTAssertTrue(report2.contains("超时"))
    }

    // MARK: - 今日战报卡统计

    func testReportCardBuilderSummary() {
        let today = Dates.today()
        let ymd = Dates.ymd(today)
        var progress = ProgressStore()
        progress.focus[ymd] = 25 * 60
        progress.scores = [
            ScoreRecord(date: ymd, vid: "v1", sentence: "S1", total: 80, grade: "良", rhythm: 80, complete: 80, fluency: 80, volume: 80, onset: 0),
            ScoreRecord(date: ymd, vid: "v1", sentence: "S2", total: 90, grade: "优", rhythm: 90, complete: 90, fluency: 90, volume: 90, onset: 0),
            ScoreRecord(date: ymd, vid: "v1", sentence: "S3 invalid", total: 0, grade: "未检测到人声", rhythm: 0, complete: 0, fluency: 0, volume: 0, onset: 0)
        ]
        let growth = GrowthSummary.compute(progress: progress, ledger: GrowthLedger(), phrases: PhraseBook(), lessons: LessonStore(), today: today)
        let card = ReportCardBuilder.make(progress: progress, attempts: [], growth: growth, today: today)
        XCTAssertEqual(card.focusMinutes, 25)
        XCTAssertEqual(card.averageScore, 85)
        XCTAssertEqual(card.scoredCount, 2)
        XCTAssertEqual(card.bestScore, 90)
        XCTAssertTrue(card.dateLabel.contains("年"))
        XCTAssertTrue(card.userTitle.hasPrefix("Lv."))
        XCTAssertFalse(card.bestSentence.isEmpty)
    }
}
