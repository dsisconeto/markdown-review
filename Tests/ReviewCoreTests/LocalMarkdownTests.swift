import Foundation
import XCTest
@testable import ReviewCore

final class LocalMarkdownTests: XCTestCase {
    private func sandbox() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return LocalMarkdown.canonical(root)
    }

    @discardableResult private func file(_ path: String, in root: URL, text: String = "# Aula") throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testTreeOrdersFoldersBeforeFilesAndSkipsHiddenPackagesAndSymlinks() throws {
        let root = try sandbox()
        let course = root.appendingPathComponent("Curso")
        let first = try file("Módulo 1/2 Luz.md", in: course)
        try file("Módulo 1/10 Aspecto.md", in: course)
        try file("Módulo 10/Luz.md", in: course)
        try file("Módulo 2/Luz.markdown", in: course)
        let index = try file("index.md", in: course)
        let readme = try file("README.md", in: course)
        try file(".agenda/oculta.md", in: course)
        try file("Pasta vazia/em branco.txt", in: course)
        try file("Material.app/Contents/ignored.md", in: course)
        let outside = try file("outra.md", in: root)
        try FileManager.default.createSymbolicLink(at: course.appendingPathComponent("Segredo.md"), withDestinationURL: outside)

        let library = try LocalMarkdown(folder: course)
        XCTAssertEqual(library.initialFile, readme)
        XCTAssertNoThrow(try library.read(try XCTUnwrap(library.initialFile)))
        XCTAssertEqual(library.nodes.map { $0.url.lastPathComponent },
                       ["Módulo 1", "Módulo 2", "Módulo 10", "index.md", "README.md"])
        XCTAssertEqual(library.nodes[0].children?.map { $0.url.lastPathComponent }, ["2 Luz.md", "10 Aspecto.md"])
        try FileManager.default.removeItem(at: readme)
        XCTAssertEqual(try LocalMarkdown(folder: course).initialFile, index)
        try FileManager.default.removeItem(at: index)
        XCTAssertEqual(try LocalMarkdown(folder: course).initialFile, first)
    }

    func testResolveEncodedPathsRepeatedSectionsLinesAndOutOfRootTargets() throws {
        let root = try sandbox()
        let course = root.appendingPathComponent("Curso")
        let source = try file("Módulo 1/Luz.md", in: course)
        let destination = try file("Módulo 2/Luz.md", in: course,
                                   text: "# Exercício\n\n## Exercício\n\n## Exercício-1\n\n## Exercício\n")
        let outside = try file("privado.md", in: root)
        let linked = course.appendingPathComponent("Privado.md")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: outside)
        let library = try LocalMarkdown(folder: course)

        guard case .document(let url, let section, nil, nil) = try library.resolve("../Módulo%202/Luz.md#exerc%C3%ADcio-1", from: source) else {
            return XCTFail("Expected a document section")
        }
        XCTAssertEqual(url, destination)
        XCTAssertEqual(section, "exercício-1")
        let rendered = try library.read(url)
        XCTAssertEqual(rendered.sections.map(\.slug), ["exercício", "exercício-1", "exercício-1-1", "exercício-2"])

        for location in ["../Módulo%202/Luz.md#L2-L4", "../Módulo%202/Luz.md:2-4"] {
            guard case .document(let url, nil, 2?, 4?) = try library.resolve(location, from: source) else {
                return XCTFail("Expected lines 2–4")
            }
            XCTAssertEqual(url, destination)
        }
        guard case .document(let url, nil, 2?, nil) = try library.resolve("#L2", from: source) else {
            return XCTFail("Expected a local line link")
        }
        XCTAssertEqual(url, source)
        guard case .outside(let target, nil) = try library.resolve("../Privado.md", from: source) else {
            return XCTFail("A symbolic link must not be treated as internal")
        }
        XCTAssertEqual(target, outside)
        for location in ["../Privado.md:2-4", "../../privado.md#L2-L4"] {
            guard case .outside(let external, let fragment) = try library.resolve(location, from: source) else {
                return XCTFail("Expected explicit confirmation for the external range")
            }
            XCTAssertEqual(external, outside)
            XCTAssertEqual(fragment, "L2-L4")
            guard let fragment,
                  case .document(let reopened, nil, 2?, 4?) = try LocalMarkdown(files: [external])
                    .resolve("#" + fragment, from: external) else {
                return XCTFail("Expected to reopen the external Markdown at lines 2–4")
            }
            XCTAssertEqual(reopened, outside)
        }
        guard case .outside = try library.resolve("../../privado.md", from: source) else {
            return XCTFail("Expected explicit confirmation for an external page")
        }
        XCTAssertThrowsError(try library.resolve("../not-found.md", from: source))
        XCTAssertThrowsError(try library.resolve("javascript:alert(1)", from: source))
        guard case .browser(let external) = try library.resolve("https://example.test/welcome", from: source) else {
            return XCTFail("Expected a browser destination")
        }
        XCTAssertEqual(external.scheme, "https")
    }

    func testRestrictedFileSelectionKeepsLinksToSelectedFilesInOtherFolders() throws {
        let root = try sandbox()
        let source = try file("A/Aula.md", in: root)
        let destination = try file("B/Guia.md", in: root)
        let other = try file("B/Privado.md", in: root)
        let library = LocalMarkdown(files: [source, destination], restrictToAuthorizedFiles: true)

        guard case .document(let url, let section, nil, nil) = try library.resolve("../B/Guia.md#aula", from: source) else {
            return XCTFail("An explicitly selected file must stay in the same reader")
        }
        XCTAssertEqual(url, destination)
        XCTAssertEqual(section, "aula")
        XCTAssertEqual(try library.read(url).sections.map(\.slug), ["aula"])
        XCTAssertFalse(library.permitsNotes)
        XCTAssertThrowsError(try library.resolve("../B/Privado.md", from: source))
        XCTAssertThrowsError(try library.read(other))
    }

    func testLocalLinksOnlyRenderAsClickableInReader() throws {
        let root = try sandbox()
        let source = try file("Aula.md", in: root, text: "[Próxima](Outra.md#exercício)\n\n`Outra.md:2`")
        let reader = try LocalMarkdown(files: [source]).read(source)
        XCTAssertTrue(reader.html.contains("data-file-reference=\"Outra.md#"))
        XCTAssertTrue(reader.html.contains("data-file-reference=\"Outra.md:2\""))
        let request = try ReviewRequest(urls: [source])
        let review = try MarkdownDocument(snapshot: request.snapshots[0])
        XCTAssertFalse(review.html.contains("data-file-reference"))
    }

    func testNotesSurviveMovingRootAndConflictDoesNotOverwriteAnotherLesson() throws {
        let root = try sandbox()
        let course = root.appendingPathComponent("Curso")
        let text = "Repetição 🙂 Repetição 🙂\n"
        let a = try file("1/Aula.md", in: course, text: text)
        let b = try file("2/Aula.md", in: course)
        let document = try LocalMarkdown(folder: course).read(a)
        let anchors = [CanvasTarget(id: "a0", selection: .init(startUTF16: 13, endUTF16: 25, quote: "Repetição 🙂"))]
        let comment = ReviewComment(body: "Segunda ocorrência.", targets: document.resolve(anchors))
        XCTAssertEqual(comment.targets.first?.preview, "Repetição 🙂")
        let store = LocalNotes(root: course)
        let before = try store.load()
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.path))
        let first = LocalNotes.Note(path: store.relativePath(for: a), sha256: document.identity.sha256,
                                    comment: comment, anchors: anchors)
        let otherComment = ReviewComment(body: "Outra aula.", targets: [])
        let second = LocalNotes.Note(path: store.relativePath(for: b), sha256: "", comment: otherComment, anchors: [])
        _ = try store.write(first, id: first.id, expected: before)
        XCTAssertThrowsError(try store.write(second, id: second.id, expected: before)) { error in
            guard case LocalNotes.Failure.conflict = error else { return XCTFail("Expected conflict: \(error)") }
        }
        let retry = try store.load()
        XCTAssertEqual(retry.notes, [first])
        let both = try store.write(second, id: second.id, expected: retry)
        XCTAssertEqual(both.notes, [first, second])

        let moved = root.appendingPathComponent("Outro nome")
        try FileManager.default.moveItem(at: course, to: moved)
        let movedStore = LocalNotes(root: moved)
        let restored = try movedStore.load()
        XCTAssertEqual(restored.notes, both.notes)
        let movedA = moved.appendingPathComponent(first.path)
        XCTAssertEqual(try String(contentsOf: movedA, encoding: .utf8), text)
        try Data("Arquivo editado".utf8).write(to: movedA)
        XCTAssertNotEqual(try LocalMarkdown(folder: moved).read(movedA).identity.sha256, restored.notes[0].sha256)
        let remaining = try movedStore.write(nil, id: second.id, expected: restored)
        XCTAssertEqual(remaining.notes, [first])
    }

    func testInvalidUnsupportedAndSymlinkArchivesArePreserved() throws {
        let root = try sandbox()
        let store = LocalNotes(root: root)
        let before = try store.load()
        let comment = ReviewComment(body: "Rascunho", targets: [])
        let note = LocalNotes.Note(path: "aula.md", sha256: "", comment: comment, anchors: [])
        for source in ["{incompleto", #"{"version":2,"notes":[]}"#] {
            try Data(source.utf8).write(to: store.url)
            XCTAssertThrowsError(try store.write(note, id: note.id, expected: before))
            XCTAssertEqual(try String(contentsOf: store.url, encoding: .utf8), source)
        }
        try FileManager.default.removeItem(at: store.url)
        let other = try file("original.md", in: root)
        try FileManager.default.createSymbolicLink(at: store.url, withDestinationURL: other)
        XCTAssertThrowsError(try store.write(note, id: note.id, expected: before))
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "# Aula")
    }
}
