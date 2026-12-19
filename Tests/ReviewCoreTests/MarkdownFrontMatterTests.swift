import Foundation
import XCTest
@testable import ReviewCore

final class MarkdownFrontMatterTests: XCTestCase {
    func testFrontMatterPreservesYAMLAndOriginalSourceRanges() throws {
        let header = ["---", "name: release", "description: |", "  Check <tag> & build.", "  ---", "---"]
            .joined(separator: "\r\n")
        let body = "# Release\r\n\r\n3. Verify `artifact.dmg`."
        let source = header + "\r\n" + body
        let document = try makeDocument(source)

        XCTAssertTrue(document.html.contains(#"data-kind="frontMatter" data-source-line="1""#))
        XCTAssertTrue(document.html.contains(#"data-syntax="yaml">name: release"#))
        XCTAssertTrue(document.html.contains("  Check &lt;tag&gt; &amp; build."))
        XCTAssertTrue(document.html.contains(#"<ol start="3">"#))
        XCTAssertEqual(document.identity.sha256, DocumentIdentity(path: "/SKILL.md", bytes: Data(source.utf8)).sha256)

        let anchors = ["a0", "a1", "a2"].map { CanvasTarget(id: $0, selection: nil) }
        let targets = document.resolve(anchors)
        XCTAssertEqual(targets.map(\.sourceExcerpt), [header, "# Release", "Verify `artifact.dmg`."])
        XCTAssertEqual(targets.map(\.sourceRange.start.line), [1, 7, 9])
        XCTAssertEqual(targets.first?.sourceRange.end, .init(line: 6, column: 4))
    }

    func testOrdinaryMarkdownKeepsItsSeparatorAndSetextHeading() throws {
        let document = try makeDocument("---\nA plain heading\n---\n")
        XCTAssertFalse(document.html.contains("frontMatter"))
        XCTAssertTrue(document.html.contains(#"data-kind="separator""#))
        XCTAssertTrue(document.html.contains(#"data-kind="heading" data-source-line="2""#))
    }

    func testUnclosedFrontMatterAndPlainTextRemainVisible() throws {
        let unclosed = try makeDocument("---\nname: release\n")
        XCTAssertFalse(unclosed.html.contains("frontMatter"))
        XCTAssertTrue(unclosed.html.contains("name: release"))

        let plain = try makeDocument("---\nname: release\n---", format: .text)
        XCTAssertFalse(plain.html.contains("frontMatter"))
        XCTAssertEqual(plain.resolve([CanvasTarget(id: "a2", selection: nil)]).first?.sourceExcerpt, "---")
    }

    private func makeDocument(_ source: String, format: ReviewInput.Format = .markdown) throws -> MarkdownDocument {
        let snapshot = try ReviewSnapshot(url: URL(fileURLWithPath: "/SKILL.md"), bytes: Data(source.utf8),
                                          inlineTitle: nil, format: format, language: nil, firstLine: nil,
                                          imageByteLimit: 0, resolve: { _ in nil })
        return try MarkdownDocument(snapshot: snapshot)
    }
}
