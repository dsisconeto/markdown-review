import AppKit
import Observation
import ReviewCore
import SwiftUI

struct ReaderPosition {
    enum Destination {
        case offset(Double)
        case section(String)
        case lines(SourceReference)
    }

    let id = UUID()
    let destination: Destination
}

@MainActor @Observable
final class LocalReader {
    struct ExternalPage: Identifiable {
        let url: URL
        let fragment: String?
        var id: URL { url }
    }

    @MainActor @Observable
    fileprivate final class Archive {
        let store: LocalNotes
        var snapshot: LocalNotes.Snapshot?
        var error: String?
        var conflict = false

        init(root: URL) {
            store = LocalNotes(root: root)
            do { snapshot = try store.load() }
            catch { self.error = error.localizedDescription }
        }
    }

    private struct Visit {
        let file: ReviewFile
        var offset: Double = 0
    }

    let library: LocalMarkdown
    private(set) var activeFile: ReviewFile?
    private(set) var position = ReaderPosition(destination: .offset(0))
    private var files: [URL: ReviewFile] = [:]
    private var archives: [URL: Archive] = [:]
    private var history: [Visit] = []
    private var current = 0
    var expanded: Set<URL> = []
    var commentsVisible = false
    var externalPage: ExternalPage?
    var message: String?
    private(set) var loadFailed = false

    init(library: LocalMarkdown, fragment: String? = nil) {
        self.library = library
        if let url = library.initialFile {
            if let fragment { follow("#" + fragment, from: url) }
            if activeFile == nil { open(url) }
        }
    }

    var title: String { library.root?.lastPathComponent ?? activeFile?.name ?? "Markdown Review" }
    var canGoBack: Bool { current > 0 }
    var canGoForward: Bool { current + 1 < history.count }

    func open(_ url: URL) {
        if activeFile?.sourceURL == url { return }
        do { go(to: try document(at: url), destination: .offset(0)) }
        catch { navigationFailed(error) }
    }

    func selectSection(_ section: MarkdownDocument.Section, in file: ReviewFile) {
        go(to: file, destination: .section(section.id))
    }

    func link(_ raw: String, in file: ReviewFile, scroll: Double) {
        guard activeFile === file, let url = file.sourceURL else { return }
        scrolled(scroll, in: file)
        follow(raw, from: url)
    }

    func scrolled(_ offset: Double, in file: ReviewFile) {
        guard activeFile === file, !history.isEmpty else { return }
        history[current].offset = offset
    }

    func back() {
        guard canGoBack else { return }
        current -= 1
        restore()
    }

    func forward() {
        guard canGoForward else { return }
        current += 1
        restore()
    }

    private func follow(_ raw: String, from url: URL) {
        do {
            switch try library.resolve(raw, from: url) {
            case .browser(let url):
                if !NSWorkspace.shared.open(url) { message = "Não foi possível abrir o navegador padrão." }
            case .outside(let url, let fragment):
                externalPage = ExternalPage(url: url, fragment: fragment)
            case .document(let url, let slug, let first, let last):
                let file = try document(at: url)
                let destination: ReaderPosition.Destination
                if let first {
                    destination = .lines(SourceReference(path: file.id, firstLine: first, lastLine: last))
                } else if let slug, !slug.isEmpty {
                    guard let heading = file.document.sections.first(where: {
                        $0.slug == slug.precomposedStringWithCanonicalMapping
                    }) else { throw LocalMarkdown.Failure.sectionMissing }
                    destination = .section(heading.id)
                } else {
                    destination = .offset(0)
                }
                go(to: file, destination: destination)
            }
        } catch { navigationFailed(error) }
    }

    private func navigationFailed(_ error: Error) {
        message = error.localizedDescription
        loadFailed = activeFile == nil
    }

    private func document(at url: URL) throws -> ReviewFile {
        if let file = files[url] { return file }
        let file = ReviewFile(document: try library.read(url), role: library.permitsNotes ? .local : .reading)
        file.onStartComment = { [weak self] in self?.commentsVisible = true }
        files[url] = file
        refresh(file)
        return file
    }

    private func go(to file: ReviewFile, destination: ReaderPosition.Destination) {
        if !history.isEmpty { history.removeSubrange((current + 1)..<history.count) }
        let request = ReaderPosition(destination: destination)
        history.append(Visit(file: file))
        current = history.count - 1
        show(file, request: request)
    }

    private func restore() {
        let visit = history[current]
        show(visit.file, request: ReaderPosition(destination: .offset(visit.offset)))
    }

