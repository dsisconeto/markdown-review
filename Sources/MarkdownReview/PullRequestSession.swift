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
        var scroll: Double = 0
    }

    struct Annotation: Codable {
        var drafts: [PullRequestDraft] = []
        var summary = ""
        var editing: UUID?
        var sendStarted: Bool?
        var base: String?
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
                let previousAnnotation = annotation
                let previousCursor = cursor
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
                if let previous, previous.metadata.head.sha != next.metadata.head.sha || previous.metadata.base.sha != next.metadata.base.sha {
                    for draft in previousAnnotation.drafts where !annotation.drafts.contains(where: { $0.id == draft.id }) {
                        annotation.drafts.append(reconcile(draft, in: next))
                    }
                    if annotation.summary.isEmpty { annotation.summary = previousAnnotation.summary }
                    annotation.editing = annotation.editing ?? previousAnnotation.editing
                    _ = save()
                    warning = "Commit atualizado. Confira os rascunhos. Comentários com linhas alteradas agora vão para o comentário geral."
                }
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
        guard let side = draft.side else { return draft }
        let diff = work.files.first { $0.id == draft.path }?.diff
        if let diff, diff.allows(side: side, end: draft.line, start: draft.start),
           let hunk = diff.hunks.first(where: { $0.lines.contains { $0.number(on: side) == (draft.start ?? draft.line) } }),
           hunk.lines.filter({ line in
               line.number(on: side).map { (draft.start ?? draft.line) ... draft.line ~= $0 } ?? false
           }).map(\.text).joined(separator: "\n") == draft.excerpt { return draft }
        var note = PullRequestDraft(path: draft.path, start: draft.start, line: draft.line, side: nil,
                                    excerpt: draft.excerpt, body: draft.body)
        note.id = draft.id
        return note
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
            if let loaded, let base = annotation.base, base != loaded.metadata.base.sha {
                annotation.drafts = annotation.drafts.map { reconcile($0, in: loaded) }
                warning = "A base do Pull Request mudou. Confira as linhas e as notas da revisão."
            }
            if annotation.sendStarted == true {
                warning = "Confira no GitHub se o último envio foi recebido antes de tentar novamente."
            }
        } catch {
            draftReadFailed = true
            self.error = "O rascunho existente não pôde ser lido. \(error.localizedDescription)"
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
        cursor.scroll = 0
        self.cursor = cursor
        selectionJump += 1
    }

    func noteScroll(_ scroll: Double) {
        guard history.indices.contains(historyIndex), var cursor else { return }
        cursor.scroll = scroll
        history[historyIndex] = cursor
    }

    func goHistory(_ offset: Int) {
        let index = historyIndex + offset
        guard history.indices.contains(index) else { return }
        historyIndex = index
        display(history[index])
    }

    private func visit(_ new: Cursor) {
        if let cursor, history.indices.contains(historyIndex), cursor.path != new.path || cursor.diff != new.diff {
            var current = cursor
            current.scroll = history[historyIndex].scroll
            history[historyIndex] = current
        }
        history = Array(history.prefix(historyIndex + 1))
        history.append(new)
        historyIndex = history.count - 1
        display(new)
    }

    private func display(_ new: Cursor) {
        let old = currentURL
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

    func use(_ action: LanguageFeature, cursor selection: Selection? = nil) {
        guard let point = selection ?? selecting, features.contains(action), point.side == .right,
              let url = currentURL, let server else { return }
        featureTask?.cancel()
        let position = point.position
        let text = code
        if action != .hover { hover = nil }
        var params: [String: LanguageValue] = [
            "textDocument": .object(["uri": .string(url.absoluteString)]),
            "position": .object(["line": .int(position.line), "character": .int(position.character)])
        ]
        if action == .references { params["context"] = .object(["includeDeclaration": .bool(true)]) }
        featureTask = Task {
            do {
                try await server.open(url, text: text)
                let value = try await server.request(action.method, params: .object(params))
                guard !Task.isCancelled, currentURL == url else { return }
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
                if !Task.isCancelled && action != .hover { self.error = error.localizedDescription }
            }
        }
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
