import AppKit
import Foundation
import ReviewCore
import SwiftUI

@MainActor
final class PullRequestSession: ObservableObject {
    struct Loaded: Sendable {
        let github: PullRequestGitHub
        let metadata: PullRequestMetadata
        let worktree: PullRequestWorktree
        let files: [PullRequestFile]
        let project: [String]
        let threads: [PullRequestThread]
        let warning: String?

        static func open(_ launch: PullRequestLaunch) throws -> Self {
            let github = try PullRequestGitHub(id: PullRequestID(link: launch.link))
            let metadata = try github.metadata()
            let files = try github.files()
            let worktree = try PullRequestWorktree(project: launch.folder, github: github, metadata: metadata)
            do {
                let project = try worktree.paths()
                var threads: [PullRequestThread] = []
                var warning: String?
                do { threads = try github.threads() }
                catch { warning = "Não foi possível carregar as conversas do GitHub. \(error.localizedDescription)" }
                let current = try github.metadata()
                guard current.head.sha == metadata.head.sha, current.base.sha == metadata.base.sha else {
                    throw PullRequestError("O Pull Request mudou enquanto era carregado. Abra novamente.")
                }
                return Self(github: github, metadata: metadata, worktree: worktree, files: files,
                            project: project, threads: threads, warning: warning)
            } catch {
                try? worktree.close()
                throw error
            }
        }
    }

    struct Destination: Hashable, Identifiable {
        let name: String
        let url: URL
        let line: Int
        let character: Int
        let kind: Int?
        let implementationDirection: String?
        var id: String { "\(url.absoluteString):\(line):\(character):\(name)" }

        init?(_ value: LanguageValue, name fallback: String = "", file: URL? = nil, parentKind: Int? = nil) {
            let location = value["location"] ?? value
            let uri = location["targetUri"]?.string ?? location["uri"]?.string
            guard let url = uri.flatMap({ URL(string: $0) }) ?? file, url.isFileURL,
                  let start = (location["targetSelectionRange"] ?? location["selectionRange"] ?? location["range"])?["start"],
                  let line = start["line"]?.int, line >= 0, line < Int.max,
                  let character = start["character"]?.int, character >= 0 else { return nil }
            self.url = url
            self.line = line + 1
            self.character = character
            self.name = value["name"]?.string ?? (fallback.isEmpty ? url.lastPathComponent : fallback)
            kind = value["kind"]?.int
            implementationDirection = switch (kind, parentKind) {
            case (11, _), (6, 11): "↓"
            case (6, _): "↑"
            default: nil
            }
        }
    }

    struct Call: Identifiable {
        let value: LanguageValue
        let target: Destination
        var id: String { target.id }

        init?(_ value: LanguageValue) {
            guard let target = Destination(value) else { return nil }
            self.value = value
            self.target = target
        }
    }

    struct Cursor: Codable, Hashable {
        let path: String
        let external: URL?
        var diff: Bool
        var line: Int
        var side: PullRequestDiff.Side = .right
        var scroll: Double? = nil
        var expandedContext: Set<Int> = []
    }

    struct Annotation: Codable {
        var drafts: [PullRequestDraft] = []
        var summary = ""
        var editing: UUID?
        var sendStarted: Bool?
        var base: String?
        var head: String?
        var importedOrigins: Set<String>?
        var importedSummaries: Set<String>?
        var transferredDrafts: [PullRequestDraft]?
        var transferredSummaries: [String]?
    }

    struct DraftRecovery: Identifiable, Equatable {
        let id: String
        let drafts: [PullRequestDraft]
        let summary: String?
        let uncertain: Bool
    }

    private struct DraftSnapshot {
        let head: String
        let modified: Date
        let annotation: Annotation
    }

    struct Selection: Equatable {
        let first: Int
        let last: Int
        let side: PullRequestDiff.Side
        let character: Int
        let token: String

        var position: LanguagePosition { LanguagePosition(line: last - 1, character: character) }
    }

