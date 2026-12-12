import AppKit
import Foundation
import Observation
import ReviewCore
import SwiftUI

@MainActor @Observable
final class ReviewFile {
    struct Entry: Identifiable, Equatable {
        let comment: ReviewComment
        let anchors: [CanvasTarget]
        var id: UUID { comment.id }
    }

    struct Draft {
        let existing: Entry?
        let anchors: [CanvasTarget]
        let targets: [ReviewTarget]
    }

    let document: MarkdownDocument
    private(set) var entries: [Entry] = []
    private(set) var draft: Draft?
    private(set) var selectedID: UUID?
    private(set) var jumpRequest = 0
    var draftText = ""
    @ObservationIgnored var commentSelection: (() -> Void)?

    init(document: MarkdownDocument) {
        self.document = document
    }

    var id: String { document.identity.path }
    var sourceURL: URL { URL(fileURLWithPath: id) }
    var allAnchors: [CanvasTarget] { entries.flatMap(\.anchors) }
    var activeAnchors: [CanvasTarget] {
        draft?.anchors ?? entries.first { $0.id == selectedID }?.anchors ?? []
    }
    var canSaveDraft: Bool { !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func startComment(_ anchors: [CanvasTarget]) {
        let targets = document.resolve(anchors)
        guard !targets.isEmpty, draft == nil else { return }
        draftText = ""
        draft = Draft(existing: nil, anchors: anchors, targets: targets)
    }

    func select(_ entry: Entry) {
        guard draft == nil else { return }
        selectedID = entry.id
        jumpRequest += 1
    }

    func edit(_ entry: Entry) {
        guard draft == nil else { return }
        select(entry)
        draftText = entry.comment.body
        draft = Draft(existing: entry, anchors: entry.anchors, targets: entry.comment.targets)
    }

    func remove(_ entry: Entry) {
        guard draft?.existing?.id != entry.id else { return }
        entries.removeAll { $0.id == entry.id }
        if selectedID == entry.id { selectedID = nil }
    }

    func commitDraft() {
        guard let draft, canSaveDraft else { return }
        let body = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let comment = draft.existing.map {
            ReviewComment(body: body, targets: draft.targets, id: $0.id, createdAt: $0.comment.createdAt)
        } ?? ReviewComment(body: body, targets: draft.targets)
        let entry = Entry(comment: comment, anchors: draft.anchors)
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
        selectedID = entry.id
        cancelDraft()
    }

    func cancelDraft() {
        draft = nil
        draftText = ""
    }
}

@MainActor @Observable
final class ReviewSession {
    let files: [ReviewFile]
    let tree: [ReviewTreeNode]
    let responseURL: URL?
    var activeFile: ReviewFile
    @ObservationIgnored var closeWindow: (() -> Void)?
    @ObservationIgnored private var lastExport: [[ReviewFile.Entry]]
    @ObservationIgnored private var finished = false

    init(documents: [MarkdownDocument], responseURL: URL?) {
        let files = documents.map(ReviewFile.init(document:))
        self.files = files
        tree = ReviewTreeNode.build(files)
        activeFile = files[0]
        self.responseURL = responseURL
        lastExport = Array(repeating: [], count: files.count)
    }

    var hasDraft: Bool { files.contains { $0.draft != nil } }
    var decision: ReviewResult.Decision { .init(hasComments: files.contains { !$0.entries.isEmpty }) }
    var decisionTitle: String { decision == .approved ? "Aprovar" : "Pedir correção" }
    var title: String { files.count == 1 ? files[0].sourceURL.lastPathComponent : "Revisão de \(files.count) arquivos" }

    func finish(in window: NSWindow?) {
        guard !hasDraft else { return }
        guard let responseURL else {
            export(in: window)
            return
        }
        do {
            try write(.completed, to: responseURL)
            finished = true
            closeWindow?()
        } catch {
            present(error, in: window)
        }
    }

    func export(in window: NSWindow?) {
        guard !hasDraft else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        let first = files[0].sourceURL
        let name = files.count == 1 ? first.deletingPathExtension().lastPathComponent : "revisao"
        panel.nameFieldStringValue = name + ".review.json"
        panel.directoryURL = first.deletingLastPathComponent()
        let save: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            guard !self.files.contains(where: { $0.sourceURL.resolvingSymlinksInPath().standardizedFileURL == resolved }) else {
                self.present(ReviewAppError("Escolha um caminho diferente do Markdown original."), in: window)
                return
            }
            do {
                try self.write(.completed, to: url)
                self.lastExport = self.files.map(\.entries)
            } catch {
                self.present(error, in: window)
            }
        }
        if let window {
            panel.beginSheetModal(for: window, completionHandler: save)
        } else {
            save(panel.runModal())
        }
    }

    func approveClosing() -> Bool {
        if finished { return true }
        guard files.map(\.entries) != lastExport || files.contains(where: \.canSaveDraft) else { return true }
        let alert = NSAlert()
        alert.messageText = responseURL == nil ? "Fechar esta revisão?" : "Cancelar a revisão no terminal?"
        alert.informativeText = "Os comentários pendentes serão descartados."
        alert.addButton(withTitle: "Continuar revisando")
        alert.addButton(withTitle: "Descartar e fechar").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func notifyCancellation() {
        guard !finished, let responseURL else { return }
        try? write(.cancelled, to: responseURL)
        finished = true
    }

    private func write(_ status: ReviewResult.Status, to url: URL) throws {
        let result = ReviewResult(status: status, files: files.map { file in
            ReviewResult.File(
                source: file.document.identity,
                comments: status == .completed ? file.entries.map(\.comment) : []
            )
        })
        try result.json().write(to: url, options: .atomic)
    }

    private func present(_ error: Error, in window: NSWindow?) {
        let alert = NSAlert(error: error)
        if let window { alert.beginSheetModal(for: window) }
        else { alert.runModal() }
    }
}

struct ReviewAppError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}
