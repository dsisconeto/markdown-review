import SwiftUI
import ReviewCore

private let ink = Color(red: 0.15, green: 0.14, blue: 0.12)
private let muted = Color(red: 0.40, green: 0.37, blue: 0.32)
private let line = Color(red: 0.90, green: 0.87, blue: 0.82)
private let paper = Color(red: 0.988, green: 0.984, blue: 0.973)
private let sidebar = Color(red: 0.961, green: 0.949, blue: 0.925)
private let accent = Color(red: 0.63, green: 0.23, blue: 0.15)
private let approval = Color(red: 0.13, green: 0.40, blue: 0.26)
private let wash = Color(red: 0.974, green: 0.909, blue: 0.874)

struct ReviewView: View {
    @Bindable var session: ReviewSession
    let open: () -> Void
    let finish: () -> Void

    var body: some View {
        let file = session.activeFile
        return VStack(spacing: 0) {
            HStack(spacing: 11) {
                AppMark(size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Markdown Review")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(0.5)
                        .foregroundStyle(muted)
                    Text(file.sourceURL.lastPathComponent)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(file.sourceURL.path)
                }
                Spacer(minLength: 10)
                Button("Abrir…", systemImage: "folder", action: open)
                    .buttonStyle(ReviewButtonStyle())
                Button(
                    session.decisionTitle,
                    systemImage: session.decision == .approved ? "checkmark" : "arrow.uturn.backward",
                    action: finish
                )
                .buttonStyle(ReviewButtonStyle(fill: session.decision == .approved ? approval : accent))
                .disabled(session.hasDraft)
                .help(session.hasDraft ? "Salve ou cancele os comentários em edição antes de concluir." : "")
            }
            .padding(.horizontal, 21)
            .frame(height: 61)
            .background(paper)
            Rectangle().fill(line).frame(height: 1)

            HStack(spacing: 0) {
                if !session.tree.isEmpty {
                    FileSidebar(session: session)
                        .frame(width: 220)
                        .frame(maxHeight: .infinity)
                        .background(sidebar)
                    Rectangle().fill(line).frame(width: 1)
                }
                DocumentCanvas(
                    file: file, saved: file.allAnchors,
                    active: file.activeAnchors, jumpRequest: file.jumpRequest
                )
                .id(file.id)
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(line).frame(width: 1)
                CommentSidebar(file: file)
                    .id(file.id)
                    .frame(width: 322)
                    .frame(maxHeight: .infinity)
                    .background(sidebar)
            }
        }
        .foregroundStyle(ink)
    }
}

private struct FileSidebar: View {
    let session: ReviewSession

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Arquivos")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(session.files.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(muted)
                    .accessibilityLabel("\(session.files.count) arquivos")
            }
            .padding(.horizontal, 16)
            .frame(height: 59)
            Rectangle().fill(line).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(session.tree) { node in
                        FileTreeRow(node: node, session: session)
                    }
                }
                .padding(10)
            }
        }
    }
}

private struct FileTreeRow: View {
    let node: ReviewTreeNode
    let session: ReviewSession
    @State private var expanded = true

    var body: some View {
        if let file = node.file {
            let selected = session.activeFile.id == file.id
            Button {
                session.activeFile = file
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "doc.text").accessibilityHidden(true)
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 2)
                    if file.draft != nil {
                        Image(systemName: "pencil").accessibilityLabel("Comentário em edição")
                    }
                    if !file.entries.isEmpty {
                        Text("\(file.entries.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .accessibilityLabel("\(file.entries.count) comentários")
                    }
                }
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? accent : ink)
                .padding(.horizontal, 8)
                .frame(height: 29)
                .background(selected ? wash : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(file.sourceURL.path)
        } else {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(node.children) { child in
                        FileTreeRow(node: child, session: session)
                    }
                }
            } label: {
                Label(node.name, systemImage: "folder")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }
}