    private func show(_ file: ReviewFile, request: ReaderPosition) {
        if let url = file.sourceURL, let root = library.root {
            var parent = url.deletingLastPathComponent()
            while parent.path != root.path && LocalMarkdown.contains(parent, in: root) {
                expanded.insert(parent)
                parent.deleteLastPathComponent()
            }
        }
        loadFailed = false
        activeFile = file
        position = request
    }

    private func archive(for file: ReviewFile) -> Archive {
        let root = library.boundary(for: URL(fileURLWithPath: file.id))
        if let archive = archives[root] { return archive }
        let archive = Archive(root: root)
        archives[root] = archive
        return archive
    }

    func notesPath(for file: ReviewFile) -> String {
        library.permitsNotes ? archive(for: file).store.url.path : ""
    }
    func notesError(for file: ReviewFile) -> String? {
        library.permitsNotes ? archive(for: file).error : LocalMarkdown.Failure.folderAuthorizationRequired.localizedDescription
    }

    func isOld(_ entry: ReviewFile.Entry) -> Bool { entry.anchors.isEmpty }

    private func refresh(_ file: ReviewFile) {
        guard library.permitsNotes else { return }
        let archive = archive(for: file)
        let path = archive.store.relativePath(for: URL(fileURLWithPath: file.id))
        let entries = (archive.snapshot?.notes ?? []).filter { $0.path == path }.map { note in
            let matches = note.sha256 == file.document.identity.sha256
                && file.document.resolve(note.anchors) == note.comment.targets
            return ReviewFile.Entry(comment: note.comment, anchors: matches ? note.anchors : [])
        }
        file.replaceLocalEntries(entries)
    }

    func save(_ file: ReviewFile) -> Bool {
        guard library.permitsNotes, let entry = file.draftEntry() else { return false }
        let archive = archive(for: file)
        let existing = archive.snapshot?.note(entry.id)
        if let original = file.draft?.existing?.comment, existing?.comment != original {
            archive.error = "O comentário foi alterado. Copie sua edição antes de cancelar ou reabrir o arquivo."
            return false
        }
        let note = LocalNotes.Note(path: archive.store.relativePath(for: URL(fileURLWithPath: file.id)),
                                   sha256: existing?.sha256 ?? file.document.identity.sha256,
                                   comment: entry.comment, anchors: existing?.anchors ?? entry.anchors)
        guard write(note, id: note.id, to: archive, from: file) else { return false }
        file.cancelDraft()
        if let saved = file.entries.first(where: { $0.id == note.id }) { file.select(saved) }
        return true
    }

    func remove(_ entry: ReviewFile.Entry, in file: ReviewFile) {
        guard library.permitsNotes else { return }
        _ = write(nil, id: entry.id, to: archive(for: file), from: file)
    }

    private func write(_ note: LocalNotes.Note?, id: UUID, to archive: Archive, from file: ReviewFile) -> Bool {
        do {
            var expected = try archive.snapshot ?? archive.store.load()
            if archive.conflict {
                let latest = try archive.store.load()
                guard expected.note(id) == latest.note(id) else {
                    archive.error = "O comentário foi alterado em outra janela. Copie sua edição e reabra a aula para ver a versão salva."
                    return false
                }
                expected = latest
            }
            archive.snapshot = try archive.store.write(note, id: id, expected: expected)
            archive.conflict = false
            archive.error = nil
            let root = library.boundary(for: URL(fileURLWithPath: file.id))
            files.values.filter { library.boundary(for: URL(fileURLWithPath: $0.id)) == root }.forEach(refresh)
            return true
        } catch {
            if case LocalNotes.Failure.conflict = error { archive.conflict = true }
            archive.error = "Não foi possível salvar. " + error.localizedDescription
            return false
        }
    }

    func approveClosing() -> Bool {
        let pending = files.values.filter(\.hasDraftChanges)
        guard !pending.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "Fechar com comentários em edição?"
        if pending.contains(where: { !$0.canSaveDraft }) {
            alert.informativeText = "Há um comentário sem texto. Volte à edição para preencher o comentário ou descarte as edições."
            alert.addButton(withTitle: "Voltar").keyEquivalent = "\u{1B}"
            alert.addButton(withTitle: "Descartar e fechar").hasDestructiveAction = true
            return alert.runModal() == .alertSecondButtonReturn
        }
        alert.informativeText = "Salve os comentários pendentes antes de fechar ou descarte as edições."
        alert.addButton(withTitle: "Salvar e fechar")
        alert.addButton(withTitle: "Descartar e fechar").hasDestructiveAction = true
        alert.addButton(withTitle: "Voltar")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            for file in pending where !save(file) {
                go(to: file, destination: .offset(0))
                commentsVisible = true
                message = notesError(for: file)
                return false
            }
            return true
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }
}
