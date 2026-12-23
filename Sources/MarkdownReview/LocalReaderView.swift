import AppKit
import ReviewCore
import SwiftUI

struct LocalReaderView: View {
    @Bindable var reader: LocalReader
    let open: () -> Void
    let openOutside: (URL, String?) -> Void
    @State private var navigationVisible = true

    private let panel = ReviewPalette.color(light: 0xf7f3ed, dark: 0x302d2a)
    private let accent = ReviewPalette.color(light: 0x9c3b1f, dark: 0xffa384)

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            DocumentSidebarLayout(
                showsNavigation: navigationVisible && hasNavigation,
                showsFeedback: reader.commentsVisible && reader.activeFile != nil,
                panelColor: panel,
                initialFeedbackWidth: 305
            ) {
                sidebar
            } document: {
                if let file = reader.activeFile {
                    canvas(file)
                } else {
                    ContentUnavailableView {
                        Label(reader.loadFailed ? "Não foi possível ler a aula" : "Nenhum Markdown nesta pasta",
                              systemImage: "doc.text")
                    } actions: {
                        Button("Abrir…", action: open)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } feedback: {
                if let file = reader.activeFile {
                    comments(file).id(file.id)
                }
            }
        }
        .background(ReviewPalette.paper)
        .tint(accent)
        .alert("Markdown Review", isPresented: Binding(
            get: { reader.message != nil }, set: { if !$0 { reader.message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(reader.message ?? "")
        }
        .alert("Abrir fora da pasta?", isPresented: Binding(
            get: { reader.externalPage != nil }, set: { if !$0 { reader.externalPage = nil } }
        ), presenting: reader.externalPage) { target in
            Button("Abrir em outra janela") { openOutside(target.url, target.fragment) }
            Button("Cancelar", role: .cancel) {}
        } message: { target in
            Text(target.url.path)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            if hasNavigation {
                let label = navigationVisible ? "Ocultar navegação" : "Mostrar navegação"
                Button(label, systemImage: DocumentSidebar.navigation.symbol) { navigationVisible.toggle() }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(navigationVisible ? accent : Color.primary)
                    .accessibilityIdentifier("navigation-sidebar-toggle")
                    .help(label)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Markdown Review").font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(reader.activeFile?.name ?? reader.title)
                    .font(.headline)
                    .lineLimit(1)
            }
            HStack(spacing: 4) {
                Button(action: reader.back) {
                    Image(systemName: "chevron.left")
                }
                .disabled(!reader.canGoBack)
                .accessibilityLabel("Voltar")
                .help("Voltar")
                Button(action: reader.forward) {
                    Image(systemName: "chevron.right")
                }
                .disabled(!reader.canGoForward)
                .accessibilityLabel("Avançar")
                .help("Avançar")
            }
            Spacer()
            Button("Abrir…", systemImage: "folder", action: open)
            if let file = reader.activeFile {
                Toggle(isOn: $reader.commentsVisible) {
                    Label(file.canCommentInDocument ? "Comentários (\(file.entries.count))" : "Comentários", systemImage: "bubble")
                }
                .toggleStyle(.button)
                .accessibilityIdentifier("feedback-sidebar-toggle")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var showsTree: Bool { reader.library.root != nil || reader.library.nodes.count > 1 }
    private var hasNavigation: Bool { showsTree || reader.activeFile?.document.sections.isEmpty == false }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsTree {
                if reader.library.root != nil {
                    Text(reader.title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .padding([.top, .horizontal], 14)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(reader.library.nodes) { node in
                            LocalFileRow(reader: reader, node: node)
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: reader.activeFile?.document.sections.isEmpty == false ? 260 : .infinity)
            }
            if let file = reader.activeFile, !file.document.sections.isEmpty {
                if showsTree { Divider() }
                Text("Sumário")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding([.top, .horizontal], 14)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(file.document.sections) { section in
                            Button {
                                reader.selectSection(section, in: file)
                            } label: {
                                Text(section.title)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, CGFloat(min(section.level - 1, 4)) * 8)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                }
                .id(file.id)
            }
            Spacer(minLength: 0)
        }
    }

    private func canvas(_ file: ReviewFile) -> some View {
        DocumentCanvas(
            file: file, commentsEnabled: file.canCommentInDocument, saved: file.allAnchors, active: file.activeAnchors,
            jumpRequest: file.jumpRequest, location: nil, widthMode: .full,
            reader: .init(request: reader.position, link: { reader.link($0, in: file, scroll: $1) },
                          scrolled: { reader.scrolled($0, in: file) }),
            openReference: { _ in }
        )
        .id(file.id)
    }

    @ViewBuilder private func comments(_ file: ReviewFile) -> some View {
        if file.canCommentInDocument {
            editableComments(file)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Comentários")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(LocalMarkdown.Failure.folderAuthorizationRequired.localizedDescription)
                Button("Abrir pasta…", action: open)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
    }

    private func editableComments(_ file: ReviewFile) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Comentários \(file.entries.count)")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let error = reader.notesError(for: file) {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let draft = file.draft {
                editor(file, draft: draft)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if file.entries.isEmpty && file.draft == nil {
                        Text("Selecione texto ou use o + de um bloco para comentar.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(file.entries) { entry in
                        note(entry, in: file)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            Text("Arquivo de comentários")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(reader.notesPath(for: file))
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .help("Se esta pasta for compartilhada ou versionada, as anotações podem acompanhar o material.")
        }
        .padding(14)
    }

    private func editor(_ file: ReviewFile, draft: ReviewFile.Draft) -> some View {
        @Bindable var file = file
        return VStack(alignment: .leading, spacing: 8) {
            Text(draft.existing == nil ? "Novo comentário" : "Editar comentário")
                .font(.headline)
            if let target = draft.targets.first {
                Text(target.preview)
                    .lineLimit(3)
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $file.draftText)
                .font(.body)
                .frame(height: 84)
                .accessibilityLabel("Texto do comentário")
            HStack {
                Button("Cancelar") { file.cancelDraft() }
                Button("Copiar") { copy(file.draftText) }
                    .disabled(file.draftText.isEmpty)
                Spacer()
                Button {
                    _ = reader.save(file)
                } label: {
                    ProminentActionLabel(title: "Salvar")
                }
                .disabled(!file.canSaveDraft)
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func note(_ entry: ReviewFile.Entry, in file: ReviewFile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if reader.isOld(entry) {
                    Label("Versão anterior", systemImage: "clock.arrow.circlepath")
                } else if let target = entry.comment.targets.first {
                    Text(target.lineLabel)
                }
                Spacer()
                Menu {
                    if !reader.isOld(entry) {
                        Button("Localizar") { file.select(entry) }
                    }
                    Button("Editar") { file.edit(entry) }
                    Button("Copiar texto") { copy(entry.comment.body) }
                    Button("Excluir", role: .destructive) { reader.remove(entry, in: file) }
                } label: { Image(systemName: "ellipsis") }
                .fixedSize()
                .accessibilityLabel("Ações do comentário")
                .disabled(file.draft != nil)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ForEach(Array(entry.comment.targets.enumerated()), id: \.offset) { _, target in
                Text(target.preview).italic().foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text(entry.comment.body).textSelection(.enabled)
            if !reader.isOld(entry) {
                Button("Localizar") { file.select(entry) }
                    .buttonStyle(.link)
                    .disabled(file.draft != nil)
            }
        }
        .padding(10)
        .background(ReviewPalette.surface, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(accent.opacity(file.selectedID == entry.id ? 0.45 : 0.13)))
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct LocalFileRow: View {
    @Bindable var reader: LocalReader
    let node: LocalMarkdown.Node

    var body: some View {
        if let children = node.children {
            DisclosureGroup(isExpanded: Binding(
                get: { reader.expanded.contains(node.url) },
                set: { if $0 { reader.expanded.insert(node.url) } else { reader.expanded.remove(node.url) } }
            )) {
                ForEach(children) { child in LocalFileRow(reader: reader, node: child) }
            } label: {
                Label(node.url.lastPathComponent, systemImage: "folder")
                    .lineLimit(1)
                    .help(node.url.lastPathComponent)
            }
        } else {
            let active = reader.activeFile?.sourceURL == node.url
            Button {
                reader.open(node.url)
            } label: {
                Label(node.url.lastPathComponent, systemImage: "doc.text")
                    .fontWeight(active ? .semibold : .regular)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(.tint.opacity(active ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 6))
            .accessibilityAddTraits(active ? .isSelected : [])
            .help(node.url.path)
        }
    }
}
