import AppKit
import Foundation
import Observation
import ReviewCore
import SwiftUI

@MainActor @Observable
final class FindingReview: Identifiable {
    let id: String
    let item: CodeReviewItem
    var actionID: String?
    var decision: CodeReviewResult.Decision? {
        get { actionID.flatMap(CodeReviewResult.Decision.init(rawValue:)) }
        set { actionID = newValue?.rawValue }
    }
    var comment = ""

    init(item: CodeReviewItem) {
        self.item = item
        id = item.anchor.id
    }

    var commentForExport: String? {
        let body = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    var result: CodeReviewResult.Item {
        .init(target: item.target, decision: decision ?? .approved, comment: commentForExport)
    }
}

@MainActor @Observable
final class ReviewFile {
    enum Role { case review, reading, reference, local }
    struct Entry: Identifiable, Equatable {
        let comment: ReviewComment
        let anchors: [CanvasTarget]
        var id: UUID { comment.id }
    }

    struct Draft {
        let id: UUID
        let createdAt: Date
        let existing: Entry?
        let anchors: [CanvasTarget]
        let targets: [ReviewTarget]

        init(existing: Entry?, anchors: [CanvasTarget], targets: [ReviewTarget]) {
            id = existing?.id ?? UUID()
            createdAt = existing?.comment.createdAt ?? Date()
            self.existing = existing
            self.anchors = anchors
            self.targets = targets
        }
    }

    private(set) var document: MarkdownDocument
    private(set) var documentRevision = 0
    let findings: [FindingReview]
    let role: Role
    private(set) var entries: [Entry] = []
    private(set) var sentEntries: [Entry] = []
    private(set) var draft: Draft?
    private(set) var selectedID: UUID?
    private(set) var jumpRequest = 0
    private(set) var activeFinding: CanvasTarget?
    private(set) var sourceLocation: SourceReference?
    var draftText = ""
    @ObservationIgnored var commentSelection: (() -> Void)?
    @ObservationIgnored var onStartComment: (() -> Void)?
    @ObservationIgnored var focusDocument: (() -> Void)?
    @ObservationIgnored var jumpToSection: ((String) -> Void)?

    init(document: MarkdownDocument, role: Role = .review) {
        self.document = document
        self.role = role
        findings = role == .review ? document.codeReviewItems.map(FindingReview.init(item:)) : []
    }