    let launch: PullRequestLaunch
    @Published private(set) var loaded: Loaded?
    @Published private(set) var loading = true
    @Published var error: String?
    @Published var warning: String?
    @Published var stale = false
    @Published var annotation = Annotation()
    @Published var recoveries: [DraftRecovery] = []
    @Published var cursor: Cursor?
    @Published var code = ""
    @Published var fileError: String?
    @Published var showComments = true
    @Published var showSubmit = false
    @Published var sending = false
    @Published var receipt: String?
    @Published var serverStatus = ""
    @Published var features: Set<LanguageFeature> = []
    @Published var outline: [Destination] = []
    @Published var results: [Destination] = []
    @Published var resultTitle = ""
    @Published var showDestinations = false
    @Published var floatingResults = false
    @Published var calls: [Call] = []
    @Published var hierarchy = false
    @Published var incoming = true
    @Published var hover: String?
    @Published var selecting: Selection?
    @Published var quickSearch: QuickSearch?
    @Published var symbolResults: [Destination] = []
    @Published var selectionJump = 0
    private var history: [Cursor] = []
    @Published private var historyIndex = -1

    enum QuickSearch: String, Identifiable { case files, symbols; var id: Self { self } }
    private var server: LanguageServer?
    private var loadTask: Task<Void, Never>?
    private var serverTask: Task<Void, Never>?
    private var featureTask: Task<Void, Never>?
    private var hoverTask: Task<Void, Never>?
    private var outlineTask: Task<Void, Never>?
    private var opened: URL?
    private var closed = false
    private var draftReadFailed = false
    private var persisted: Data?
    private let recoveryID = UUID()
    private var recoveryPath: URL?

    init(_ launch: PullRequestLaunch) { self.launch = launch; reload() }

    var changed: PullRequestFile? { cursor?.external == nil ? loaded?.files.first { $0.id == cursor?.path } : nil }
    var hasDrafts: Bool { !annotation.drafts.isEmpty || !annotation.summary.isEmpty }
    var canBack: Bool { historyIndex > 0 }
    var canForward: Bool { historyIndex + 1 < history.count }
    var lines: [String] {
        guard !code.isEmpty else { return [] }
        var lines = code.components(separatedBy: "\n")
        if code.hasSuffix("\n") { lines.removeLast() }
        return lines
    }

    func reload() {
        guard !closed, !sending, loadTask == nil else { return }
        if loaded != nil && !save() { return }
        loading = true
        error = nil
        let launch = launch
        loadTask = Task {
            defer { loadTask = nil; loading = false }
            do {
                let next = try await Task.detached(priority: .userInitiated) { try Loaded.open(launch) }.value
                guard !closed else {
                    await Task.detached { try? next.worktree.close() }.value
                    return
                }
                let previous = loaded
                let previousCursor = history.indices.contains(historyIndex) ? history[historyIndex] : cursor
                await stopServer()
                guard !closed else {
                    await Task.detached { try? next.worktree.close() }.value
                    return
                }
                loaded = next
                if let previous {
                    await Task.detached { try? previous.worktree.close() }.value
                }
                warning = next.warning
                stale = false
                restore()
                findRecoveries()
                history = []
                historyIndex = -1
                if let old = previousCursor, old.external == nil, next.project.contains(old.path) || next.files.contains(where: { $0.id == old.path }) {
                    visit(old)
                } else if let file = next.files.first {
                    openFile(file.filename, diff: true)
                }
                startServer(next)
            } catch {
                if !closed { self.error = error.localizedDescription }
            }
        }
    }

    private func reconcile(_ draft: PullRequestDraft, in work: Loaded) -> PullRequestDraft {
        draft.reconciled(against: work.files.first { $0.id == draft.path }?.diff)
    }

