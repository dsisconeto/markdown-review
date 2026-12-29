import AppKit
import SwiftUI
import ReviewCore

private let ink = ReviewPalette.ink
private let muted = ReviewPalette.muted
private let line = ReviewPalette.line
private let paper = ReviewPalette.paper
private let sidebar = ReviewPalette.sidebar
private let accent = ReviewPalette.accent
private let approval = ReviewPalette.approval
private let wash = ReviewPalette.wash

enum ReviewHeaderLayout {
    static func showsWidthButtonTitle(
        headerWidth: CGFloat,
        hasLiveControls: Bool,
        hasReviewActions: Bool,
        sidebarControlCount: Int
    ) -> Bool {
        guard headerWidth > 0 else { return true }
        let minimumWidth: CGFloat = (hasReviewActions ? 720 : 500) + (hasLiveControls ? 110 : 0)
            + CGFloat(sidebarControlCount) * 46
        return headerWidth >= minimumWidth
    }
}

struct ReviewView: View {
    @Bindable var session: ReviewSession
    let open: () -> Void
    let finish: () -> Void
    let submit: (ReviewInteraction.Action) -> Void
    @State private var navigationVisible = true
    @State private var instructionsHeight: CGFloat = 18
    @State private var headerWidth: CGFloat = 0

    var body: some View {
        let file = session.activeFile
        let showsNavigationToggle = file.map(hasNavigation) ?? false
        let showsFeedbackToggle = file.map(hasFeedback) ?? false
        return VStack(spacing: 0) {
            HStack(spacing: 11) {
                AppMark(size: 34)
                if showsNavigationToggle {
                    sidebarButton(.navigation, title: "navegação", visible: navigationVisible) {
                        navigationVisible.toggle()
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Markdown Review")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(0.5)
                        .foregroundStyle(muted)
                    Text(session.interaction?.title ?? file?.name ?? session.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if session.interaction?.title != nil, let file {
                        Text(file.name)
                            .font(.system(size: 11))
                            .foregroundStyle(muted)
                            .lineLimit(1)
                            .help(file.locationLabel)
                    }
                }
                Spacer(minLength: 10)
                if session.liveDirectory != nil {
                    Button(session.liveFrozen ? "Retomar" : "Congelar",
                           systemImage: session.liveFrozen ? "play" : "pause", action: session.toggleLiveFreeze)
                        .buttonStyle(ReviewButtonStyle())
                        .help("Controla o envio de comentários e a atualização do documento.")
                }
                Button(action: session.search.open) {
                    Image(systemName: "magnifyingglass")
                }
                .buttonStyle(ReviewButtonStyle())
                .accessibilityLabel("Buscar texto")
                .help("Buscar texto (⌘F)")
                .disabled(file == nil)
                if session.showsMarkdownWidthToggle {
                    let showsWidthTitle = ReviewHeaderLayout.showsWidthButtonTitle(
                        headerWidth: headerWidth,
                        hasLiveControls: session.liveDirectory != nil,
                        hasReviewActions: session.interaction == nil,
                        sidebarControlCount: (showsNavigationToggle ? 1 : 0) + (showsFeedbackToggle ? 1 : 0)
                    )
                    Button(action: session.toggleMarkdownWidth) {
                        if showsWidthTitle {
                            Label(session.markdownWidth.nextActionTitle,
                                  systemImage: session.markdownWidth.nextActionSymbol)
                                .fixedSize(horizontal: true, vertical: false)
                        } else {
                            Image(systemName: session.markdownWidth.nextActionSymbol)
                        }
                    }
                    .buttonStyle(ReviewButtonStyle())
                    .accessibilityLabel(session.markdownWidth.nextActionTitle)
                    .help(session.markdownWidth.nextActionTitle)
                }
                if showsFeedbackToggle, let file {
                    sidebarButton(.feedback, title: feedbackTitle(file), visible: session.feedbackSidebarVisible) {
                        session.feedbackSidebarVisible.toggle()
                    }
                }
                if session.interaction == nil {
                    Button("Abrir…", systemImage: "folder", action: open)
                        .buttonStyle(ReviewButtonStyle())
                    Button(
                        session.decisionTitle,
                        systemImage: session.agentInterruption != nil && !session.readingOnly
                            ? "square.and.arrow.up" : (requestsChanges ? "arrow.uturn.backward" : "checkmark"),
                        action: finish
                    )
                    .buttonStyle(ReviewButtonStyle(fill: requestsChanges ? accent : approval))
                    .disabled(session.finishBlocker != nil)
                    .help(session.finishBlocker ?? "")
                }
            }
            .padding(.horizontal, 21)
            .frame(height: 61)
            .background(paper)
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.width
            } action: { width in
                headerWidth = width
            }
            Rectangle().fill(line).frame(height: 1)

            if file != nil && session.search.isOpen {
                searchBar
                Rectangle().fill(line).frame(height: 1)
            }

            if let interruption = session.agentInterruption {
                HStack(spacing: 10) {
                    Text(interruption.description).fontWeight(.semibold)
                    if !session.readingOnly {
                        Text("Você pode continuar revisando e exportar os comentários em JSON.")
                    }
                    Spacer()
                }
                .font(.system(size: 12))
                .foregroundStyle(accent)
                .padding(.horizontal, 21)
                .padding(.vertical, 8)
                .background(sidebar)
                Rectangle().fill(line).frame(height: 1)
            }

            if session.liveDirectory != nil {
                HStack(spacing: 10) {
                    Text(session.liveStatus).fontWeight(.semibold)
                    if let message = session.liveError ?? session.liveMessage {
                        Text(message).textSelection(.enabled)
                    }
                    Spacer()
                }
                .font(.system(size: 12))
                .foregroundStyle(session.liveError == nil ? muted : accent)
                .padding(.horizontal, 21)
                .padding(.vertical, 8)
                .background(sidebar)
                Rectangle().fill(line).frame(height: 1)
            }

            if let instructions = session.interaction?.instructions, !instructions.isEmpty {
                ScrollView {
                    Text(instructions)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onGeometryChange(for: CGFloat.self) { geometry in
                            geometry.size.height
                        } action: { height in
                            instructionsHeight = height
                        }
                }
                .font(.system(size: 13))
                .frame(height: min(max(instructionsHeight, 18), 90))
                .padding(.horizontal, 21)
                .padding(.vertical, 12)
                .background(sidebar)
                Rectangle().fill(line).frame(height: 1)
            }

            if let file {
                documentLayout(file: file)
            } else {
                VStack(spacing: 0) {
                    if let interaction = session.interaction, !interaction.fields.isEmpty {
                        InteractionFields(fields: interaction.fields, values: $session.values)
                            .frame(maxWidth: 570)
                    }
                    if session.showsGeneralComment {
                        GeneralCommentField(text: $session.generalComment, label: "Comentário geral")
                            .frame(maxWidth: 570)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(18)
                .background(paper)
            }

            if let interaction = session.interaction {
                Rectangle().fill(line).frame(height: 1)
                ViewThatFits(in: .horizontal) {
                    actionButtons(interaction.actions)
                        .fixedSize(horizontal: true, vertical: false)
                    ScrollView(.horizontal) {
                        actionButtons(interaction.actions)
                    }
                    .scrollIndicators(.hidden)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 21)
                .padding(.vertical, 12)
                .background(sidebar)
            }
        }
        .foregroundStyle(ink)
        .task {
            guard session.liveDirectory != nil else { return }
            while !Task.isCancelled {
                session.processLive()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func sidebarButton(_ side: DocumentSidebar, title: String, visible: Bool, action: @escaping () -> Void) -> some View {
        let label = (visible ? "Ocultar " : "Mostrar ") + title
        return Button(action: action) {
            Image(systemName: side.symbol)
                .foregroundStyle(visible ? accent : ink)
        }
        .buttonStyle(ReviewButtonStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier("\(side.rawValue)-sidebar-toggle")
        .help(label)
    }

    private var searchBar: some View {
        let search = session.search
        return HStack(spacing: 8) {
            SearchField(query: search.query, focusRequest: search.focusRequest,
                        change: { search.setQuery($0, session: session) },
                        move: { search.move($0, in: session) }, close: session.closeSearch)
                .frame(minWidth: 110, idealWidth: 220, maxWidth: 260)
            if session.allFiles.count > 1 {
                Picker("Escopo da busca", selection: Binding(
                    get: { search.scope }, set: { search.setScope($0, session: session) }
                )) {
                    Text("Neste arquivo").tag(SessionSearch.Scope.currentFile)
                    Text("Todos").tag(SessionSearch.Scope.allFiles)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Spacer(minLength: 4)
            if let label = search.fileLabel(in: session) {
                Text(label)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(label)
            }
            Text(searchStatus(search))
                .monospacedDigit()
                .fixedSize()
            searchButton("chevron.up", label: "Resultado anterior (⇧⌘G)") { search.move(-1, in: session) }
                .disabled(search.results.isEmpty)
            searchButton("chevron.down", label: "Próximo resultado (⌘G)") { search.move(1, in: session) }
                .disabled(search.results.isEmpty)
            searchButton("xmark", label: "Fechar busca (Esc)", action: session.closeSearch)
        }
        .font(.system(size: 12))
        .foregroundStyle(muted)
        .padding(.horizontal, 21)
        .padding(.vertical, 6)
        .background(sidebar)
    }

    private func searchStatus(_ search: SessionSearch) -> String {
        if search.query.isEmpty { return "" }
        if search.indexFailed { return "Não foi possível buscar" }
        if search.indexRequest != nil { return "Buscando…" }
        let count = search.results.count
        if count == 0 { return "Nenhum resultado" }
        if let selection = search.selection { return "\(selection + 1) de \(count)" }
        return count == 1 ? "1 resultado" : "\(count) resultados"
    }

    private func searchButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(label)
        .help(label)
    }

    private func documentLayout(file: ReviewFile) -> some View {
        let revision = file.documentRevision
        return DocumentSidebarLayout(
            showsNavigation: navigationVisible && hasNavigation(file),
            keepsNavigationMounted: true,
            showsFeedback: session.feedbackSidebarVisible && hasFeedback(file),
            panelColor: sidebar
        ) {
            ReviewNavigationSidebar(session: session, file: file)
        } document: {
            DocumentCanvas(
                file: file, commentsEnabled: session.allowsInlineComments(file), saved: file.allAnchors,
                active: file.activeAnchors, jumpRequest: file.jumpRequest, location: file.sourceLocation,
                widthMode: session.effectiveMarkdownWidth(for: file),
                search: session.search.canvas(for: file), searchRequest: session.search.indexRequest,
                receiveSearchIndex: { blocks, requestID in
                    session.receiveSearchIndex(blocks, requestID: requestID, from: file, revision: revision)
                }, openReference: session.open
            )
            .id("\(file.id):\(file.documentRevision)")
        } feedback: {
            feedbackSidebar(file)
        }
    }

    private var fields: [ReviewInteraction.Field] { session.interaction?.fields ?? [] }

    private func hasNavigation(_ file: ReviewFile) -> Bool {
        !session.tree.isEmpty || !file.document.sections.isEmpty
    }

    private func hasFeedback(_ file: ReviewFile) -> Bool {
        !fields.isEmpty || !file.findings.isEmpty || session.allowsInlineComments(file)
            || session.showsGeneralComment || file.isReadOnly
    }

    private func feedbackTitle(_ file: ReviewFile) -> String {
        if !fields.isEmpty { return "campos da revisão" }
        if !file.findings.isEmpty { return "itens da revisão" }
        if session.allowsInlineComments(file) || session.showsGeneralComment { return "comentários" }
        return "painel de revisão"
    }

    private func feedbackSidebar(_ file: ReviewFile) -> some View {
        let documentControls = !file.findings.isEmpty || session.allowsInlineComments(file)
        return VStack(spacing: 0) {
            if !fields.isEmpty && documentControls {
                Picker("Painel", selection: $session.showsFieldsSidebar) {
                    Text("Campos").tag(true)
                    Text(file.findings.isEmpty ? "Comentários" : "Itens").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(12)
            }
            if !fields.isEmpty && (session.showsFieldsSidebar || !documentControls) {
                InteractionFields(fields: fields, values: $session.values)
            } else if !file.findings.isEmpty {
                FindingsSidebar(file: file, interaction: session.interaction).id(file.id)
            } else if session.allowsInlineComments(file) {
                CommentSidebar(file: file, live: session.liveDirectory != nil && !session.liveFrozen,
                               searchOpen: session.search.isOpen).id(file.id)
            } else if file.isReadOnly {
                VStack(alignment: .leading) {
                    Text(file.role == .reading ? "Conteúdo informativo" : "Arquivo de referência")
                        .font(.system(size: 17, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                }
                .padding(.horizontal, 19)
                .padding(.top, 17)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer()
            }
            if session.showsGeneralComment {
                Rectangle().fill(line).frame(height: 1)
                generalCommentField
            }
        }
    }

    private var generalCommentField: some View {
        let label = session.interaction == nil ? "Comentário geral da revisão" : "Comentário geral"
        let send: (() -> Void)? = session.liveDirectory == nil ? nil : { session.sendGeneralComment() }
        return GeneralCommentField(text: $session.generalComment, label: label,
                                   send: send, canSend: session.canSendGeneralComment)
    }

    private func actionButtons(_ actions: [ReviewInteraction.Action]) -> some View {
        HStack(spacing: 8) {
            ForEach(actions) { action in
                let blocker = session.actionBlocker(action)
                Button(action.label, role: action.style == .destructive ? .destructive : nil) { submit(action) }
                    .buttonStyle(ReviewButtonStyle(fill: action.style == .primary ? approval
                                                   : action.style == .destructive ? accent : nil))
                    .disabled(blocker != nil)
                    .help(blocker ?? "")
                    .accessibilityHint(blocker ?? "")
            }
        }
    }

    private var requestsChanges: Bool { !session.codeReview && session.decision == .changesRequested }
}

private struct InteractionFields: View {
    let fields: [ReviewInteraction.Field]
    @Binding var values: [String: InteractionValue]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                ForEach(fields) { field in
                    control(field)
                }
            }
            .font(.system(size: 13))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
    }

    @ViewBuilder private func control(_ field: ReviewInteraction.Field) -> some View {
        switch field.type {
        case .toggle:
            Toggle(field.label, isOn: Binding(
                get: { values[field.id] == .boolean(true) },
                set: { values[field.id] = .boolean($0) }
            ))
        case .text:
            VStack(alignment: .leading, spacing: 5) {
                Text(field.label).fontWeight(.semibold).accessibilityHidden(true)
                TextField(field.label, text: text(field.id), prompt: Text(""))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(field.label)
            }
        case .multiline:
            VStack(alignment: .leading, spacing: 6) {
                Text(field.label).fontWeight(.semibold)
                TextEditor(text: text(field.id))
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .frame(height: 80)
                    .background(ReviewPalette.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(line).allowsHitTesting(false))
                    .accessibilityLabel(field.label)
            }
        case .choice:
            Picker(field.label, selection: Binding(
                get: { values[field.id]?.string },
                set: { values[field.id] = $0.map(InteractionValue.text) }
            )) {
                Text("Selecione…").tag(nil as String?)
                ForEach(field.options ?? []) { option in
                    Text(option.label).tag(Optional(option.id))
                }
            }
            .pickerStyle(.menu)
        }
    }

    private func text(_ id: String) -> Binding<String> {
        Binding(get: { values[id]?.string ?? "" }, set: { values[id] = .text($0) })
    }
}

private struct GeneralCommentField: View {
    @Binding var text: String
    var label = "Comentário geral da revisão"
    var send: (() -> Void)?
    var canSend = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .accessibilityHidden(true)
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(5)
                .frame(height: 64)
                .background(ReviewPalette.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(line).allowsHitTesting(false))
                .accessibilityLabel("\(label), opcional")
            if let send {
                Button("Enviar à IA", action: send)
                    .buttonStyle(ReviewButtonStyle())
                    .disabled(!canSend)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct FindingsSidebar: View {
    let file: ReviewFile
    let interaction: ReviewInteraction?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Achados da revisão")
                .font(.system(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 19)
                .frame(height: 59)
            Rectangle().fill(line).frame(height: 1)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if file.findings.isEmpty {
                        Text("Nenhum achado neste arquivo.")
                            .font(.system(size: 13))
                            .foregroundStyle(muted)
                    }
                    ForEach(file.findings) { finding in
                        FindingCard(finding: finding, interaction: interaction, show: { file.show(finding) })
                    }
                }
                .padding(14)
            }

            if let pendingMessage {
                Rectangle().fill(line).frame(height: 1)
                Text(pendingMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(muted)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
        }
    }

    private var pendingMessage: String? {
        guard let interaction else { return "Ao concluir, os itens pendentes serão aprovados." }
        guard let option = interaction.findingActions?.first(where: { $0.id == interaction.defaultFindingAction }) else {
            return nil
        }
        return "Ao concluir, itens pendentes recebem “\(option.label)”."
    }
}

private struct FindingCard: View {
    @Bindable var finding: FindingReview
    let interaction: ReviewInteraction?
    let show: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button(action: show) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Linha \(finding.item.target.sourceRange.start.line)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accent)
                    Text(finding.item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Mostrar o achado no documento")

            if let options = interaction?.findingActions {
                adaptivePicker(choices(options))
            } else {
                adaptivePicker(Picker("Decisão", selection: $finding.decision) {
                    Text("Pendente").tag(nil as CodeReviewResult.Decision?)
                    Text("Aprovar").tag(Optional.some(CodeReviewResult.Decision.approved))
                    Text("Dispensar").tag(Optional.some(CodeReviewResult.Decision.dismissed))
                })
            }

            if interaction.map({ $0.comments?.findings == true }) ?? true {
                Text("Comentário opcional")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(muted)
                    .accessibilityHidden(true)
                TextEditor(text: $finding.comment)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(5)
                    .frame(height: 64)
                    .background(ReviewPalette.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(line).allowsHitTesting(false))
                    .accessibilityLabel("Comentário opcional para o achado da linha \(finding.item.target.sourceRange.start.line)")
            }
        }
        .padding(12)
        .background(paper, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(line).allowsHitTesting(false))
    }

    private func adaptivePicker<Choices: View>(_ picker: Choices) -> some View {
        ViewThatFits(in: .horizontal) {
            picker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
            picker.pickerStyle(.menu)
        }
        .labelsHidden()
    }

    private func choices(_ options: [ReviewInteraction.Option]) -> some View {
        Picker("Decisão", selection: $finding.actionID) {
            Text("Pendente").tag(nil as String?)
            ForEach(options) { option in
                Text(option.label).tag(Optional(option.id))
            }
        }
    }
}

enum ReviewNavigationList {
    case files, sections

    var other: Self { self == .files ? .sections : .files }

    func displayed(hasFiles: Bool, hasSections: Bool) -> Self? {
        if hasFiles && hasSections { return self }
        if hasFiles { return .files }
        if hasSections { return .sections }
        return nil
    }
}

private struct ReviewNavigationSidebar: View {
    let session: ReviewSession
    let file: ReviewFile
    @State private var preferred = ReviewNavigationList.files

    var body: some View {
        let hasFiles = !session.tree.isEmpty
        let hasSections = !file.document.sections.isEmpty
        let displayed = preferred.displayed(hasFiles: hasFiles, hasSections: hasSections)
        let canSwitch = hasFiles && hasSections
        VStack(spacing: 0) {
            if hasFiles {
                header(.files, canSwitch: canSwitch)
            }
            if displayed == .sections {
                header(.sections, canSwitch: canSwitch)
            }

            // Keep each list at the same size and identity so switching preserves
            // its native scroll position and the tree's disclosure state.
            ZStack {
                if hasFiles {
                    fileList
                        .opacity(displayed == .files ? 1 : 0)
                        .allowsHitTesting(displayed == .files)
                        .accessibilityHidden(displayed != .files)
                }
                if hasSections {
                    sectionList
                        .id(file.id)
                        .opacity(displayed == .sections ? 1 : 0)
                        .allowsHitTesting(displayed == .sections)
                        .accessibilityHidden(displayed != .sections)
                }
            }
            .frame(maxHeight: .infinity)

            if canSwitch && displayed == .files {
                Rectangle().fill(line).frame(height: 1)
                header(.sections, canSwitch: true)
            }
        }
    }

    private func header(_ list: ReviewNavigationList, canSwitch: Bool) -> some View {
        let expanded = preferred == list
        return VStack(spacing: 0) {
            if canSwitch {
                Button { preferred = preferred.other } label: {
                    headerLabel(list, expanded: expanded)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? "Expandido" : "Recolhido")
            } else {
                headerLabel(list, expanded: nil)
                    .accessibilityAddTraits(.isHeader)
            }
            if !canSwitch || list == .files || expanded {
                Rectangle().fill(line).frame(height: 1)
            }
        }
    }

    private func headerLabel(_ list: ReviewNavigationList, expanded: Bool?) -> some View {
        let containsText = session.allFiles.contains { $0.sourceURL == nil }
        let title = list == .sections ? "Sumário" : containsText ? "Documentos" : "Arquivos"
        return HStack(spacing: 8) {
            if let expanded {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 12)
                    .foregroundStyle(muted)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.system(size: expanded == nil ? 17 : 13, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            if list == .files {
                Text("\(session.allFiles.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(muted)
                    .accessibilityLabel("\(session.allFiles.count) \(title.lowercased())")
            }
        }
        .padding(.horizontal, expanded == nil ? 16 : 12)
        .frame(height: expanded == nil ? (list == .files ? 59 : 49) : 38)
    }

    private var sectionList: some View {
        let sections = file.document.sections
        let firstLevel = sections.map(\.level).min() ?? 1
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                ForEach(sections) { section in
                    Button {
                        file.jumpToSection?(section.id)
                    } label: {
                        Text(section.title)
                            .font(.system(size: 12, weight: section.level == firstLevel ? .semibold : .regular))
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .padding(.leading, 8 + CGFloat(section.level - firstLevel) * 12)
                            .padding(.trailing, 8)
                            .padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(section.title)
                    .accessibilityHint("Vai para esta seção")
                }
            }
            .padding(10)
        }
    }

    private var fileList: some View {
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

private struct FileTreeRow: View {
    let node: ReviewTreeNode
    let session: ReviewSession
    @State private var expanded = true

    private func icon(for file: ReviewFile) -> String {
        switch file.role {
        case .review, .local: file.document.format == .code ? "curlybraces" : "doc.text"
        case .reading: "info.circle"
        case .reference: "link"
        }
    }

    var body: some View {
        if let file = node.file {
            let selected = session.activeFile?.id == file.id
            Button {
                session.activeFile = file
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: icon(for: file)).accessibilityHidden(true)
                    Text(node.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 2)
                    if file.draft != nil {
                        Image(systemName: "pencil").accessibilityLabel("Comentário em edição")
                    }
                    if !file.findings.isEmpty {
                        Text("\(file.findings.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .accessibilityLabel("\(file.findings.count) achados")
                    } else if !file.entries.isEmpty {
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
            .help(file.locationLabel)
            .accessibilityHint(file.role == .reference ? "Arquivo de referência" : file.role == .reading ? "Conteúdo informativo" : "")
        } else {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(node.children) { child in
                        FileTreeRow(node: child, session: session)
                    }
                }
                .padding(.leading, 12)
            } label: {
                Label(node.name, systemImage: "folder")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .onChange(of: session.activeFile?.id) { _, fileID in
                if let fileID, node.contains(fileID: fileID) { expanded = true }
            }
        }
    }
}

private struct CommentSidebar: View {
    @Bindable var file: ReviewFile
    let live: Bool
    let searchOpen: Bool
    @FocusState private var composerFocused: Bool

    var body: some View {
        let count = file.entries.count + file.sentEntries.count
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 9) {
                Text("Comentários").font(.system(size: 17, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(muted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(ReviewPalette.surface.opacity(0.55), in: Capsule())
                    .accessibilityLabel("\(count) comentários")
                Spacer()
            }
            .padding(.horizontal, 19)
            .frame(height: 59)
            Rectangle().fill(line).frame(height: 1)

            if count == 0 && file.draft == nil {
                Spacer()
                VStack(spacing: 11) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 23, weight: .regular))
                        .foregroundStyle(accent)
                        .frame(width: 53, height: 53)
                        .background(wash, in: RoundedRectangle(cornerRadius: 15))
                        .accessibilityHidden(true)
                    Text("Nenhum comentário no texto")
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
                                canSave: file.canSaveDraft, saveTitle: live ? "Enviar à IA" : "Salvar",
                                save: file.commitDraft, cancel: file.cancelDraft, focused: $composerFocused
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
                        ForEach(file.sentEntries.reversed()) { entry in
                            VStack(alignment: .leading, spacing: 7) {
                                Label("Enviado à IA", systemImage: "paperplane")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(muted)
                                TargetPreview(targets: entry.comment.targets)
                                Text(entry.comment.body).font(.system(size: 13))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(11)
                            .background(paper, in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                    .padding(14)
                }
            }

            Rectangle().fill(line).frame(height: 1)
            HStack(spacing: 7) {
                Image(systemName: "lock").font(.system(size: 10))
                Text("Conteúdo somente leitura")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
            }
            .foregroundStyle(muted)
            .padding(.horizontal, 17)
            .frame(height: 36)
        }
        .onAppear {
            if !searchOpen && file.draft != nil { composerFocused = true }
        }
        .onChange(of: file.draft?.id) { _, id in composerFocused = id != nil }
    }
}

private struct CommentComposer: View {
    let draft: ReviewFile.Draft
    @Binding var text: String
    let canSave: Bool
    let saveTitle: String
    let save: () -> Void
    let cancel: () -> Void
    let focused: FocusState<Bool>.Binding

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
                .background(ReviewPalette.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused.wrappedValue ? accent.opacity(0.6) : line))
                .accessibilityLabel("Texto do comentário")
                .focused(focused)
            HStack(spacing: 6) {
                Spacer()
                Button("Cancelar", action: cancel)
                    .buttonStyle(ReviewButtonStyle())
                Button(saveTitle, action: save)
                    .buttonStyle(ReviewButtonStyle(fill: accent))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSave)
            }
        }
        .padding(12)
        .background(paper, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(accent.opacity(0.30)))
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
    let openPullRequest: (() -> Void)?
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            AppMark(size: 60)
            Text("Markdown Review")
                .font(.system(size: 28, design: .serif))

            VStack(spacing: 9) {
                Button(action: open) {
                    Label("Abrir pasta ou arquivo…", systemImage: "folder")
                        .frame(width: 210)
                }
                .buttonStyle(ReviewButtonStyle(fill: accent))

                if let openPullRequest {
                    Button(action: openPullRequest) {
                        Label("Revisar Pull Request…", systemImage: "arrow.triangle.pull")
                            .frame(width: 210)
                    }
                    .buttonStyle(ReviewButtonStyle())
                }
            }
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            Button(action: openSettings) {
                Label("Configurações", systemImage: "gearshape")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(muted)
            .help("Configurações")
            .padding([.top, .trailing], 18)
        }
        .background(paper)
        .foregroundStyle(ink)
    }
}

struct AgentSettingsView: View {
    @State private var appearance = ReviewAppearance(defaults: .standard)

    @State private var scope: SetupScope = .project
    @State private var copied = false

    private let background = ReviewPalette.color(light: 0xfcfbf8, dark: 0x302d2a)
    private let promptBackground = ReviewPalette.color(light: 0xf5f2ec, dark: 0x211f1d)

    private enum SetupScope: String, CaseIterable {
        case project = "Neste projeto"
        case global = "Globalmente"

        var instruction: String {
            switch self {
            case .project:
                "Configure o Markdown Review apenas para este projeto. Descubra qual arquivo de instruções persistentes seu agente lê no projeto, como AGENTS.md, e atualize esse arquivo."
            case .global:
                "Configure o Markdown Review para todos os meus projetos. Descubra qual arquivo de instruções persistentes seu agente lê no escopo do usuário e atualize esse arquivo."
            }
        }
    }

    private var prompt: String {
        let bundledCLI = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/markdown-review").path
        let fallback = FileManager.default.isExecutableFile(atPath: bundledCLI)
            ? bundledCLI : "/Applications/Markdown Review.app/Contents/MacOS/markdown-review"
        let quotedPath = "'" + fallback.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        \(scope.instruction)

        Antes de editar, execute `markdown-review --help` no Terminal do Mac e leia a saída para aprender como a CLI funciona. Se o comando não estiver no PATH, execute `\(quotedPath) --help`. Use nas instruções a CLI que você verificou.

        Preserve as regras existentes. Registre como abrir arquivos ou trechos de código, Markdown e texto em uma única sessão, como marcar conteúdo só para leitura e como aguardar minha decisão. Use a ajuda da CLI para interpretar comentários, cancelamentos e as respostas de uma interface personalizada com --interaction-json. Ao terminar, diga qual arquivo de instruções você atualizou.
        """
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Text("Aparência")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Picker("Aparência", selection: $appearance) {
                    ForEach(ReviewAppearance.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .onChange(of: appearance) {
                    appearance.save(to: .standard)
                    NSApp.appearance = appearance.appKitAppearance
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Text("Configurar um agente de IA")
                    .font(.system(size: 17, weight: .semibold))
                Text("Escolha onde a configuração deve valer. Copie o prompt e cole no chat do seu agente.")
                    .font(.system(size: 13))
                    .foregroundStyle(muted)
            }

            Picker("Escopo da configuração", selection: $scope) {
                ForEach(SetupScope.allCases, id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: scope) { copied = false }

            ScrollView {
                Text(prompt)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .id(scope)
            .background(promptBackground, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(line).allowsHitTesting(false))

            HStack(spacing: 10) {
                Spacer()
                if copied {
                    Label("Prompt copiado", systemImage: "checkmark.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(approval)
                }
                Button("Copiar prompt", systemImage: "doc.on.doc") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    copied = pasteboard.setString(prompt, forType: .string)
                }
                .buttonStyle(ReviewButtonStyle(fill: accent))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background)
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
            .foregroundStyle(fill == nil ? ink : ReviewPalette.filledLabel)
            .padding(.horizontal, 11)
            .frame(height: 31)
            .background(
                fill ?? ReviewPalette.surface.opacity(0.45),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(fill == nil ? line : .clear))
            .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.45)
    }
}