    var id: String { document.identity.path }
    var isReadOnly: Bool { role != .review }
    var canCommentInDocument: Bool { role == .local || (!isReadOnly && findings.isEmpty) }
    var sourceURL: URL? { document.identity.title == nil ? URL(fileURLWithPath: id) : nil }
    var name: String { document.identity.title ?? sourceURL?.lastPathComponent ?? id }
    var locationLabel: String { sourceURL?.path ?? name }
    var allAnchors: [CanvasTarget] { entries.flatMap(\.anchors) }
    var activeAnchors: [CanvasTarget] {
        if let activeFinding { return [activeFinding] }
        if sourceLocation != nil { return [] }
        return draft?.anchors ?? entries.first { $0.id == selectedID }?.anchors ?? []
    }
    var canSaveDraft: Bool { !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var hasDraftChanges: Bool {
        guard let draft else { return false }
        return draftText != (draft.existing?.comment.body ?? "")
    }

    func show(_ finding: FindingReview) {
        sourceLocation = nil
        activeFinding = finding.item.anchor
        jumpRequest += 1
    }

    func show(_ source: SourceReference) {
        activeFinding = nil
        sourceLocation = source
        jumpRequest += 1
    }

    func startComment(_ anchors: [CanvasTarget]) {
        let targets = document.resolve(anchors)
        guard !targets.isEmpty else { return }
        if draft == nil {
            sourceLocation = nil
            draftText = ""
            draft = Draft(existing: nil, anchors: anchors, targets: targets)
        }
        onStartComment?()
    }

    func select(_ entry: Entry) {
        guard draft == nil else { return }
        sourceLocation = nil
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

    func draftEntry() -> Entry? {
        guard let draft, canSaveDraft else { return nil }
        let body = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let comment = ReviewComment(body: body, targets: draft.targets, id: draft.id, createdAt: draft.createdAt)
        return Entry(comment: comment, anchors: draft.anchors)
    }

    func replaceLocalEntries(_ entries: [Entry]) {
        self.entries = entries
    }

    func commitDraft() {
        guard let entry = draftEntry() else { return }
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

    func markEntriesSent() {
        sentEntries.append(contentsOf: entries)
        entries.removeAll()
        selectedID = nil
    }

    func reload(_ newDocument: MarkdownDocument) {
        guard document.identity.sha256 != newDocument.identity.sha256
                || document.html != newDocument.html || document.references != newDocument.references else { return }
        document = newDocument
        documentRevision += 1
        sourceLocation = nil
    }
}

enum MarkdownWidthMode: String, Equatable {
    case reading
    case full

    var nextActionTitle: String {
        switch self {
        case .reading: "Largura total"
        case .full: "Largura de leitura"
        }
    }

    var nextActionSymbol: String {
        switch self {
        case .reading: "arrow.down.left.and.arrow.up.right"
        case .full: "arrow.up.right.and.arrow.down.left"
        }
    }

    mutating func toggle() {
        self = self == .reading ? .full : .reading
    }
}

@MainActor @Observable
final class ReviewSession {
    let files: [ReviewFile]
    private(set) var allFiles: [ReviewFile]
    private(set) var tree: [ReviewTreeNode]
    let responseURL: URL?
    private var deliverAgentResult: ((ReviewResult?) -> Void)?
    private(set) var agentInterruption: AgentInterruption?

    enum AgentInterruption {
        case disconnected, expired

        var description: String {
            switch self {
            case .disconnected: "A integração MCP foi interrompida."
            case .expired: "A sessão MCP expirou."
            }
        }
    }

    func interruptAgentReview(_ reason: AgentInterruption) {
        guard deliverAgentResult != nil, !finished else { return }
        deliverAgentResult = nil
        agentInterruption = reason
    }

    var deliversResult: Bool { responseURL != nil || deliverAgentResult != nil }
    let codeReview: Bool
    let interaction: ReviewInteraction?
    var activeFile: ReviewFile? {
        didSet { search.activeFileChanged(in: self) }
    }
    private(set) var markdownWidth: MarkdownWidthMode = .full
    var feedbackSidebarVisible = true
    var showsFieldsSidebar = true
    let search = SessionSearch()
    var generalComment = ""
    let liveDirectory: URL?
    private(set) var liveFrozen = false
    private(set) var liveMessage: String?
    private(set) var liveError: String?
    private var liveInFlight: UUID?
    var values: [String: InteractionValue]
    @ObservationIgnored private let initialValues: [String: InteractionValue]
    @ObservationIgnored var closeWindow: (() -> Void)?
    @ObservationIgnored private var lastExport: [[ReviewFile.Entry]]
    @ObservationIgnored private var lastFindingsExport: [CodeReviewResult.Item] = []
    @ObservationIgnored private var lastGeneralCommentExport: String?
    @ObservationIgnored private var finished = false

    init(documents: [MarkdownDocument], reading: [MarkdownDocument], references: [MarkdownDocument],
         responseURL: URL?, codeReview: Bool, interaction: ReviewInteraction?, live: Bool = false,
         deliverAgentResult: ((ReviewResult?) -> Void)? = nil) {
        let files = documents.map { ReviewFile(document: $0) }
        self.files = files
        let allFiles = files + reading.map { ReviewFile(document: $0, role: .reading) }
            + references.map { ReviewFile(document: $0, role: .reference) }
        self.allFiles = allFiles
        tree = ReviewTreeNode.build(allFiles)
        activeFile = allFiles.first
        self.responseURL = responseURL
        self.deliverAgentResult = deliverAgentResult
        liveDirectory = live ? responseURL?.deletingLastPathComponent() : nil
        self.codeReview = codeReview
        self.interaction = interaction
        let defaults = (interaction?.fields ?? []).compactMap { field -> (String, InteractionValue)? in
            guard let value = field.defaultValue ?? (field.type == .toggle ? .boolean(false) : nil) else { return nil }
            return (field.id, value)
        }
        let fieldValues = Dictionary(uniqueKeysWithValues: defaults)
        values = fieldValues
        initialValues = fieldValues
        lastExport = Array(repeating: [], count: files.count)
        lastFindingsExport = files.flatMap(\.findings).map(\.result)
        for file in files {
            file.onStartComment = { [weak self, weak file] in
                guard let self, let file, activeFile === file else { return }
                feedbackSidebarVisible = true
                showsFieldsSidebar = false
            }
        }
    }

    var searchOrder: [String] {
        tree.isEmpty ? allFiles.map(\.id) : tree.flatMap(\.fileIDs)
    }

    var showsMarkdownWidthToggle: Bool {
        activeFile?.document.format == .markdown
    }

    func effectiveMarkdownWidth(for file: ReviewFile) -> MarkdownWidthMode {
        file.document.format == .markdown ? markdownWidth : .reading
    }

    func toggleMarkdownWidth() {
        guard showsMarkdownWidthToggle else { return }
        markdownWidth.toggle()
    }

    func receiveSearchIndex(_ blocks: [[String]]?, requestID: UUID, from file: ReviewFile, revision: Int) {
        guard activeFile === file, file.documentRevision == revision else { return }
        search.receiveIndex(blocks, requestID: requestID, session: self)
    }

    func closeSearch() {
        search.close()
        activeFile?.focusDocument?()
    }

    func open(_ reference: SourceReference) {
        guard let file = allFiles.first(where: { $0.id == reference.path }) else { return }
        file.show(reference)
        activeFile = file
    }

    var hasDraft: Bool { files.contains { $0.draft != nil } }
    var finishBlocker: String? {
        if hasDraft { return "Salve ou cancele os comentários em edição antes de concluir." }
        if liveInFlight != nil {
            return liveFrozen ? "Retome a revisão para receber a atualização pendente." : "Aguarde a atualização da IA."
        }
        return nil
    }

    var liveStatus: String {
        if liveFrozen { return "Revisão congelada" }
        if liveInFlight != nil { return "Aguardando a IA…" }
        return "Revisão ao vivo"
    }
    var canSendGeneralComment: Bool { !liveFrozen && liveInFlight == nil && generalCommentForExport != nil }

    func toggleLiveFreeze() {
        liveFrozen.toggle()
        processLive()
    }

    func sendGeneralComment() {
        guard canSendGeneralComment else { return }
        processLive(includeGeneralComment: true)
    }

    func processLive(includeGeneralComment: Bool = false) {
        guard let liveDirectory, !liveFrozen, !finished else { return }
        let manager = FileManager.default
        do {
            var update: LiveReview.Update?
            var updateURL: URL?
            var reloaded: [MarkdownDocument] = []
            var references: [MarkdownDocument] = []
            if let id = liveInFlight {
                let url = LiveReview.updateURL(for: id, in: liveDirectory)
                guard !hasDraft, manager.fileExists(atPath: url.path) else { return }
                let reply = try JSONDecoder().decode(LiveReview.Update.self, from: Data(contentsOf: url))
                reloaded = try reply.request.snapshots.map { try MarkdownDocument(snapshot: $0) }
                references = try reply.request.relatedFiles.map { try MarkdownDocument(snapshot: $0) }
                guard reloaded.map(\.identity.path) == files.map(\.id) else {
                    throw ReviewAppError("A atualização precisa conter os mesmos arquivos da revisão.")
                }
                update = reply
                updateURL = url
            }

            let general = includeGeneralComment ? generalCommentForExport : nil
            let comments = files.compactMap { file -> LiveReview.Feedback.File? in
                guard !file.entries.isEmpty || general != nil else { return nil }
                return .init(source: file.document.identity, comments: file.entries.map(\.comment))
            }
            let feedbackURL = LiveReview.feedbackURL(in: liveDirectory)
            if !comments.isEmpty || general != nil {
                let feedback = LiveReview.Feedback(files: comments, generalComment: general)
                try JSONEncoder().encode(feedback).write(to: feedbackURL, options: .atomic)
                files.forEach { $0.markEntriesSent() }
                if general != nil { generalComment = "" }
                liveInFlight = feedback.id
            } else if update != nil {
                try manager.removeItem(at: feedbackURL)
                liveInFlight = nil
            }

            if let update {
                for (file, document) in zip(files, reloaded) { file.reload(document) }
                let activeID = activeFile?.id
                let previousReferences = Dictionary(uniqueKeysWithValues: allFiles.filter(\.isReadOnly).map { ($0.id, $0) })
                allFiles = files + references.map { document in
                    guard let previous = previousReferences[document.identity.path] else {
                        return ReviewFile(document: document, role: .reference)
                    }
                    previous.reload(document)
                    return previous
                }
                tree = ReviewTreeNode.build(allFiles)
                search.documentsChanged(in: self)
                activeFile = allFiles.first { $0.id == activeID } ?? files.first
                liveMessage = update.message ?? "Versão recebida."
            }
            if let updateURL { try? manager.removeItem(at: updateURL) }
            liveError = nil
        } catch {
            liveError = "Falha na revisão ao vivo. \(error.localizedDescription)"
        }
    }
    var readingOnly: Bool { files.isEmpty && interaction == nil }
    var showsGeneralComment: Bool {
        interaction.map { $0.comments?.general == true } ?? !readingOnly
    }

    func allowsInlineComments(_ file: ReviewFile) -> Bool {
        file.canCommentInDocument && (interaction.map { $0.comments?.inline == true } ?? true)
    }
    private var generalCommentForExport: String? {
        let body = generalComment.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    var decision: ReviewResult.Decision {
        .init(hasComments: generalCommentForExport != nil || files.contains { !$0.entries.isEmpty })
    }
    var decisionTitle: String {
        if readingOnly { return "Concluir leitura" }
        if agentInterruption != nil { return "Exportar JSON…" }
        if codeReview {
            if files.contains(where: { !$0.entries.isEmpty || $0.findings.contains { $0.decision == .dismissed } }) {
                return "Concluir revisão"
            }
            return files.contains { !$0.findings.isEmpty } ? "Aprovar todos" : "Aprovar"
        }
        return decision == .approved ? "Aprovar" : "Pedir correção"
    }
    var title: String {
        if let interaction { return interaction.title ?? "Responder" }
        if readingOnly { return "Leitura de documentos" }
        return files.count == 1 ? files[0].name : "Revisão de \(files.count) documentos"
    }

    func finish(in window: NSWindow?) {
        processLive()
        guard interaction == nil, finishBlocker == nil else { return }
        if let deliverAgentResult {
            deliverAgentResult(result(.completed))
            complete()
            return
        }
        guard let responseURL else {
            if readingOnly {
                complete()
                return
            }
            export(in: window) {
                DispatchQueue.main.async { self.complete() }
            }
            return
        }
        do {
            try write(.completed, to: responseURL)
            complete()
        } catch {
            present(error, in: window)
        }
    }

    func export(in window: NSWindow?, onSuccess: (() -> Void)? = nil) {
        guard interaction == nil, !readingOnly, !hasDraft else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        let first = files[0].sourceURL
        let name = files.count == 1 ? first?.deletingPathExtension().lastPathComponent ?? "texto" : "revisao"
        panel.nameFieldStringValue = name + ".review.json"
        panel.directoryURL = first?.deletingLastPathComponent()
        let save: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            guard resolved.lastPathComponent.lowercased() != ".markdown-review.json",
                  url.lastPathComponent.lowercased() != ".markdown-review.json" else {
                self.present(ReviewAppError("Escolha um caminho diferente do arquivo de comentários pessoais."), in: window)
                return
            }
            guard !self.allFiles.contains(where: { $0.sourceURL?.resolvingSymlinksInPath().standardizedFileURL == resolved }) else {
                self.present(ReviewAppError("Escolha um caminho diferente dos arquivos abertos."), in: window)
                return
            }
            do {
                try self.write(.completed, to: url)
                self.lastExport = self.files.map(\.entries)
                self.lastFindingsExport = self.files.flatMap(\.findings).map(\.result)
                self.lastGeneralCommentExport = self.generalCommentForExport
                onSuccess?()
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

    func actionBlocker(_ action: ReviewInteraction.Action) -> String? {
        if hasDraft { return "Salve ou cancele os comentários em edição." }
        for id in action.requires ?? [] {
            let value = values[id]
            let hasAnswer = value == .boolean(true)
                || value?.string.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } == true
            if !hasAnswer {
                let label = interaction?.fields.first(where: { $0.id == id })?.label ?? id
                return "Preencha “\(label)” para continuar."
            }
        }
        if action.requireAllFindings == true && files.contains(where: { $0.findings.contains { $0.actionID == nil } }) {
            return "Escolha uma resposta para cada item."
        }
        return nil
    }

    func submit(_ action: ReviewInteraction.Action, in window: NSWindow?) {
        guard let interaction, let responseURL,
              let configuredAction = interaction.actions.first(where: { $0.id == action.id }),
              actionBlocker(configuredAction) == nil else { return }
        let resultFiles = files.map { file in
            let items: [InteractionResult.Finding]? = file.findings.isEmpty ? nil : file.findings.map { finding in
                InteractionResult.Finding(target: finding.item.target,
                                          action: finding.actionID ?? interaction.defaultFindingAction,
                                          comment: interaction.comments?.findings == true ? finding.commentForExport : nil)
            }
            return InteractionResult.File(source: file.document.identity,
                                          comments: allowsInlineComments(file) ? file.entries.map(\.comment) : nil,
                                          items: items)
        }
        let validated = interaction.fields.reduce(into: [String: InteractionValue]()) { result, field in
            if let value = values[field.id], field.accepts(value),
               value.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != true {
                result[field.id] = value
            }
        }
        let result = InteractionResult(status: .completed, action: configuredAction.id, values: validated,
                                       files: resultFiles, generalComment: showsGeneralComment ? generalCommentForExport : nil)
        do {
            try result.json().write(to: responseURL, options: .atomic)
            complete()
        } catch {
            present(error, in: window)
        }
    }

    private func complete() {
        finished = true
        closeWindow?()
    }

    func approveClosing() -> Bool {
        if finished { return true }
        let findings = files.flatMap(\.findings).map(\.result)
        let customAnswers = interaction != nil && (values != initialValues
            || files.contains { $0.findings.contains { $0.actionID != nil } })
        guard liveInFlight != nil || customAnswers || files.map(\.entries) != lastExport || files.contains(where: \.canSaveDraft)
            || findings != lastFindingsExport || generalCommentForExport != lastGeneralCommentExport else { return true }
        let alert = NSAlert()
        alert.messageText = deliversResult ? "Cancelar esta revisão?" : "Fechar esta revisão?"
        alert.informativeText = interaction != nil
            ? "As respostas preenchidas serão descartadas."
            : codeReview
            ? "As decisões e os comentários pendentes serão descartados."
            : "Os comentários pendentes serão descartados."
        alert.addButton(withTitle: "Continuar revisando")
        alert.addButton(withTitle: "Descartar e fechar").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func notifyCancellation() {
        guard !finished else { return }
        if let deliverAgentResult {
            finished = true
            deliverAgentResult(nil)
            return
        }
        guard let responseURL else { return }
        if interaction != nil {
            try? InteractionResult(status: .cancelled).json().write(to: responseURL, options: .atomic)
        } else {
            try? write(.cancelled, to: responseURL)
        }
        finished = true
    }

    private func write(_ status: ReviewResult.Status, to url: URL) throws {
        if codeReview {
            let result = CodeReviewResult(status: status, files: files.map { file in
                CodeReviewResult.File(source: file.document.identity,
                                      items: status == .completed ? file.findings.map(\.result) : [],
                                      comments: status == .completed ? file.entries.map(\.comment) : [])
            }, generalComment: generalCommentForExport)
            try result.json().write(to: url, options: .atomic)
            return
        }
        try result(status).json().write(to: url, options: .atomic)
    }

    private func result(_ status: ReviewResult.Status) -> ReviewResult {
        ReviewResult(status: status, files: files.map { file in
            ReviewResult.File(
                source: file.document.identity,
                comments: status == .completed ? file.entries.map(\.comment) : []
            )
        }, generalComment: generalCommentForExport)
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
