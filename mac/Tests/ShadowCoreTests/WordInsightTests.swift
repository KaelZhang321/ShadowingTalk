import XCTest
@testable import ShadowCore

/// snapper 词典迁移整合测试：系统词典、词根引擎、统一聚合、DeepL/Google 纯函数解析。
final class WordInsightTests: XCTestCase {

    // MARK: - 系统词典（本机 Oxford 英汉双解可用时断言结构，未装词典的机器只验证不崩溃）

    func testSystemDictionaryDefinitionAndFormatter() throws {
        guard let raw = SystemDictionary.definition(for: "education") else {
            XCTAssertNil(SystemDictionary.formattedEntry(for: "education"))
            return
        }
        XCTAssertTrue(raw.contains("education"))
        let entry = try XCTUnwrap(DictionaryDefinitionFormatter.parse(raw))
        XCTAssertEqual(entry.headword, "education")
        XCTAssertNotNil(entry.phonetics)
        XCTAssertFalse(entry.senses.isEmpty)
        XCTAssertTrue(entry.senses.contains { $0.coreMeaning.contains("教育") })
        XCTAssertFalse(entry.conciseMeaning.isEmpty)
        XCTAssertTrue(SystemDictionary.containsHanScript(entry.conciseMeaning))
        // 释义行不允许残留拼音（避免把拼音当成中文释义展示）
        XCTAssertFalse(entry.conciseMeaning.contains("jiàoyù"))
        let examples = entry.senses.flatMap(\.examples)
        if let first = examples.first {
            XCTAssertFalse(first.english.isEmpty)
            XCTAssertNotNil(first.chinese)
        }
    }

    func testSystemDictionaryLemmaAndLexicalClass() {
        XCTAssertEqual(SystemDictionary.lemma(of: "schools"), "school")
        XCTAssertEqual(SystemDictionary.lemma(of: "studies"), "study")
        XCTAssertEqual(SystemDictionary.lexicalClass(of: "education"), "noun")
        XCTAssertTrue(SystemDictionary.lemma(of: "  ").isEmpty)
    }

    // MARK: - snapper 词根词缀与关联词引擎

    func testMorphologyPredictFamily() throws {
        let analysis = try XCTUnwrap(WordMorphologyEngine.analyze("predict"))
        XCTAssertEqual(analysis.rootLabel, "dict / dic（说、断言）")
        XCTAssertEqual(analysis.parts.map(\.kind), [.prefix, .root])
        XCTAssertEqual(analysis.parts.map(\.text), ["pre-", "dict"])
        let related = analysis.relatedWords.map(\.word)
        XCTAssertTrue(related.contains("prediction"))
        XCTAssertTrue(related.contains("dictionary"))
        XCTAssertFalse(related.contains("predict"))
    }

    func testMorphologyPrefixWrappingCuratedMember() throws {
        let analysis = try XCTUnwrap(WordMorphologyEngine.analyze("inconsistent"))
        XCTAssertEqual(analysis.parts.first?.kind, .prefix)
        XCTAssertEqual(analysis.parts.first?.text, "in-")
        XCTAssertTrue(analysis.parts.count >= 2)
    }

    func testMorphologyAffixDecompositionAndSavedRelated() {
        let saved = [SavedGloss(term: "prediction", meaning: "预测"),
                     SavedGloss(term: "predictable", meaning: "可预测的")]
        let analysis = WordMorphologyEngine.analyze("predicting", lemma: "predict", savedVocabulary: saved)
        XCTAssertNotNil(analysis)
        XCTAssertNil(WordMorphologyEngine.analyze("as"))
        XCTAssertNil(WordMorphologyEngine.analyze("你好"))
    }

    func testSupplementalLexiconProvidesIPAAndGloss() {
        XCTAssertEqual(SupplementalLexicon.ipa(for: "hesitate"), "ˈhezɪteɪt")
        XCTAssertEqual(SupplementalLexicon.gloss(for: "reservation")?.zh, "预订、预约")
        XCTAssertNil(SupplementalLexicon.ipa(for: "zzzzqq"))
        XCTAssertGreaterThanOrEqual(SupplementalLexicon.ipaCount, 36)
        XCTAssertEqual(SupplementalLexicon.glossaryCount, 22)
    }

    // MARK: - 统一聚合

    func testInsightUsesAnkiDeckFirst() {
        let deck = Deck.loadBundled()
        let insight = WordInsightBuilder.build(deck: deck, raw: "education")
        XCTAssertEqual(insight.meaningSource, .anki)
        XCTAssertTrue(insight.primaryMeaning.contains("教育"))
        XCTAssertFalse(insight.ipa.isEmpty)
        XCTAssertFalse(insight.combinedMorphemes.isEmpty)
        XCTAssertNotNil(insight.formatted)
    }

