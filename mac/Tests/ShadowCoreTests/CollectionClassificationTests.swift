import XCTest
@testable import ShadowCore

final class CollectionClassificationTests: XCTestCase {
    func testWordsAndPhrasesUseOneConsistentClassificationRule() {
        XCTAssertEqual(SrsCardKind.classify(front: "perseverance"), .word)
        XCTAssertEqual(SrsCardKind.classify(front: "  grit  "), .word)
        XCTAssertEqual(SrsCardKind.classify(front: "don't"), .word)
        XCTAssertEqual(SrsCardKind.classify(front: ""), .word)
        XCTAssertEqual(SrsCardKind.classify(front: "look forward to"), .phrase)
        XCTAssertEqual(SrsCardKind.classify(front: "hold\nthe   line"), .phrase)
    }
}
