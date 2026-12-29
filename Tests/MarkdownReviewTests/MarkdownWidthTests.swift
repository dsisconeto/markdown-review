import AppKit
import XCTest
@testable import MarkdownReview
@testable import ReviewCore

final class MarkdownWidthTests: XCTestCase {
    @MainActor
    func testDocumentReviewClampsInteractiveResizeAfterLayout() throws {
        _ = NSApplication.shared
        let file = try makeDocument("/fixtures/plan.md", format: .markdown, contents: "# Plano\n\nTexto.")
        let session = ReviewSession(
            documents: [file], reading: [], references: [],
            responseURL: nil, codeReview: false, interaction: nil
        )
        let controller = ReviewWindow(session: session, open: {})
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        let delegate = try XCTUnwrap(window.delegate)
        XCTAssertTrue(delegate === controller)
        XCTAssertEqual(delegate.windowWillResize?(window, to: NSSize(width: 646, height: 304)),
                       NSSize(width: 795, height: 490))
        session.feedbackSidebarVisible.toggle()
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(delegate.windowWillResize?(window, to: NSSize(width: 1280, height: 33)),
                       NSSize(width: 1280, height: 490))
        XCTAssertEqual(delegate.windowWillResize?(window, to: NSSize(width: 900, height: 600)),
                       NSSize(width: 900, height: 600))
    }

    func testWidthModeLabelsAndSymbols() {
        var mode: MarkdownWidthMode = .reading
        XCTAssertEqual(mode.nextActionTitle, "Largura total")
        XCTAssertEqual(mode.nextActionSymbol, "arrow.down.left.and.arrow.up.right")
        XCTAssertNotNil(NSImage(systemSymbolName: mode.nextActionSymbol, accessibilityDescription: nil))

        mode.toggle()
        XCTAssertEqual(mode, .full)
        XCTAssertEqual(mode.nextActionTitle, "Largura de leitura")
        XCTAssertEqual(mode.nextActionSymbol, "arrow.up.right.and.arrow.down.left")
        XCTAssertNotNil(NSImage(systemSymbolName: mode.nextActionSymbol, accessibilityDescription: nil))

        mode.toggle()
        XCTAssertEqual(mode, .reading)
        XCTAssertEqual(mode.nextActionTitle, "Largura total")
    }

    @MainActor
    func testWidthPersistsAcrossMarkdownDocumentsAndResetsAcrossSessions() throws {
        let primary = try makeDocument("/fixtures/entregas.md", format: .markdown, contents: "# Entregas\n\nTexto.")
        let reading = try makeDocument("/fixtures/guia.md", format: .markdown, contents: "# Guia\n\nLeitura.")
        let markdownRef = try makeDocument("/fixtures/ref.md", format: .markdown, contents: "# Ref\n\nReferência.")
        let codeRef = try makeDocument("/fixtures/App.swift", format: .code, language: "swift", contents: "let x = 1\n")
        let textRef = try makeDocument("/fixtures/notas.txt", format: .text, contents: "Linha simples\n")

        let session = ReviewSession(
            documents: [primary],
            reading: [reading],
            references: [markdownRef, codeRef, textRef],
            responseURL: nil,
            codeReview: false,
            interaction: nil
        )

        XCTAssertEqual(session.markdownWidth, .full)
        XCTAssertTrue(session.showsMarkdownWidthToggle)
        XCTAssertEqual(session.effectiveMarkdownWidth(for: session.allFiles[0]), .full)

        session.toggleMarkdownWidth()
        XCTAssertEqual(session.markdownWidth, .reading)
        XCTAssertEqual(session.effectiveMarkdownWidth(for: session.allFiles[0]), .reading)

        session.activeFile = session.allFiles[1]
        XCTAssertTrue(session.showsMarkdownWidthToggle)
        XCTAssertEqual(session.effectiveMarkdownWidth(for: session.allFiles[1]), .reading)

        session.activeFile = session.allFiles[2]
        XCTAssertTrue(session.showsMarkdownWidthToggle)
        XCTAssertEqual(session.effectiveMarkdownWidth(for: session.allFiles[2]), .reading)

        session.activeFile = session.allFiles[3]
        XCTAssertFalse(session.showsMarkdownWidthToggle)
        XCTAssertEqual(session.effectiveMarkdownWidth(for: session.allFiles[3]), .reading)
        session.toggleMarkdownWidth()
        XCTAssertEqual(session.markdownWidth, .reading)

        session.activeFile = session.allFiles[4]
        XCTAssertFalse(session.showsMarkdownWidthToggle)
        XCTAssertEqual(session.effectiveMarkdownWidth(for: session.allFiles[4]), .reading)

        session.activeFile = session.allFiles[0]
        XCTAssertTrue(session.showsMarkdownWidthToggle)
        XCTAssertEqual(session.markdownWidth, .reading)
        XCTAssertEqual(session.effectiveMarkdownWidth(for: session.allFiles[0]), .reading)

        let freshSession = ReviewSession(
            documents: [primary], reading: [], references: [],
            responseURL: nil, codeReview: false, interaction: nil
        )
        XCTAssertEqual(freshSession.markdownWidth, .full)
        XCTAssertTrue(freshSession.showsMarkdownWidthToggle)

        let formOnlySession = ReviewSession(
            documents: [], reading: [], references: [],
            responseURL: nil, codeReview: false, interaction: nil
        )
        XCTAssertNil(formOnlySession.activeFile)
        XCTAssertFalse(formOnlySession.showsMarkdownWidthToggle)
    }