private struct CommentSidebar: View {
    @Bindable var file: ReviewFile

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 9) {
                Text("Comentários").font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("\(file.entries.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(muted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.55), in: Capsule())
                    .accessibilityLabel("\(file.entries.count) comentários")
                Spacer()
            }
            .padding(.horizontal, 19)
            .frame(height: 59)
            Rectangle().fill(line).frame(height: 1)

            if file.entries.isEmpty && file.draft == nil {
                Spacer()
                VStack(spacing: 11) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 23, weight: .regular))
                        .foregroundStyle(accent)
                        .frame(width: 53, height: 53)
                        .background(wash, in: RoundedRectangle(cornerRadius: 15))
                        .accessibilityHidden(true)
                    Text("Nenhum comentário")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Selecione um trecho ou use o botão + ao lado de um elemento.")
                        .font(.system(size: 12))
                        .lineSpacing(3)
                        .foregroundStyle(muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 205)
                }
                .padding(.bottom, 47)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        if let draft = file.draft {
                            CommentComposer(
                                draft: draft, text: $file.draftText,
                                canSave: file.canSaveDraft, save: file.commitDraft, cancel: file.cancelDraft
                            )
                        }
                        ForEach(file.entries) { entry in
                            CommentCard(
                                entry: entry, selected: file.selectedID == entry.id && file.draft == nil,
                                select: { file.select(entry) }, edit: { file.edit(entry) },
                                remove: { file.remove(entry) }
                            )
                            .disabled(file.draft != nil)
                        }
                    }
                    .padding(14)
                }
            }

            Rectangle().fill(line).frame(height: 1)
            HStack(spacing: 7) {
                Image(systemName: "lock").font(.system(size: 10))
                Text("Markdown somente leitura")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
            }
            .foregroundStyle(muted)
            .padding(.horizontal, 17)
            .frame(height: 36)
        }
    }
}

private struct CommentComposer: View {
    let draft: ReviewFile.Draft
    @Binding var text: String
    let canSave: Bool
    let save: () -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(draft.existing == nil ? "Novo comentário" : "Editar comentário")
                .font(.system(size: 14, weight: .semibold))
            TargetPreview(targets: draft.targets)
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(height: 100)
                .background(.white, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? accent.opacity(0.6) : line))
                .accessibilityLabel("Texto do comentário")
                .focused($focused)
            HStack(spacing: 6) {
                Spacer()
                Button("Cancelar", action: cancel)
                    .buttonStyle(ReviewButtonStyle())
                Button("Salvar", action: save)
                    .buttonStyle(ReviewButtonStyle(fill: accent))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSave)
            }
        }
        .padding(12)
        .background(paper, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(0.30)))
        .onAppear { focused = true }
    }
}

private struct CommentCard: View {
    let entry: ReviewFile.Entry
    let selected: Bool
    let select: () -> Void
    let edit: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            Button(action: select) {
                VStack(alignment: .leading, spacing: 9) {
                    TargetPreview(targets: entry.comment.targets)
                    Text(entry.comment.body)
                        .font(.system(size: 13))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Mostrar o trecho no documento")

            Menu {
                Button("Editar comentário", systemImage: "pencil", action: edit)
                Button("Excluir comentário", systemImage: "trash", role: .destructive, action: remove)
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Ações do comentário")
            .accessibilityLabel("Ações do comentário")
            .padding(.top, 5)
            .padding(.trailing, 5)
        }
        .background(selected ? wash.opacity(0.65) : paper, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? accent.opacity(0.28) : line))
    }
}

private struct TargetPreview: View {
    let targets: [ReviewTarget]

    var body: some View {
        if let first = targets.first {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: first.kind == "image" ? "photo" : "text.alignleft")
                    Text(lineLabel(first))
                }
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(accent)
                let preview = first.preview.trimmingCharacters(in: .whitespacesAndNewlines)
                if !preview.isEmpty {
                    Text(preview)
                        .font(.system(size: 11))
                        .foregroundStyle(muted)
                        .lineLimit(2)
                }
            }
        }
    }

    private func lineLabel(_ first: ReviewTarget) -> String {
        let end = targets.last?.sourceRange.end.line ?? first.sourceRange.end.line
        let start = first.sourceRange.start.line
        return start == end ? "Linha \(start)" : "Linhas \(start)–\(end)"
    }
}

struct WelcomeView: View {
    let open: () -> Void

    var body: some View {
        VStack(spacing: 15) {
            AppMark(size: 57)
                .padding(.bottom, 4)
            Text("Markdown Review")
                .font(.system(size: 33, weight: .regular, design: .serif))
            Text("Abra uma spec e comente sobre o trecho que precisa de atenção.")
                .font(.system(size: 13))
                .foregroundStyle(muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 265)
            Button("Abrir Markdown…", systemImage: "folder", action: open)
                .buttonStyle(ReviewButtonStyle(fill: accent))
                .padding(.top, 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(paper)
        .foregroundStyle(ink)
    }
}

private struct AppMark: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "doc.text.magnifyingglass")
            .font(.system(size: size * 0.49, weight: .medium))
            .foregroundStyle(accent)
            .frame(width: size, height: size)
            .background(wash, in: RoundedRectangle(cornerRadius: size * 0.23))
            .accessibilityHidden(true)
    }
}

private struct ReviewButtonStyle: ButtonStyle {
    var fill: Color? = nil
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(fill == nil ? ink : .white)
            .padding(.horizontal, 11)
            .frame(height: 31)
            .background(
                fill ?? Color.white.opacity(0.45),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(fill == nil ? line : .clear))
            .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.45)
    }
}
