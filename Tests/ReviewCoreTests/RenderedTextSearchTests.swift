import XCTest
@testable import ReviewCore

final class RenderedTextSearchTests: XCTestCase {
    func testCaseAndCanonicalEquivalencePreserveAccentsAndUTF16Offsets() {
        let text = "🚀 Revisão revisa\u{0303}o"
        let result = RenderedTextSearch.matches("REVISÃO", in: [text])
        XCTAssertEqual(result.map(\.startUTF16), [3, 11])
        XCTAssertEqual(result.map(\.endUTF16), [10, 19])
        XCTAssertTrue(RenderedTextSearch.matches("revisao", in: [text]).isEmpty)
    }

    func testLiteralNonoverlappingMatchesFollowBlockOrder() {
        let blocks = ["nothing", "aaaa ...", "AA ... aa"]
        let matches = RenderedTextSearch.matches("aa", in: blocks)
        XCTAssertEqual(matches.map(\.block), [1, 1, 2, 2])
        XCTAssertEqual(matches.map(\.startUTF16), [0, 2, 0, 7])
        XCTAssertEqual(RenderedTextSearch.matches("...", in: blocks).count, 2)
        XCTAssertTrue(RenderedTextSearch.matches("", in: blocks).isEmpty)
    }
}