    @MainActor
    func testLiveFreezeAndReloadPreserveWidthWithoutSendingFeedback() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("markdown-review-width-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let responseURL = directory.appendingPathComponent(ReviewRequest.responseFilename)
        let original = try makeDocument("/fixtures/live.md", format: .markdown, contents: "# Plano\n\nVersão 1.\n")
        let session = ReviewSession(
            documents: [original], reading: [], references: [],
            responseURL: responseURL, codeReview: false, interaction: nil, live: true
        )

        let file = try XCTUnwrap(session.activeFile)
        let originalHash = file.document.identity.sha256

        session.toggleLiveFreeze()
        XCTAssertTrue(session.liveFrozen)

        session.toggleMarkdownWidth()
        XCTAssertEqual(session.markdownWidth, .reading)
        XCTAssertTrue(session.liveFrozen)
        XCTAssertEqual(session.decision, .approved)
        XCTAssertEqual(file.document.identity.sha256, originalHash)
        XCTAssertFalse(FileManager.default.fileExists(atPath: LiveReview.feedbackURL(in: directory).path))

        let updated = try makeDocument("/fixtures/live.md", format: .markdown, contents: "# Plano\n\nVersão 2.\n")
        file.reload(updated)
        session.toggleLiveFreeze()
        XCTAssertFalse(session.liveFrozen)
        XCTAssertEqual(session.markdownWidth, .reading)
        XCTAssertEqual(session.effectiveMarkdownWidth(for: file), .reading)
        XCTAssertEqual(session.decision, .approved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: LiveReview.feedbackURL(in: directory).path))
    }

    func testHeaderLayoutCollapsesWidthTitleWhenSpaceIsTight() {
        XCTAssertTrue(ReviewHeaderLayout.showsWidthButtonTitle(
            headerWidth: 1100, hasLiveControls: false, hasReviewActions: true, sidebarControlCount: 2
        ))
        XCTAssertFalse(ReviewHeaderLayout.showsWidthButtonTitle(
            headerWidth: 795, hasLiveControls: false, hasReviewActions: true, sidebarControlCount: 2
        ))
        XCTAssertFalse(ReviewHeaderLayout.showsWidthButtonTitle(
            headerWidth: 900, hasLiveControls: true, hasReviewActions: true, sidebarControlCount: 2
        ))
        XCTAssertTrue(ReviewHeaderLayout.showsWidthButtonTitle(
            headerWidth: 950, hasLiveControls: true, hasReviewActions: true, sidebarControlCount: 2
        ))
        XCTAssertTrue(ReviewHeaderLayout.showsWidthButtonTitle(
            headerWidth: 650, hasLiveControls: false, hasReviewActions: false, sidebarControlCount: 2
        ))
        XCTAssertFalse(ReviewHeaderLayout.showsWidthButtonTitle(
            headerWidth: 480, hasLiveControls: false, hasReviewActions: false, sidebarControlCount: 0
        ))
    }

    @MainActor
    func testInlineCommentRevealsSidebarWithoutRetargetingHiddenDraft() throws {
        let first = try makeDocument("/fixtures/first.md", format: .markdown, contents: "# Plan ☀️\n\n## Next")
        let second = try makeDocument("/fixtures/second.md", format: .markdown, contents: "# Another plan")
        let session = ReviewSession(
            documents: [first, second], reading: [], references: [],
            responseURL: nil, codeReview: false, interaction: nil
        )
        let file = try XCTUnwrap(session.activeFile)
        let quote = "Plan ☀️"
        let selection = CanvasTarget(id: first.sections[0].id, selection: .init(
            startUTF16: 0, endUTF16: quote.utf16.count, quote: quote
        ))

        XCTAssertTrue(session.feedbackSidebarVisible)
        session.feedbackSidebarVisible = false
        file.startComment([selection])
        XCTAssertTrue(session.feedbackSidebarVisible)
        XCTAssertFalse(session.showsFieldsSidebar)
        let draft = try XCTUnwrap(file.draft)
        XCTAssertEqual(draft.targets.first?.selection?.quote, quote)
        file.draftText = "Review this passage."

        session.feedbackSidebarVisible = false
        session.activeFile = session.files[1]
        XCTAssertNil(session.activeFile?.draft)
        session.activeFile = file
        XCTAssertFalse(session.feedbackSidebarVisible)
        XCTAssertEqual(file.draft?.id, draft.id)
        XCTAssertEqual(file.draft?.targets, draft.targets)
        XCTAssertEqual(file.draftText, "Review this passage.")

        file.startComment([CanvasTarget(id: first.sections[1].id, selection: nil)])
        XCTAssertTrue(session.feedbackSidebarVisible)
        XCTAssertEqual(file.draft?.targets, draft.targets)
        XCTAssertEqual(file.draftText, "Review this passage.")
    }

    func testDocumentCanvasTemplateInjectsWidthModeAndBridge() throws {
        let templateURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/MarkdownReview/Resources/document.html")
        let template = try String(contentsOf: templateURL, encoding: .utf8)

        let readingPage = DocumentCanvas.renderPage(
            template: template,
            body: "<p>Conteúdo</p>",
            nonce: "nonce-1",
            hasDiagrams: false,
            commentsEnabled: true,
            widthMode: .reading
        )
        XCTAssertTrue(readingPage.contains("data-width=\"reading\""))
        XCTAssertTrue(readingPage.contains("main[data-width=\"full\"]"))
        XCTAssertTrue(readingPage.contains("window.setWidthMode"))
        XCTAssertFalse(readingPage.contains("__WIDTH_MODE__"))

        let fullPage = DocumentCanvas.renderPage(
            template: template,
            body: "<p>Conteúdo</p>",
            nonce: "nonce-2",
            hasDiagrams: true,
            commentsEnabled: false,
            widthMode: .full
        )
        XCTAssertTrue(fullPage.contains("data-width=\"full\""))
        XCTAssertTrue(fullPage.contains("data-review-mode=\"read-only\""))
    }

    func testDuplicateTableCellsResolveDistinctSecondOccurrence() throws {
        let markdown = """
        # Cidades

        | A | B | C | D | E | F | G | Cidade |
        | --- | --- | --- | --- | --- | --- | --- | --- |
        | 1 | 2 | 3 | 4 | 5 | 6 | 7 | São Paulo ☀️ |
        | 8 | 9 | 10 | 11 | 12 | 13 | 14 | São Paulo ☀️ |
        """
        let document = try makeDocument("/fixtures/tabela.md", format: .markdown, contents: markdown)
        let regex = try NSRegularExpression(pattern: #"<td id="(a\d+)"[^>]*data-kind="tableCell"[^>]*><span data-text>São Paulo ☀️</span>"#)
        let nsHTML = document.html as NSString
        let matches = regex.matches(in: document.html, range: NSRange(location: 0, length: nsHTML.length))
        XCTAssertEqual(matches.count, 2)

        let firstID = nsHTML.substring(with: matches[0].range(at: 1))
        let secondID = nsHTML.substring(with: matches[1].range(at: 1))
        XCTAssertNotEqual(firstID, secondID)

        let quote = "São Paulo ☀️"
        let selection = ReviewTarget.TextSelection(startUTF16: 0, endUTF16: quote.utf16.count, quote: quote)
        let firstTargets = document.resolve([CanvasTarget(id: firstID, selection: selection)])
        let secondTargets = document.resolve([CanvasTarget(id: secondID, selection: selection)])

        let first = try XCTUnwrap(firstTargets.first)
        let second = try XCTUnwrap(secondTargets.first)
        XCTAssertEqual(first.sourceRange.start.line, 5)
        XCTAssertEqual(second.sourceRange.start.line, 6)
        XCTAssertEqual(second.sourceExcerpt.trimmingCharacters(in: .whitespaces), quote)
        XCTAssertEqual(second.selection?.quote, quote)
    }

    private func makeDocument(
        _ path: String,
        format: ReviewInput.Format,
        language: String? = nil,
        contents: String
    ) throws -> MarkdownDocument {
        let snapshot = try ReviewSnapshot(
            url: URL(fileURLWithPath: path),
            bytes: Data(contents.utf8),
            inlineTitle: nil,
            format: format,
            language: language,
            firstLine: nil,
            imageByteLimit: 0,
            resolve: { _ in nil }
        )
        return try MarkdownDocument(snapshot: snapshot)
    }
}
