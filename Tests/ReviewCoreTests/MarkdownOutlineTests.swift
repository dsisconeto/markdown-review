import Foundation
import XCTest
@testable import ReviewCore

final class MarkdownOutlineTests: XCTestCase {
    func testSectionsFollowRenderedHeadingsAndUseDistinctAnchors() throws {
        let source = """
        ---
        name: outline
        ---
        # Primeiro **título**

        Detalhes
        --------

        ```markdown
        # Exemplo de sintaxe
        ```

        ## Detalhes

        #### ~~Mais~~ [`detalhes`](https://example.com)
        """
        let document = try makeDocument(source, format: .markdown)
        let sections = document.sections

        XCTAssertEqual(sections.map(\.title), ["Primeiro título", "Detalhes", "Detalhes", "Mais detalhes"])
        XCTAssertEqual(sections.map(\.level), [1, 2, 2, 4])
        XCTAssertEqual(Set(sections.map(\.id)).count, sections.count)
        for section in sections {
            XCTAssertTrue(document.html.contains("<h\(section.level) id=\"\(section.id)\""))
        }
        let anchors = sections.map { CanvasTarget(id: $0.id, selection: nil) }
        XCTAssertEqual(document.resolve(anchors).map(\.sourceRange.start.line), [4, 6, 13, 15])
    }

    func testDocumentsWithoutRenderedHeadingsHaveNoSections() throws {
        XCTAssertTrue(try makeDocument("Um parágrafo.", format: .markdown).sections.isEmpty)
        XCTAssertTrue(try makeDocument("# Texto literal", format: .text).sections.isEmpty)
        XCTAssertTrue(try makeDocument("# Comentário", format: .code).sections.isEmpty)
    }

    private func makeDocument(_ source: String, format: ReviewInput.Format) throws -> MarkdownDocument {
        let snapshot = try ReviewSnapshot(url: URL(fileURLWithPath: "/outline.md"), bytes: Data(source.utf8),
                                          inlineTitle: nil, format: format, language: nil, firstLine: nil,
                                          imageByteLimit: 0, resolve: { _ in nil })
        return try MarkdownDocument(snapshot: snapshot)
    }
}
