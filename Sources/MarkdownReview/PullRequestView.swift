import AppKit
import ReviewCore
import SwiftUI

struct PullRequestView: View {
    @ObservedObject var session: PullRequestSession
    @State private var scope = Scope.pullRequest
    @State private var event: PullRequestReviewEvent = .comment
    @State private var pending = false
    @State private var hunk = 0
    private let paper = ReviewPalette.color(light: 0xfbfaf6, dark: 0x242220)
    private let panel = ReviewPalette.color(light: 0xf1eee7, dark: 0x302d2a)
    private let accent = ReviewPalette.color(light: 0x9c3b24, dark: 0xffa384)
    private let selectionTint = ReviewPalette.color(light: 0x9c3b24, dark: 0xa34f37)

    private enum Scope: Hashable { case pullRequest, project }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if let loaded = session.loaded {
                if let notice = session.warning { banner(notice) }
                if let receipt = session.receipt { banner(receipt) }
                if !session.recoveries.isEmpty {
                    HStack {
                        Text("Há rascunhos de outros commits deste Pull Request.").font(.caption)
                        Spacer()
                        Menu("Recuperar rascunhos…") {
                            ForEach(session.recoveries) { source in
                                let status = source.uncertain ? " · Envio a conferir" : ""
                                Button("Commit \(source.id.prefix(12)) · \(source.drafts.count) comentários" + status) {
                                    recover(source)
                                }
                            }
                        }.disabled(session.sending || session.loading)
                    }.padding(7).background(panel)
                }
                HSplitView {
                    sidebar(loaded).frame(minWidth: 190, idealWidth: 245, maxWidth: 410)
                    document.frame(minWidth: 400, maxWidth: .infinity)
                    if session.showComments {
                        comments.frame(minWidth: 226, idealWidth: 275, maxWidth: 380)
                    }
                }
                .disabled(session.sending || session.loading)
            } else if session.loading {
                ProgressView("Carregando Pull Request…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    Text(session.error ?? "Não foi possível abrir o Pull Request.").multilineTextAlignment(.center)
                    Button("Tentar novamente", action: session.reload)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(paper)
        .tint(accent)
        .sheet(isPresented: $session.showSubmit) { submitSheet }
        .sheet(item: $session.quickSearch) { kind in
            SearchPullRequest(session: session, kind: kind).frame(width: 580, height: 390)
        }
        .alert("Revisão do Pull Request", isPresented: Binding(
            get: { session.loaded != nil && session.error != nil }, set: { if !$0 { session.error = nil } }
        )) {
            if session.stale {
                Button("Atualizar Pull Request", action: session.reload)
            }
            Button("OK", role: .cancel) { session.error = nil }
        } message: { Text(session.error ?? "") }
    }

    private func recover(_ source: PullRequestSession.DraftRecovery) {
        guard source.uncertain else {
            session.recover(source)
            return
        }
        let alert = NSAlert()
        alert.messageText = "Confira o envio do commit \(source.id.prefix(12))"
        alert.informativeText = "O último envio deste rascunho ficou sem confirmação. Confira as revisões no GitHub. Recupere o rascunho somente se a revisão não tiver sido recebida."
        alert.addButton(withTitle: "Abrir no GitHub")
        alert.addButton(withTitle: "Conferi: não foi enviada")
        alert.addButton(withTitle: "Cancelar")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if let url = URL(string: session.launch.link) { NSWorkspace.shared.open(url) }
        case .alertSecondButtonReturn:
            session.recover(source, confirmedUnsent: true)
        default:
            break
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.pull").foregroundStyle(accent).font(.title2)
            if let loaded = session.loaded {
                VStack(alignment: .leading, spacing: 2) {
                    Text("#\(loaded.github.id.number) · \(loaded.metadata.title)").fontWeight(.semibold).lineLimit(1)
                    Text("\(loaded.metadata.head.ref) → \(loaded.metadata.base.ref)")
                        .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                Text("Revisar Pull Request").fontWeight(.semibold)
            }
            Spacer()
            Button("Voltar", systemImage: "chevron.left") { session.goHistory(-1) }
                .labelStyle(.iconOnly).keyboardShortcut("[").disabled(!session.canBack)
            Button("Avançar", systemImage: "chevron.right") { session.goHistory(1) }
                .labelStyle(.iconOnly).keyboardShortcut("]").disabled(!session.canForward)
            Button("Ir para arquivo…", systemImage: "magnifyingglass") { session.quickSearch = .files }
                .keyboardShortcut("p").disabled(session.loaded == nil)
            Button("Ir para símbolo…", systemImage: "function") { session.quickSearch = .symbols }
                .labelStyle(.iconOnly).keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!session.features.contains(.workspaceSymbol))
            if !session.serverStatus.isEmpty {
                Label(session.serverStatus, systemImage: "circle.fill")
                    .font(.caption.monospaced()).foregroundStyle(session.features.isEmpty ? Color.secondary : Color.green)
            }
            Button("Comentários", systemImage: "bubble.left") { session.showComments.toggle() }
                .labelStyle(.iconOnly).disabled(session.loaded == nil)
            if session.stale {
                Button("Atualizar Pull Request", action: session.reload).disabled(session.loading || session.sending)
            } else {
                Button {
                    session.showSubmit = true
                } label: {
                    ProminentActionLabel(title: "Enviar revisão")
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.loaded == nil || session.loading || session.sending)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func banner(_ notice: String) -> some View {
        Text(notice).font(.caption).frame(maxWidth: .infinity, alignment: .leading)
            .padding(7).background(panel)
    }

    private func sidebar(_ loaded: PullRequestSession.Loaded) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Picker("Escopo", selection: $scope) {
                Text("PR (\(loaded.files.count))").tag(Scope.pullRequest)
                Text("Projeto").tag(Scope.project)
            }
            .labelsHidden().pickerStyle(.segmented).tint(selectionTint).padding(8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if scope == .pullRequest {
                        ForEach(loaded.files.sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }) { file in
                            fileButton(file.filename, change: file, describe: true)
                        }
                    } else {
                        ProjectFiles(paths: loaded.project, prefix: "") { entry in
                            AnyView(fileButton(entry.path, change: loaded.files.first { $0.id == entry.path }, describe: false))
                        }
                    }
                }.padding(.horizontal, 8)
            }
            if !session.outline.isEmpty {
                Divider()
                Text("Estrutura").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 8)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(session.outline) { symbol in
                            Button {
                                if let cursor = session.cursor, cursor.external == nil {
                                    session.openFile(cursor.path, diff: cursor.diff, line: symbol.line)
                                } else { session.navigate(symbol) }
                            } label: {
                                Label(symbol.name, systemImage: symbol.kind == 11 ? "i.square" : "function")
                                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }.font(.caption.monospaced()).padding(.horizontal, 8)
                }.frame(maxHeight: 235)
            }
        }.padding(.bottom, 10).background(panel)
    }

    private func fileButton(_ path: String, change: PullRequestFile?, describe: Bool) -> some View {
        let count = (session.loaded?.threads.filter { $0.path == path }.count ?? 0) + session.annotation.drafts.filter { $0.path == path }.count
        return Button { session.openFile(path, diff: describe) } label: {
            HStack(spacing: 4) {
                Text(change?.badge ?? " ").foregroundStyle(change?.status == "added" ? .green : accent)
                Text(describe ? path : (path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if count > 0 { Image(systemName: "bubble.left"); Text(count.formatted()) }
                if let change, describe { Text("+\(change.additions) −\(change.deletions)").foregroundStyle(.secondary) }
            }
            .font(.caption.monospaced())
            .padding(.vertical, 4).padding(.horizontal, 5)
            .background(session.cursor?.path == path && session.cursor?.external == nil ? accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(path)
    }

    private var document: some View {
        VStack(spacing: 0) {
            if let cursor = session.cursor {
                HStack {
                    Text(cursor.path).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                    if cursor.external != nil { Text("Biblioteca externa · Somente leitura").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    if let changed = session.changed, cursor.external == nil {
                        Picker("Visualização", selection: Binding(get: { cursor.diff }, set: { value in session.changeMode(value) })) {
                            Text("Diff do PR").tag(true)
                            Text("Arquivo completo").tag(false)
                        }.labelsHidden().pickerStyle(.segmented).tint(selectionTint).fixedSize().disabled(changed.status == "removed")
                        if cursor.diff, !changed.diff.hunks.isEmpty {
                            Button("Hunk anterior", systemImage: "chevron.up") { jumpHunk(-1, changed) }.labelStyle(.iconOnly)
                            Button("Próximo hunk", systemImage: "chevron.down") { jumpHunk(1, changed) }.labelStyle(.iconOnly)
                        }
                    }
                }.padding(8)
                Divider()
                PullRequestCanvas(session: session)
                    .overlay(alignment: .topTrailing) {
                        if let hover = session.hover, !hover.isEmpty {
                            documentation(hover).padding(10)
                        }
                    }
                    .popover(isPresented: Binding(
                        get: { session.showDestinations }, set: { session.showDestinations = $0 }
                    ), arrowEdge: .top) {
                        destinationChoices
                    }
                if !session.resultTitle.isEmpty && !session.floatingResults { navigationResults }
            } else {
                Text("Nenhum arquivo neste Pull Request.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func documentation(_ hover: String) -> some View {
        HStack(alignment: .top) {
            ScrollView {
                Text((try? AttributedString(markdown: hover, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(hover))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Fechar documentação", systemImage: "xmark") { session.clearHover() }.labelStyle(.iconOnly)
        }.padding(9).frame(width: 415, height: 125).background(paper, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary.opacity(0.25)) }
            .shadow(radius: 4, y: 2)
    }

    private var destinationChoices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(session.resultTitle) (\(session.results.count))").font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(session.results) { target in
                        Button {
                            session.showDestinations = false
                            session.navigate(target)
                        } label: {
                            VStack(alignment: .leading) {
                                Text("\(target.name) · \(target.url.lastPathComponent):\(target.line)")
                                    .fontWeight(.semibold)
                                if let snippet = session.excerpt(target) {
                                    Text(snippet).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }.font(.caption.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain).help(target.url.path)
                    }
                }
            }.frame(height: min(230, CGFloat(session.results.count) * 45))
        }.padding(11).frame(width: 410).background(paper)
    }

    private func jumpHunk(_ offset: Int, _ file: PullRequestFile) {
        let hunks = file.diff.hunks
        guard !hunks.isEmpty else { return }
        hunk = (hunk + offset + hunks.count) % hunks.count
        guard let line = hunks[hunk].lines.first else { return }
        if let right = line.new { session.openFile(file.id, diff: true, line: right) }
        else if let left = line.old { session.openFile(file.id, diff: true, line: left, side: .left) }
    }

    private var navigationResults: some View {
        VStack(alignment: .leading, spacing: 5) {
            Divider()
            HStack {
                Text(session.resultTitle).fontWeight(.semibold)
                if session.hierarchy {
                    Picker("Chamadas", selection: $session.incoming) {
                        Text("Quem chama").tag(true)
                        Text("O que chama").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).tint(selectionTint).fixedSize()
                } else { Text(session.results.count.formatted()).foregroundStyle(.secondary) }
                Spacer()
                Button("Fechar resultados", systemImage: "xmark") { session.resultTitle = "" }.labelStyle(.iconOnly)
            }
            ScrollView {
                LazyVStack(alignment: .leading) {
                    if session.hierarchy {
                        ForEach(session.calls) { call in
                            CallBranch(session: session, call: call, incoming: session.incoming)
                                .id(call.id + String(session.incoming))
                        }
                    } else {
                        let groups = Dictionary(grouping: session.results, by: \.url)
                        ForEach(groups.keys.sorted { $0.path < $1.path }, id: \.self) { url in
                            Text(url.lastPathComponent).font(.caption.weight(.semibold))
                            ForEach(groups[url] ?? []) { target in
                                Button {
                                    session.navigate(target)
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text("\(target.name) · \(target.url.lastPathComponent):\(target.line)")
                                        if let snippet = session.excerpt(target) { Text(snippet).foregroundStyle(.secondary).lineLimit(1) }
                                    }.font(.caption.monospaced())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }.frame(maxHeight: 155)
        }.padding(8).background(panel)
    }

    private var comments: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Comentários").fontWeight(.semibold).padding(9)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(session.annotation.drafts) { draft in
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                session.openFile(draft.path, diff: draft.side != nil, line: draft.line, side: draft.side ?? .right)
                                session.annotation.editing = draft.id
                                session.save()
                            } label: {
                                Text("\(draft.path):\(draft.line)").font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                            }.buttonStyle(.plain)
                            Text(draft.side == nil ? "Vai no comentário geral" : "Rascunho local")
                                .font(.caption).foregroundStyle(.secondary)
                            if !draft.excerpt.isEmpty { Text(draft.excerpt).font(.caption.monospaced()).lineLimit(3) }
                            if session.annotation.editing == draft.id {
                                TextEditor(text: bodyBinding(draft.id)).font(.body).frame(minHeight: 82)
                                HStack {
                                    Button("Sugerir código") {
                                        let binding = bodyBinding(draft.id)
                                        binding.wrappedValue += "\n```suggestion\n\(draft.excerpt)\n```\n"
                                    }.disabled(draft.side != .right)
                                    Spacer()
                                    Button("Salvar") { session.annotation.editing = nil; session.save() }.tint(accent)
                                }
                            } else {
                                Text(draft.body).textSelection(.enabled)
                            }
                            Button("Excluir", role: .destructive) {
                                session.annotation.drafts.removeAll { $0.id == draft.id }
                                session.save()
                            }.font(.caption)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            .background(paper, in: RoundedRectangle(cornerRadius: 6))
                    }
                    ForEach(session.loaded?.threads ?? []) { thread in
                        VStack(alignment: .leading, spacing: 4) {
                            Button {
                                session.openFile(thread.path, diff: true, line: thread.line ?? 1, side: thread.side)
                            } label: { Text("\(thread.path):\(thread.line?.formatted() ?? "—")").lineLimit(1).font(.caption.monospaced()) }
                                .buttonStyle(.plain)
                            Text(thread.resolved ? "GitHub · Resolvida" : "GitHub").font(.caption).foregroundStyle(.secondary)
                            ForEach(thread.comments) { comment in
                                Text("\(comment.author?.login ?? "GitHub") · \(comment.createdAt)").font(.caption)
                                Text(comment.body).textSelection(.enabled)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            .background(paper, in: RoundedRectangle(cornerRadius: 6))
                    }
                }.padding(.horizontal, 8)
            }
        }.background(panel)
    }

    private func bodyBinding(_ id: UUID) -> Binding<String> {
        Binding(get: { session.annotation.drafts.first { $0.id == id }?.body ?? "" },
                set: { body in
                    guard let index = session.annotation.drafts.firstIndex(where: { $0.id == id }) else { return }
                    session.annotation.drafts[index].body = body
                    session.save()
                })
    }

    private var submitSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Enviar revisão para o GitHub").font(.headline)
            if let loaded = session.loaded {
                Text("\(loaded.github.id.slug) · PR #\(loaded.github.id.number) · \(loaded.metadata.head.sha.prefix(12))")
                    .font(.caption.monospaced())
            }
            Picker("Modo de envio", selection: $pending) {
                Text("Rascunho no GitHub (Pending)").tag(true)
                Text("Publicar agora").tag(false)
            }.pickerStyle(.segmented).tint(selectionTint)
            if !pending {
                Picker("Decisão", selection: $event) {
                    Text("Comentar").tag(PullRequestReviewEvent.comment)
                    Text("Aprovar").tag(PullRequestReviewEvent.approve)
                    Text("Pedir mudanças").tag(PullRequestReviewEvent.requestChanges)
                }.pickerStyle(.segmented).tint(selectionTint)
            }
            Text("Comentário geral do PR")
            TextEditor(text: Binding(get: { session.annotation.summary },
                                     set: { session.annotation.summary = $0; session.save() }))
                .frame(height: 110).border(.secondary.opacity(0.25))
            let notes = session.annotation.drafts.filter { $0.side == nil && !$0.body.isEmpty }
            let inline = session.annotation.drafts.filter { $0.side != nil && !$0.body.isEmpty }
            if !notes.isEmpty {
                Text(notes.map { "\($0.path):L\($0.line)" }.joined(separator: "\n")).font(.caption.monospaced())
                Text("Essas notas vão no comentário geral.").font(.caption).foregroundStyle(.secondary)
            }
            Text("\(inline.count) comentários inline em \(Set(inline.map(\.path)).count) arquivos")
                .font(.caption.monospaced())
            if let error = session.error {
                Text(error).foregroundStyle(accent).font(.caption)
            }
            HStack {
                if session.sending { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancelar", role: .cancel) { session.showSubmit = false }
                if session.stale {
                    Button("Atualizar Pull Request") { session.showSubmit = false; session.reload() }
                } else if session.annotation.sendStarted == true && !session.sending {
                    if let url = URL(string: session.launch.link) { Link("Conferir no GitHub", destination: url) }
                    Button("Conferi. Permitir nova tentativa", action: session.retryAfterVerification)
                } else {
                    let hasBody = !session.annotation.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !notes.isEmpty
                    Button {
                        session.submit(pending ? nil : event)
                    } label: {
                        ProminentActionLabel(title: pending ? "Salvar rascunho" : "Publicar revisão")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .disabled((!hasBody && inline.isEmpty && (pending || event != .approve)) ||
                              (!pending && event == .requestChanges && !hasBody))
                }
            }
        }.padding(22).frame(width: 550).background(paper).disabled(session.sending)
            .interactiveDismissDisabled(session.sending)
    }
}

private struct ProjectEntry: Identifiable {
    let path: String
    let name: String
    let children: [String]
    var id: String { path }

    static func entries(paths: [String], prefix: String) -> [Self] {
        let immediate = Dictionary(grouping: paths) { String($0.dropFirst(prefix.count).split(separator: "/", maxSplits: 1)[0]) }
        return immediate.map { name, paths in
            let path = prefix + name
            let directory = paths.first?.hasPrefix(path + "/") == true
            return Self(path: path, name: name, children: directory ? paths : [])
        }.sorted {
            if $0.children.isEmpty != $1.children.isEmpty { return !$0.children.isEmpty }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

private struct ProjectFiles: View {
    let paths: [String]
    let prefix: String
    let row: (ProjectEntry) -> AnyView

    var body: AnyView {
        AnyView(ForEach(ProjectEntry.entries(paths: paths, prefix: prefix)) { entry in
            if entry.children.isEmpty { row(entry) }
            else { FolderBranch(entry: entry, row: row) }
        })
    }
}

private struct FolderBranch: View {
    let entry: ProjectEntry
    let row: (ProjectEntry) -> AnyView
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if expanded {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ProjectFiles(paths: entry.children, prefix: entry.path + "/", row: row)
                }
            }
        } label: {
            Label(entry.name, systemImage: "folder").font(.caption.monospaced())
        }
    }
}

private struct CallBranch: View {
    @ObservedObject var session: PullRequestSession
    let call: PullRequestSession.Call
    let incoming: Bool
    @State private var expanded = false
    @State private var descendants: [PullRequestSession.Call]?

    var body: AnyView {
        AnyView(DisclosureGroup(isExpanded: $expanded) {
            if let descendants {
                if descendants.isEmpty { Text("Sem chamadas").foregroundStyle(.secondary).font(.caption) }
                ForEach(descendants) { child in AnyView(CallBranch(session: session, call: child, incoming: incoming)) }
            } else { ProgressView().controlSize(.small) }
        } label: {
            Button("\(call.target.name) · \(call.target.url.lastPathComponent):\(call.target.line)") {
                session.navigate(call.target)
            }.buttonStyle(.plain).font(.caption.monospaced())
        }.task(id: expanded) {
            if expanded && descendants == nil { descendants = await session.expand(call, incoming: incoming) }
        })
    }
}

private struct SearchPullRequest: View {
    @ObservedObject var session: PullRequestSession
    let kind: PullRequestSession.QuickSearch
    @State private var query = ""
    @FocusState private var focus: Bool

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField(kind == .files ? "Ir para arquivo…" : "Ir para símbolo…", text: $query)
                    .focused($focus).onSubmit(selectFirst)
                Button("Fechar", role: .cancel) { session.quickSearch = nil }
            }
            List {
                if kind == .files {
                    ForEach(matches.prefix(200), id: \.self) { path in
                        Button {
                            session.openFile(path, diff: false)
                            session.quickSearch = nil
                        } label: {
                            HStack {
                                Text(path).font(.caption.monospaced())
                                if session.loaded?.files.contains(where: { $0.id == path }) == true {
                                    Text("Alterado").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }.buttonStyle(.plain)
                    }
                } else {
                    ForEach(session.symbolResults) { target in
                        Button("\(target.name) · \(target.url.lastPathComponent):\(target.line)") {
                            session.navigate(target)
                            session.quickSearch = nil
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding().onAppear { focus = true }.task(id: query) {
            if kind == .symbols { await session.searchSymbols(query) }
        }
    }

    private var matches: [String] {
        let paths = session.loaded?.project ?? []
        let input = query.lowercased()
        if input.isEmpty { return paths }
        return paths.compactMap { path -> (String, Int)? in
            let name = path.lowercased()
            var remaining = name[...]
            var score = 0
            for character in input {
                guard let index = remaining.firstIndex(of: character) else { return nil }
                score += remaining.distance(from: remaining.startIndex, to: index)
                remaining = remaining[remaining.index(after: index)...]
            }
            return (path, score)
        }.sorted { lhs, rhs in lhs.1 == rhs.1 ? lhs.0 < rhs.0 : lhs.1 < rhs.1 }.map(\.0)
    }

    private func selectFirst() {
        if kind == .files, let path = matches.first {
            session.openFile(path, diff: false)
        } else if kind == .symbols, let first = session.symbolResults.first {
            session.navigate(first)
        } else { return }
        session.quickSearch = nil
    }
}
