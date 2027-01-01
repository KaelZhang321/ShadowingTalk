import XCTest
@testable import ShadowCore

final class TranslationAndRevisionTests: XCTestCase {

    // MARK: Translation request builders (direction aware)

    func testGoogleRequestSupportsZhToEnDirection() throws {
        let request = try GoogleTranslator.makeRequest(text: "你好", sourceLanguage: "zh-CN", targetLanguage: "en")
        let url = try XCTUnwrap(request.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["sl"], "zh-CN")
        XCTAssertEqual(items["tl"], "en")
        XCTAssertEqual(items["q"], "你好")
    }

    func testGoogleRequestDefaultsKeepEnToZh() throws {
        let request = try GoogleTranslator.makeRequest(text: "hello")
        let components = try XCTUnwrap(URLComponents(url: request.url ?? URL(string: "about:blank")!, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["sl"], "en")
        XCTAssertEqual(items["tl"], "zh-CN")
    }

    func testDeepLRequestCarriesDirectionAndEndpoint() throws {
        let request = try DeepLTranslator.makeRequest(text: "你好", apiKey: "key:fx", sourceLang: "ZH", targetLang: "EN-US")
        XCTAssertEqual(request.url?.host, "api-free.deepl.com")
        let body = String(data: try XCTUnwrap(request.httpBody), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("source_lang=ZH"))
        XCTAssertTrue(body.contains("target_lang=EN-US"))
        XCTAssertTrue(body.contains("auth_key=key%3Afx") || body.contains("auth_key=key:fx"))
    }

    func testLanguagePairDirectionHelpers() {
        XCTAssertEqual(LanguagePair.enToZh.googleSource, "en")
        XCTAssertEqual(LanguagePair.enToZh.googleTarget, "zh-CN")
        XCTAssertEqual(LanguagePair.zhToEn.googleSource, "zh-CN")
        XCTAssertEqual(LanguagePair.zhToEn.googleTarget, "en")
        XCTAssertEqual(LanguagePair.enToZh.deepLSource, "EN")
        XCTAssertEqual(LanguagePair.enToZh.deepLTarget, "ZH")
        XCTAssertEqual(LanguagePair.zhToEn.deepLSource, "ZH")
        XCTAssertEqual(LanguagePair.zhToEn.deepLTarget, "EN-US")
    }

    func testLanguagePairAutoDetection() {
        XCTAssertEqual(LanguagePair.detect(for: "Hello world"), .enToZh)
        XCTAssertEqual(LanguagePair.detect(for: "这是一段中文"), .zhToEn)
        XCTAssertEqual(LanguagePair.detect(for: "在 macOS 上学习"), .zhToEn)
    }

    // MARK: Sentence analyzer

    func testSentenceAnalyzerExtractsKeywordsAndStructures() {
        var lookedUp: [String] = []
        let analysis = SentenceAnalyzer.analyze(
            sentence: "Although it was raining, she decided to walk to school because the bus was late."
        ) { word in
            lookedUp.append(word)
            return word == "decided" ? "决定" : nil
        }
        XCTAssertGreaterThan(analysis.wordCount, 8)
        XCTAssertFalse(analysis.tone.isEmpty)
        XCTAssertFalse(analysis.clauseHint.isEmpty)
        XCTAssertFalse(analysis.structures.isEmpty)
        XCTAssertTrue(analysis.keywords.contains { $0.word == "decided" })
        XCTAssertTrue(analysis.keywords.contains { $0.word == "decided" && $0.meaning == "决定" })
        XCTAssertTrue(lookedUp.contains("decided"))
    }

    func testSentenceAnalyzerHandlesEmptyInput() {
        let analysis = SentenceAnalyzer.analyze(sentence: "   ")
        XCTAssertEqual(analysis.wordCount, 0)
        XCTAssertTrue(analysis.keywords.isEmpty)
        XCTAssertTrue(analysis.structures.isEmpty)
    }

    // MARK: Revision engine + Harper FFI

    func testLocalGrammarSupplementFixesCapitalizationAndTense() {
        let text = "i am happy last year."
        let issues = RevisionEngine.localGrammarSupplement(text: text)
        XCTAssertTrue(issues.contains { $0.ruleID == "LEXIFLOW_CAP_I" })
        XCTAssertTrue(issues.contains { $0.ruleID == "LEXIFLOW_PAST_TENSE_BE" })
        let corrected = RevisionEngine.applyAll(issues: issues, to: text)
        XCTAssertTrue(corrected.hasPrefix("I"))
        XCTAssertTrue(corrected.contains("was"))
    }

    func testRevisionEngineApplySingleIssue() {
        let text = "She don't like it."
        let issue = RevisionIssue(
            id: "test", offset: 4, length: 5, originalText: "don't",
            category: .grammar, message: "主谓一致", shortMessage: "主谓一致",
            replacements: ["doesn't"], ruleID: "test.rule", source: .harperLocal
        )
        XCTAssertEqual(RevisionEngine.apply(issue: issue, replacement: "doesn't", to: text), "She doesn't like it.")
    }

    func testRevisionEngineMergePrefersLanguageToolOnOverlap() {
        let harper = RevisionIssue(id: "h", offset: 4, length: 5, originalText: "don't",
                                   category: .grammar, message: "h", replacements: ["doesn't"],
                                   ruleID: "h", source: .harperLocal)
        let lt = RevisionIssue(id: "l", offset: 4, length: 5, originalText: "don't",
                               category: .grammar, message: "l", replacements: ["does not"],
                               ruleID: "l", source: .languageTool)
        let merged = RevisionEngine.mergeIssues([[harper], [lt]])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.source, .languageTool)
        XCTAssertEqual(merged.first?.replacements, ["does not"])
    }