    func prepareClose() -> Bool {
        if sending { return false }
        if !draftReadFailed && !save() && recoveryPath == nil { return false }
        guard hasDrafts else { return true }
        let alert = NSAlert()
        alert.messageText = "Fechar revisão com rascunhos?"
        if let recoveryPath {
            alert.informativeText = "Uma cópia dos seus comentários está em \(recoveryPath.path)."
        } else {
            alert.informativeText = "Os comentários estão salvos neste Mac e estarão disponíveis quando você abrir o Pull Request novamente."
        }
        alert.addButton(withTitle: "Fechar")
        alert.addButton(withTitle: "Continuar revisando")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func close() async {
        guard !closed else { return }
        closed = true
        featureTask?.cancel()
        hoverTask?.cancel()
        outlineTask?.cancel()
        let worktree = loaded?.worktree
        await loadTask?.value
        await stopServer()
        if let worktree {
            await Task.detached { try? worktree.close() }.value
        }
    }

    private func draftURL() throws -> URL? {
        guard let loaded else { return nil }
        let id = loaded.github.id
        let support: URL
        if let override = ProcessInfo.processInfo.environment["MARKDOWN_REVIEW_PR_DRAFTS_DIR"], override.hasPrefix("/") {
            support = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("Markdown Review/Pull Request Drafts", isDirectory: true)
        }
        let root = support.appendingPathComponent("\(id.slug.lowercased())/\(id.number)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return root.appendingPathComponent(loaded.metadata.head.sha + ".json")
    }

    private func restore() {
        annotation = Annotation()
        draftReadFailed = false
        persisted = nil
        recoveryPath = nil
        do {
            guard let file = try draftURL(), let bytes = try PullRequestDraftStore.read(at: file) else { return }
            annotation = try JSONDecoder().decode(Annotation.self, from: bytes)
            persisted = bytes
            let head = file.deletingPathExtension().lastPathComponent
            let transfer = transferReceipts(for: head, snapshots: draftSnapshots(nextTo: file))
            let consumed = annotation.drafts.filter { transfer.includes($0) }
            if !consumed.isEmpty {
                annotation.transferredDrafts = (annotation.transferredDrafts ?? []) + consumed
                annotation.drafts.removeAll { transfer.includes($0) }
                if !annotation.drafts.contains(where: { $0.id == annotation.editing }) { annotation.editing = nil }
            }
            let consumedSummary = !annotation.summary.isEmpty && transfer.includes(summary: annotation.summary)
            if consumedSummary {
                annotation.transferredSummaries = (annotation.transferredSummaries ?? []) + [annotation.summary]
                annotation.summary = ""
            }
            var shouldSave = !consumed.isEmpty || consumedSummary
            if let loaded, annotation.base != loaded.metadata.base.sha || (annotation.head != nil && annotation.head != loaded.metadata.head.sha) {
                annotation.drafts = annotation.drafts.map { reconcile($0, in: loaded) }
                warning = "A base do rascunho precisa ser conferida. Comentários com linhas diferentes vão para o comentário geral."
                shouldSave = true
            }
            if shouldSave { save() }
            if annotation.sendStarted == true && hasDrafts {
                warning = "Confira no GitHub se o último envio foi recebido antes de tentar novamente."
            }
        } catch {
            draftReadFailed = true
            self.error = "O rascunho existente não pôde ser lido. \(error.localizedDescription)"
        }
    }

    private func draftSnapshots(nextTo target: URL) -> [DraftSnapshot] {
        let directory = target.deletingLastPathComponent()
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory,
                                                                        includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        return files.compactMap { file in
            let head = file.deletingPathExtension().lastPathComponent
            guard file.pathExtension == "json", head.count == 40,
                  head.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                  let data = try? PullRequestDraftStore.read(at: file),
                  let snapshot = try? JSONDecoder().decode(Annotation.self, from: data) else { return nil }
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return DraftSnapshot(head: head, modified: modified, annotation: snapshot)
        }
    }

    private func transferReceipts(for head: String, snapshots: [DraftSnapshot]) -> PullRequestDraftTransfer {
        PullRequestDraftTransfer(origin: head,
                                 commentReceipts: Set(snapshots.flatMap { Array($0.annotation.importedOrigins ?? []) }),
                                 summaryReceipts: Set(snapshots.flatMap { Array($0.annotation.importedSummaries ?? []) }))
    }

    private func findRecoveries() {
        recoveries = []
        guard let target = try? draftURL() else { return }
        let snapshots = draftSnapshots(nextTo: target)
        recoveries = snapshots.sorted { $0.modified > $1.modified }.compactMap { snapshot in
            let head = snapshot.head
            let source = snapshot.annotation
            guard head != target.deletingPathExtension().lastPathComponent else { return nil }
            let transfer = transferReceipts(for: head, snapshots: snapshots)
            let drafts = source.drafts.filter {
                !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !transfer.includes($0)
            }
            let summary = !source.summary.isEmpty && !transfer.includes(summary: source.summary) ? source.summary : nil
            guard !drafts.isEmpty || summary != nil else { return nil }
            return DraftRecovery(id: head, drafts: drafts, summary: summary, uncertain: source.sendStarted == true)
        }
    }

    func recover(_ source: DraftRecovery, confirmedUnsent: Bool = false) {
        guard let loaded, !sending, !loading, !draftReadFailed else { return }
        findRecoveries()
        guard let current = recoveries.first(where: { $0.id == source.id }), current == source else {
            warning = "O rascunho de origem mudou. Escolha novamente a versão para recuperar."
            return
        }
        guard !current.uncertain || confirmedUnsent else { return }
        let before = annotation
        var origins = annotation.importedOrigins ?? []
        for draft in current.drafts where origins.insert(PullRequestDraftTransfer.comment(draft, from: current.id)).inserted {
            var recovered = reconcile(draft, in: loaded)
            if let existing = annotation.drafts.first(where: { $0.id == draft.id }) {
                if existing == recovered { continue }
                recovered.id = UUID()
            }
            annotation.drafts.append(recovered)
        }
        annotation.importedOrigins = origins
        if let summary = current.summary {
            var summaries = annotation.importedSummaries ?? []
            if summaries.insert(PullRequestDraftTransfer.summary(summary, from: current.id)).inserted,
               annotation.summary != summary {
                if annotation.summary.isEmpty { annotation.summary = summary }
                else { annotation.summary += "\n\n**Rascunho de \(current.id.prefix(12))**\n\n" + summary }
            }
            annotation.importedSummaries = summaries
        }
        if save() {
            warning = "Rascunho de \(current.id.prefix(12)) recuperado. Confira as linhas. Comentários com âncora alterada vão para o comentário geral."
            findRecoveries()
        } else {
            annotation = before
        }
    }

    @discardableResult
    func save() -> Bool {
        guard !draftReadFailed else {
            error = "Corrija o acesso ao rascunho existente antes de editar esta revisão."
            return false
        }
        recoveryPath = nil
        if persisted == nil && !hasDrafts && annotation.sendStarted != true { return true }
        do {
            guard let path = try draftURL() else { return true }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var toWrite = annotation
            toWrite.base = loaded?.metadata.base.sha
            toWrite.head = loaded?.metadata.head.sha
            let data = try encoder.encode(toWrite)
            if data == persisted { return true }
            do {
                try PullRequestDraftStore.write(data, at: path, replacing: persisted)
                persisted = data
            } catch {
                let recovery = path.deletingPathExtension().appendingPathExtension("recuperacao-\(recoveryID).json")
                if (try? data.write(to: recovery, options: .atomic)) != nil {
                    recoveryPath = recovery
                    self.error = "\(error.localizedDescription) Cópia recuperável em \(recovery.path)."
                    return false
                }
                throw error
            }
            return true
        } catch {
            self.error = "O rascunho não foi salvo. \(error.localizedDescription)"
            return false
        }
    }

    func createComment() {
        guard !sending, !draftReadFailed, let selecting, let cursor, cursor.external == nil else { return }
        let first = min(selecting.first, selecting.last)
        let end = max(selecting.first, selecting.last)
        let diff = changed?.diff
        let side = diff?.allows(side: selecting.side, end: end, start: first) == true ? selecting.side : nil
        let excerpt: String
        if selecting.side == .left {
            excerpt = diff?.hunks.flatMap(\.lines).filter { line in line.old.map { first ... end ~= $0 } ?? false }
                .map(\.text).joined(separator: "\n") ?? ""
        } else {
            excerpt = lines.dropFirst(first - 1).prefix(end - first + 1).joined(separator: "\n")
        }
        let draft = PullRequestDraft(path: cursor.path, start: first == end ? nil : first, line: end,
                                     side: side, excerpt: excerpt)
        annotation.drafts.append(draft)
        annotation.editing = draft.id
        showComments = true
        save()
    }

    func submit(_ event: PullRequestReviewEvent?) {
        guard let loaded, !sending, !stale, !loading, annotation.sendStarted != true else { return }
        annotation.sendStarted = true
        guard save() else { annotation.sendStarted = nil; return }
        let drafts = annotation.drafts.filter { !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let payload = PullRequestReviewPayload(head: loaded.metadata.head.sha, event: event,
                                               summary: annotation.summary, drafts: drafts)
        sending = true
        error = nil
        Task {
            defer { sending = false }
            do {
                try await Task.detached(priority: .userInitiated) { try loaded.github.submit(payload, expectedBase: loaded.metadata.base.sha) }.value
                let delivered = Set(drafts.map(\.id))
                annotation.drafts.removeAll { delivered.contains($0.id) }
                annotation.summary = ""
                annotation.editing = nil
                annotation.sendStarted = nil
                if !save() {
                    warning = "O GitHub recebeu a revisão. Confira o envio antes de reutilizar os rascunhos salvos no Mac."
                }
                showSubmit = false
                receipt = event == nil ? "Revisão pendente salva no GitHub." : "Revisão publicada no GitHub."
            } catch {
                if !(error is PullRequestSubmissionUncertain) {
                    annotation.sendStarted = nil
                    save()
                }
                stale = await Task.detached {
                    guard let current = try? loaded.github.metadata() else { return false }
                    return current.head.sha != loaded.metadata.head.sha || current.base.sha != loaded.metadata.base.sha
                }.value
                self.error = error.localizedDescription
            }
        }
    }

    func retryAfterVerification() {
        guard annotation.sendStarted == true, !sending else { return }
        annotation.sendStarted = nil
        save()
    }

    func openFile(_ path: String, diff: Bool, line: Int = 1, side: PullRequestDiff.Side = .right) {
        visit(Cursor(path: path, external: nil, diff: diff, line: line, side: side))
    }

    func navigate(_ target: Destination) {
        guard let loaded else { return }
        let root = loaded.worktree.root.resolvingSymlinksInPath().path
        let absolute = target.url.resolvingSymlinksInPath().path
        if PullRequestWorktree.contains(target.url, inside: loaded.worktree.root) {
            openFile(String(absolute.dropFirst(root.count + 1)), diff: false, line: target.line)
        } else if let library = server?.libraryRoots.first(where: { PullRequestWorktree.contains(target.url, inside: $0) }) {
            let base = library.resolvingSymlinksInPath().path
            visit(Cursor(path: String(absolute.dropFirst(base.count + 1)), external: target.url, diff: false, line: target.line))
        } else {
            error = "O destino está fora do projeto e das bibliotecas do servidor."
        }
    }

    func changeMode(_ diff: Bool) {
        guard var cursor, cursor.diff != diff else { return }
        cursor.diff = diff
        cursor.scroll = nil
        cursor.expandedContext = []
        visit(cursor)
    }

    func noteViewport(scroll: Double, expanded: [Int]) {
        guard history.indices.contains(historyIndex) else { return }
        history[historyIndex].scroll = scroll
        history[historyIndex].expandedContext = Set(expanded)
    }

    func goHistory(_ offset: Int) {
        let index = historyIndex + offset
        guard history.indices.contains(index) else { return }
        historyIndex = index
        display(history[index])
    }

    private func visit(_ new: Cursor) {
        history = Array(history.prefix(historyIndex + 1))
        history.append(new)
        historyIndex = history.count - 1
        display(new)
    }

    private func display(_ new: Cursor) {
        let old = currentURL
        featureTask?.cancel()
        hoverTask?.cancel()
        cursor = new
        selecting = nil
        hover = nil
        fileError = nil
        if let url = currentURL {
            do {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 8_000_000 else { throw PullRequestError("Arquivo grande demais para exibir.") }
                code = try String(contentsOf: url, encoding: .utf8)
            } catch {
                code = ""
                fileError = "Não foi possível abrir o arquivo em texto. \(error.localizedDescription)"
            }
        } else {
            code = ""
            if changed?.status != "removed" { fileError = "Arquivo indisponível para visualização." }
        }
        selectionJump += 1
        if currentURL != old { updateOutline() }
    }

    private var currentURL: URL? {
        guard let cursor, let loaded else { return nil }
        if let external = cursor.external, server?.libraryRoots.contains(where: { PullRequestWorktree.contains(external, inside: $0) }) == true {
            return external
        }
        return try? loaded.worktree.file(cursor.path)
    }

    private func startServer(_ loaded: Loaded) {
        guard let spec = LanguageServerRegistry.standard.provider(paths: loaded.project) else { return }
        serverStatus = "\(spec.command): indexando…"
        serverTask = Task {
            var client: LanguageServer?
            do {
                let instance = try await Task.detached(priority: .utility) {
                    try LanguageServer(spec: spec, root: loaded.worktree.root)
                }.value
                client = instance
                try Task.checkCancellation()
                try await instance.initialize()
                try Task.checkCancellation()
                features = await instance.features
                server = instance
                serverStatus = "\(spec.command) pronto"
                updateOutline()
            } catch {
                await client?.stop()
                guard !Task.isCancelled else { return }
                serverStatus = "\(spec.command) indisponível"
                warning = "\(error.localizedDescription) \(spec.help)"
            }
        }
    }

    private func stopServer() async {
        featureTask?.cancel()
        hoverTask?.cancel()
        outlineTask?.cancel()
        let starting = serverTask
        starting?.cancel()
        await starting?.value
        await server?.stop()
        server = nil
        opened = nil
        features = []
        outline = []
        serverStatus = ""
    }

    private func updateOutline() {
        outlineTask?.cancel()
        outline = []
        guard let server else { return }
        let old = opened
        let url = currentURL
        let text = code
        opened = url
        outlineTask = Task {
            if let old, old != url { await server.close(old) }
            guard let url, !Task.isCancelled else { return }
            do {
                try await server.open(url, text: text)
                guard features.contains(.documentSymbol) else { return }
                let result = try await server.request(LanguageFeature.documentSymbol.method,
                                                      params: .object(["textDocument": .object(["uri": .string(url.absoluteString)])]))
                guard !Task.isCancelled, currentURL == url else { return }
                outline = Self.symbols(result.array ?? [], file: url)
            } catch {}
        }
    }

    private static func symbols(_ values: [LanguageValue], file: URL? = nil, parentKind: Int? = nil) -> [Destination] {
        values.flatMap { value in
            [Destination(value, file: file, parentKind: parentKind)].compactMap { $0 } +
                symbols(value["children"]?.array ?? [], file: file, parentKind: value["kind"]?.int)
        }
    }

    func clearHover() {
        hoverTask?.cancel()
        hover = nil
    }

    func use(_ action: LanguageFeature, cursor selection: Selection? = nil, passive: Bool = false) {
        guard let point = selection ?? selecting, features.contains(action), point.side == .right,
              let url = currentURL, let server else { return }
        if passive {
            hoverTask?.cancel()
        } else {
            featureTask?.cancel()
            clearHover()
        }
        let generation = selectionJump
        let position = point.position
        let text = code
        var params: [String: LanguageValue] = [
            "textDocument": .object(["uri": .string(url.absoluteString)]),
            "position": .object(["line": .int(position.line), "character": .int(position.character)])
        ]
        if action == .references { params["context"] = .object(["includeDeclaration": .bool(true)]) }
        let query = Task {
            do {
                try await server.open(url, text: text)
                let value = try await server.request(action.method, params: .object(params))
                guard !Task.isCancelled, currentURL == url, selectionJump == generation else { return }
                let items = value.array ?? (value == .null ? [] : [value])
                if action == .hover {
                    hover = Self.docs(value["contents"])
                } else if action == .callHierarchy {
                    calls = items.compactMap(Call.init)
                    showDestinations = false
                    floatingResults = false
                    hierarchy = true
                    resultTitle = "Hierarquia de chamadas"
                } else {
                    let entries = items.compactMap { Destination($0, name: point.token) }
                    if entries.count == 1 && action != .references, let first = entries.first { navigate(first) }
                    else {
                        results = entries
                        hierarchy = false
                        floatingResults = entries.count > 1 && action != .references
                        showDestinations = floatingResults
                        resultTitle = switch action {
                        case .implementation: "Implementações"
                        case .references: "Usos"
                        default: "Definições"
                        }
                    }
                }
            } catch {
                if !Task.isCancelled && action != .hover && selectionJump == generation {
                    self.error = error.localizedDescription
                }
            }
        }
        if passive { hoverTask = query } else { featureTask = query }
    }

    private static func docs(_ value: LanguageValue?) -> String? {
        guard let value else { return nil }
        return value.string ?? value["value"]?.string ?? value.array?.compactMap { docs($0) }.joined(separator: "\n\n")
    }

    func expand(_ call: Call, incoming: Bool) async -> [Call] {
        guard let server else { return [] }
        do {
            let response = try await server.request(incoming ? "callHierarchy/incomingCalls" : "callHierarchy/outgoingCalls",
                                                    params: .object(["item": call.value]))
            return (response.array ?? []).compactMap { $0[incoming ? "from" : "to"].flatMap(Call.init) }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
            return []
        }
    }

    func searchSymbols(_ query: String) async {
        symbolResults = []
        guard let server, features.contains(.workspaceSymbol), !query.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(200))
            let value = try await server.request("workspace/symbol", params: .object(["query": .string(query)]))
            guard !Task.isCancelled else { return }
            symbolResults = Self.symbols(value.array ?? [])
        } catch {}
    }

    func excerpt(_ destination: Destination) -> String? {
        guard let root = loaded?.worktree.root,
              ([root] + (server?.libraryRoots ?? [])).contains(where: { PullRequestWorktree.contains(destination.url, inside: $0) }),
              let size = try? destination.url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 8_000_000,
              let text = try? String(contentsOf: destination.url, encoding: .utf8) else { return nil }
        return text.components(separatedBy: "\n").dropFirst(destination.line - 1).first
    }
}
