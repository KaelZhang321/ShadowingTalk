import XCTest
@testable import ShadowCore

final class SpeechPolicyTests: XCTestCase {
    func testRouting() {
        XCTAssertNil(SpeechPolicy.systemLanguage(text: "Hello", language: "en"))
        XCTAssertEqual(SpeechPolicy.systemLanguage(text: "Hello 你好", language: "en"), "zh-CN")
        XCTAssertEqual(SpeechPolicy.systemLanguage(text: "提示", language: "zh"), "zh-CN")
        XCTAssertEqual(SpeechPolicy.systemLanguage(text: "かな", language: "en"), "ja-JP")
    }
    func testReplacementRejectsOldCompletion() {
        var identity = SpeechRequestIdentity()
        let old = identity.current
        let new = identity.invalidate()
        XCTAssertFalse(identity.accepts(old))
        XCTAssertTrue(identity.accepts(new))
        identity.invalidate()
        XCTAssertFalse(identity.accepts(new))
    }
}