    func testHarperLocalClientFindsTypoOffline() {
        let result = HarperLocalClient.check(text: "I recieve teh message.", language: "en-US")
        XCTAssertTrue(result.activeSources.contains(.harperLocal))
        XCTAssertFalse(result.issues.isEmpty)
        let corrected = RevisionEngine.applyAll(issues: result.issues, to: "I recieve teh message.")
        XCTAssertNotEqual(corrected, "I recieve teh message.")
    }

    // MARK: LanguageTool parsing

    func testLanguageToolParseResponseMapsIssue() throws {
        let json = """
        {"matches":[{"offset":4,"length":5,"message":"Possible agreement error","shortMessage":"Agreement","replacements":[{"value":"doesn't"}],"rule":{"id":"EN_AGREEMENT","issueType":"grammar","category":{"id":"GRAMMAR"}}}]}
        """
        let issues = try LanguageToolClient.parseResponse(Data(json.utf8), originalText: "She don't like it.")
        XCTAssertEqual(issues.count, 1)
        let issue = try XCTUnwrap(issues.first)
        XCTAssertEqual(issue.offset, 4)
        XCTAssertEqual(issue.length, 5)
        XCTAssertEqual(issue.originalText, "don't")
        XCTAssertEqual(issue.replacements, ["doesn't"])
        XCTAssertEqual(issue.source, .languageTool)
        XCTAssertEqual(issue.category, .grammar)
    }

    // MARK: Selection capture helpers

    func testContextSentenceExpandsToSentenceAroundSelection() {
        let full = "Hello world. This is a test. Another sentence."
        let selection = (full as NSString).range(of: "test")
        let sentence = ContextSentence.sentenceAround(selection: selection, in: full)
        XCTAssertEqual(sentence, "This is a test.")
    }

    func testPasswordManagerGuardExcludesKnownApps() {
        XCTAssertTrue(PasswordManagerGuard.isExcluded(bundleID: "com.1password.1password"))
        XCTAssertTrue(PasswordManagerGuard.isExcluded(bundleID: "com.apple.Passwords"))
        XCTAssertFalse(PasswordManagerGuard.isExcluded(bundleID: "com.apple.Safari"))
    }

    func testCaptureErrorMessageIsLocalized() {
        XCTAssertFalse(CaptureError.accessibilityNotTrusted.message.isEmpty)
        XCTAssertTrue(CaptureError.accessibilityNotTrusted.message.contains("辅助功能"))
    }
}