    func testInsightFallsBackToSupplementalGloss() {
        let deck = Deck.loadBundled()
        let insight = WordInsightBuilder.build(deck: deck, raw: "hesitate")
        XCTAssertEqual(insight.meaningSource, .supplemental)
        XCTAssertEqual(insight.primaryMeaning, "犹豫、迟疑")
        XCTAssertEqual(insight.ipa, "ˈhezɪteɪt")
        XCTAssertNotNil(insight.formatted)
    }

    func testInsightPredictMergesRootsAndRelatedWords() {
        let insight = WordInsightBuilder.build(deck: Deck.loadBundled(), raw: "predict")
        XCTAssertEqual(insight.combinedMorphemes.map(\.text), ["pre-", "dict"])
        XCTAssertTrue(insight.relatedWords.contains { $0.word == "prediction" })
        let context = insight.aiContext()
        XCTAssertTrue(context.contains("词根词缀拆解：pre-(提前) + dict(说)"))
        XCTAssertTrue(context.contains("同根/关联词："))
        if insight.formatted != nil {
            XCTAssertTrue(context.contains("macOS 系统词典"))
        }
    }

    func testInsightUnknownWordDoesNotCrash() {
        let insight = WordInsightBuilder.build(deck: Deck.loadBundled(), raw: "zzzzqq")
        XCTAssertEqual(insight.meaningSource, .unavailable)
        XCTAssertTrue(insight.primaryMeaning.isEmpty)
        let translated = insight.applying(OnlineTranslation(provider: .google, text: "测试词"))
        XCTAssertEqual(translated.primaryMeaning, "测试词")
        XCTAssertEqual(translated.meaningSource, .google)
    }

    func testOnlineTranslationDoesNotOverrideLocalMeaning() {
        var insight = WordInsightBuilder.build(deck: Deck.loadBundled(), raw: "hesitate")
        insight = insight.applying(OnlineTranslation(provider: .deepl, text: "犹豫"))
        XCTAssertEqual(insight.meaningSource, .supplemental)
        XCTAssertEqual(insight.primaryMeaning, "犹豫、迟疑")
        XCTAssertEqual(insight.onlineTranslation?.provider, .deepl)
        XCTAssertTrue(insight.aiContext().contains("DeepL 翻译：犹豫"))
    }

    // MARK: - DeepL / Google 纯函数（不联网）

    func testDeepLEndpointAndRequest() throws {
        XCTAssertEqual(DeepLTranslator.endpoint(forAPIKey: "abc:fx"), "https://api-free.deepl.com/v2/translate")
        XCTAssertEqual(DeepLTranslator.endpoint(forAPIKey: "abc"), "https://api.deepl.com/v2/translate")
        let request = try DeepLTranslator.makeRequest(text: "resilient", apiKey: "abc:fx")
        XCTAssertEqual(request.httpMethod, "POST")
        let body = String(data: try XCTUnwrap(request.httpBody), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("auth_key=abc"))
        XCTAssertTrue(body.contains("fx"))
        XCTAssertTrue(body.contains("target_lang=ZH"))
        XCTAssertTrue(body.contains("text=resilient"))
    }

    func testDeepLParsesTranslationAndError() throws {
        let ok = #"{"translations":[{"text":"有韧性的"}]}"#.data(using: .utf8)!
        XCTAssertEqual(try DeepLTranslator.parse(ok), "有韧性的")
        let bad = #"{"message":"Authorization failed"}"#.data(using: .utf8)!
        XCTAssertThrowsError(try DeepLTranslator.parse(bad)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Authorization failed"))
        }
    }

    func testGoogleRequestAndParse() throws {
        let request = try GoogleTranslator.makeRequest(text: "look forward to")
        let url = try XCTUnwrap(request.url).absoluteString
        XCTAssertTrue(url.contains("client=gtx"))
        XCTAssertTrue(url.contains("tl=zh-CN"))
        XCTAssertTrue(url.contains("look%20forward%20to"))
        let payload = #"[[["期待","look forward to",null,null,10],["盼望","look forward to"]],null,"en"]"#
        XCTAssertEqual(try GoogleTranslator.parse(Data(payload.utf8)), "期待盼望")
        XCTAssertThrowsError(try GoogleTranslator.parse(Data("null".utf8)))
    }
}
