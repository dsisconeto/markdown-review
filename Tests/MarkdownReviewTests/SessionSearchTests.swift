import XCTest
@testable import MarkdownReview
@testable import ReviewCore

final class SessionSearchTests: XCTestCase {
    @MainActor
    func testScopeFollowsTreeAndKeepsSelectionAcrossRoles() async throws {
        let session = try makeSession()
        let search = session.search
        search.open()
        search.setQuery("download", session: session)
        let request = try XCTUnwrap(search.indexRequest)
        search.receiveIndex([["download", "download"], ["download"], ["download"], ["other"]],
                            requestID: request.id, session: session)
        search.move(1, in: session)
        let activeMatch = search.selected

        search.setScope(.allFiles, session: session)
        XCTAssertEqual(search.selected, activeMatch)
        XCTAssertEqual(search.results.map(\.file), [
            "/fixtures/first/plano.md", "/fixtures/first/plano.md", "/fixtures/second/plano.md", "/fixtures/info.md"
        ])
        XCTAssertEqual(search.fileLabel(in: session), "/fixtures/first/plano.md")
        search.move(1, in: session)
        XCTAssertEqual(session.activeFile?.role, .reference)
        XCTAssertEqual(search.fileLabel(in: session), "/fixtures/second/plano.md")

        search.setScope(.currentFile, session: session)
        XCTAssertEqual(search.selection, 0)
        XCTAssertEqual(search.results.count, 1)
        search.setScope(.allFiles, session: session)
        session.activeFile = session.allFiles.last
        XCTAssertNil(search.selection)
        XCTAssertEqual(session.activeFile?.id, "/fixtures/third/guia.md")
        search.move(-1, in: session)
        XCTAssertEqual(session.activeFile?.role, .reading)
        search.move(1, in: session)
        XCTAssertEqual(session.activeFile?.id, "/fixtures/first/plano.md")
    }

    @MainActor
    func testLatestQueryWinsAndLiveInvalidationRejectsAnOldIndex() async throws {
        let session = try makeSession()
        let search = session.search
        search.open()
        search.setQuery("obsolete", session: session)
        let initial = try XCTUnwrap(search.indexRequest)
        search.setQuery("new", session: session)
        search.receiveIndex([["new and obsolete", "new"], [], [], []], requestID: initial.id, session: session)
        XCTAssertEqual(search.results.count, 2)
        search.documentsChanged(in: session)
        let updated = try XCTUnwrap(search.indexRequest)
        search.receiveIndex([["new"], [], [], []], requestID: initial.id, session: session)
        XCTAssertTrue(search.results.isEmpty)
        search.receiveIndex([["gone"], [], [], []], requestID: updated.id, session: session)
        XCTAssertTrue(search.results.isEmpty)
        XCTAssertEqual(search.query, "new")

        search.close()
        search.open()
        XCTAssertEqual(search.query, "")
        XCTAssertEqual(search.scope, .currentFile)
    }

    @MainActor
    private func makeSession() throws -> ReviewSession {
        let plan = try document("/fixtures/first/plano.md")
        let reading = try document("/fixtures/info.md")
        let reference = try document("/fixtures/second/plano.md")
        let third = try document("/fixtures/third/guia.md")
        return ReviewSession(documents: [plan], reading: [reading], references: [reference, third],
                             responseURL: nil, codeReview: false, interaction: nil)
    }

    private func document(_ path: String) throws -> MarkdownDocument {
        let snapshot = try ReviewSnapshot(url: URL(fileURLWithPath: path), bytes: Data("fixture".utf8),
                                          inlineTitle: nil, format: .markdown, language: nil, firstLine: nil,
                                          imageByteLimit: 0, resolve: { _ in nil })
        return try MarkdownDocument(snapshot: snapshot)
    }
}
