import AppKit
import ReviewCore
import SwiftUI
import UniformTypeIdentifiers

enum ReviewEdition {
    static let isStore = Bundle.main.object(forInfoDictionaryKey: "MarkdownReviewStoreEdition") as? Bool == true
}

@main
struct ReviewApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSWindowDelegate {
    private var windows: [ObjectIdentifier: ReviewWindow] = [:]
    private var readers: [ObjectIdentifier: LocalReaderWindow] = [:]
    private var pullRequests: [String: PullRequestWindow] = [:]
    private var closingPullRequests: [UUID: Task<Void, Never>] = [:]
    private var welcome: NSWindow?
    private var settings: NSWindow?
    private let integration = AgentIntegration()

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = ReviewAppearance(defaults: .standard).appKitAppearance
        installMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        if ReviewEdition.isStore {
            integration.openReview = { [weak self] request, deliverResult in
                guard let self else { throw ReviewAppError("Markdown Review is unavailable.") }
                let controller = try showReview(request, deliverAgentResult: deliverResult)
                return { [weak controller] reason in controller?.session.interruptAgentReview(reason) }
            }
            integration.restore()
        }
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if windows.isEmpty && readers.isEmpty && pullRequests.isEmpty { showWelcome() }
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows && windows.isEmpty && readers.isEmpty && pullRequests.isEmpty { showWelcome() }
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        let documents = urls.filter { $0.pathExtension != ReviewRequest.fileExtension }
        if ReviewEdition.isStore {
            let success = !documents.isEmpty && open(documents)
            sender.reply(toOpenOrPrint: success ? .success : .failure)
            return
        }
        var success = documents.isEmpty || open(documents)
        for request in urls where request.pathExtension == ReviewRequest.fileExtension {
            if request.lastPathComponent == PullRequestLaunch.filename {
                if !openPullRequestLaunch(request) { success = false }
            } else if !open([request]) { success = false }
        }
        sender.reply(toOpenOrPrint: success ? .success : .failure)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard windows.values.allSatisfy({ $0.session.approveClosing() }),
              readers.values.allSatisfy({ $0.reader.approveClosing() }),
              pullRequests.values.allSatisfy({ $0.session.prepareClose() }) else { return .terminateCancel }
        windows.values.forEach { $0.session.notifyCancellation() }
        integration.stop()
        if !pullRequests.isEmpty || !closingPullRequests.isEmpty {
            Task {
                for controller in pullRequests.values { await controller.session.close() }
                for task in closingPullRequests.values { await task.value }
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        sender.setActivationPolicy(.accessory)
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !ReviewEdition.isStore && pullRequests.isEmpty && closingPullRequests.isEmpty
    }

    @objc private func choosePullRequest() {
        let prompt = NSAlert()
        prompt.messageText = "Revisar Pull Request"
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 105))
        let folderTitle = NSTextField(labelWithString: "Pasta do projeto local")
        folderTitle.frame = NSRect(x: 0, y: 82, width: 420, height: 20)
        let folder = NSTextField(frame: NSRect(x: 0, y: 54, width: 310, height: 23))
        folder.placeholderString = "/caminho/do/projeto"
        let target = FolderPicker(field: folder)
        let browse = NSButton(title: "Escolher…", target: target, action: #selector(FolderPicker.choose))
        browse.frame = NSRect(x: 316, y: 54, width: 104, height: 23)
        let linkTitle = NSTextField(labelWithString: "Link do Pull Request")
        linkTitle.frame = NSRect(x: 0, y: 27, width: 420, height: 20)
        let link = NSTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 23))
        link.placeholderString = "https://github.com/owner/repo/pull/123"
        [folderTitle, folder, browse, linkTitle, link].forEach { accessory.addSubview($0) }
        prompt.accessoryView = accessory
        prompt.addButton(withTitle: "Abrir")
        prompt.addButton(withTitle: "Cancelar")
        withExtendedLifetime(target) {
            guard prompt.runModal() == .alertFirstButtonReturn else { return }
            do {
                let launch = try PullRequestLaunch(link: link.stringValue,
                                                   folder: URL(fileURLWithPath: (folder.stringValue as NSString).expandingTildeInPath))
                showPullRequest(launch)
            } catch { NSAlert(error: error).runModal() }
        }
    }

    private func openPullRequestLaunch(_ url: URL) -> Bool {
        let directory = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        guard directory.deletingLastPathComponent().path == temp.path,
              directory.lastPathComponent.hasPrefix(PullRequestLaunch.directoryPrefix),
              UUID(uuidString: String(directory.lastPathComponent.dropFirst(PullRequestLaunch.directoryPrefix.count))) != nil else {
            return false
        }
        do {
            let decoded = try JSONDecoder().decode(PullRequestLaunch.self, from: Data(contentsOf: url))
            try? FileManager.default.removeItem(at: directory)
            showPullRequest(try PullRequestLaunch(link: decoded.link, folder: decoded.folder))
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    private func showPullRequest(_ launch: PullRequestLaunch) {
        let id = launch.link.lowercased()
        if let controller = pullRequests[id] {
            controller.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = PullRequestWindow(launch: launch)
        controller.didClose = { [weak self, weak controller] in
            guard let self, let controller else { return }
            let token = UUID()
            let task = Task { @MainActor in
                await controller.session.close()
                self.closingPullRequests.removeValue(forKey: token)
                if NSApp.windows.allSatisfy({ !$0.isVisible }), self.pullRequests.isEmpty { NSApp.terminate(nil) }
            }
            self.closingPullRequests[token] = task
            self.pullRequests.removeValue(forKey: id)
        }
        pullRequests[id] = controller
        NSApp.activate()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        welcome?.close()
        welcome = nil
    }

    @objc private func chooseFile() { chooseFiles(review: false) }

    @objc private func chooseReviewFiles() { chooseFiles(review: true) }

    private func chooseFiles(review: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md"), UTType(filenameExtension: "markdown"),
                                     UTType(filenameExtension: "mdown"), .text, .sourceCode].compactMap { $0 }
        panel.allowsOtherFileTypes = true
        panel.canChooseDirectories = !review
        panel.allowsMultipleSelection = true
        panel.prompt = review ? "Revisar" : "Abrir"
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK else { return }
            _ = self?.open(panel.urls, manualReview: review)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }

    @objc private func finishReview() {
        guard let controller = NSApp.keyWindow?.windowController as? ReviewWindow else { return }
        controller.session.finish(in: controller.window)
    }

    @objc private func findText() {
        guard let session = (NSApp.keyWindow?.windowController as? ReviewWindow)?.session,
              session.activeFile != nil else { return }
        session.search.open()
    }

    @objc private func findNext() { moveSearch(1) }
    @objc private func findPrevious() { moveSearch(-1) }

    private func moveSearch(_ direction: Int) {
        guard let session = (NSApp.keyWindow?.windowController as? ReviewWindow)?.session else { return }
        session.search.move(direction, in: session)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let session = (NSApp.keyWindow?.windowController as? ReviewWindow)?.session
        if menuItem.action == #selector(findText) { return session?.activeFile != nil }
        if menuItem.action == #selector(findNext) || menuItem.action == #selector(findPrevious) {
            return session?.search.results.isEmpty == false
        }
        if menuItem.action == #selector(commentOnSelection) {
            if let pr = (NSApp.keyWindow?.windowController as? PullRequestWindow)?.session {
                return pr.selecting != nil && pr.cursor?.external == nil
            }
            if let reader = (NSApp.keyWindow?.windowController as? LocalReaderWindow)?.reader {
                return reader.activeFile?.canCommentInDocument == true && reader.activeFile?.commentSelection != nil
            }
            guard let session, let file = session.activeFile else { return false }
            return session.allowsInlineComments(file)
        }
        if menuItem.action == #selector(exportReview) {
            return session?.interaction == nil && session?.readingOnly == false && session?.hasDraft == false
        }
        guard menuItem.action == #selector(finishReview) else { return true }
        menuItem.title = session?.interaction == nil ? session?.decisionTitle ?? "Aprovar" : "Concluir"
        return session?.interaction == nil && session?.finishBlocker == nil && session != nil
    }

    @objc private func exportReview() {
        guard let controller = NSApp.keyWindow?.windowController as? ReviewWindow else { return }
        controller.session.export(in: controller.window)
    }

    @objc private func commentOnSelection() {
        if let pr = (NSApp.keyWindow?.windowController as? PullRequestWindow)?.session {
            pr.createComment()
        } else if let reader = (NSApp.keyWindow?.windowController as? LocalReaderWindow)?.reader {
            if let file = reader.activeFile, file.canCommentInDocument { file.commentSelection?() }
        } else {
            (NSApp.keyWindow?.windowController as? ReviewWindow)?.session.activeFile?.commentSelection?()
        }
    }

    @objc private func reviewCopiedText() { _ = open([], clipboardMode: .review) }

    @objc private func readCopiedText() { _ = open([], clipboardMode: .reading) }

    @objc private func reviewCopiedCode() {
        let prompt = NSAlert()
        prompt.messageText = "Revisar código copiado"
        prompt.informativeText = "Informe a linguagem para destacar a sintaxe ou deixe em branco para detecção automática."
        let language = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        language.placeholderString = "Ex.: swift, python, typescript"
        prompt.accessoryView = language
        prompt.window.initialFirstResponder = language
        prompt.addButton(withTitle: "Abrir")
        prompt.addButton(withTitle: "Cancelar")
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        _ = open([], clipboardMode: .review, clipboardLanguage: language.stringValue)
    }

    private func open(_ urls: [URL], clipboardMode: ReviewInput.Mode? = nil,
                      clipboardLanguage: String? = nil, manualReview: Bool = false) -> Bool {
        var responseURL: URL?
        let access = StoreFileAccess(urls: urls)
        defer { withExtendedLifetime(access) {} }
        do {
            let request: ReviewRequest
            if let clipboardMode {
                let text = NSPasteboard.general.string(forType: .string) ?? ""
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ReviewAppError("Copie um texto antes de abrir a revisão.")
                }
                if ReviewEdition.isStore {
                    let snapshot = ReviewSnapshot(agentIdentity: "inline:" + UUID().uuidString,
                        title: clipboardLanguage == nil ? "Texto copiado" : "Código copiado", text: text,
                        format: clipboardLanguage == nil ? .markdown : .code, language: clipboardLanguage)
                    request = ReviewRequest(snapshots: clipboardMode == .review ? [snapshot] : [],
                                            readingFiles: clipboardMode == .reading ? [snapshot] : [])
                } else {
                    request = try ReviewRequest(
                        documents: [ReviewInput(text: text, title: clipboardLanguage == nil ? "Texto copiado" : "Código copiado",
                                                mode: clipboardMode, format: clipboardLanguage == nil ? .markdown : .code,
                                                language: clipboardLanguage)],
                        resolveInlineReferences: false
                    )
                }
            } else if !ReviewEdition.isStore, urls.count == 1, let url = urls.first, url.pathExtension == ReviewRequest.fileExtension {
                let directory = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
                let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
                guard url.lastPathComponent == ReviewRequest.filename,
                      directory.deletingLastPathComponent().path == temp.path,
                      directory.lastPathComponent.hasPrefix(ReviewRequest.directoryPrefix),
                      UUID(uuidString: String(directory.lastPathComponent.dropFirst(ReviewRequest.directoryPrefix.count))) != nil else {
                    throw ReviewAppError("Solicitação de revisão inválida. Abra a revisão pela CLI.")
                }
                responseURL = directory.appendingPathComponent(ReviewRequest.responseFilename)
                request = try JSONDecoder().decode(ReviewRequest.self, from: Data(contentsOf: url))
            } else {
                if !manualReview {
                    let folders = urls.filter(LocalMarkdown.isFolder)
                    if !folders.isEmpty {
                        guard urls.count == 1 else {
                            throw ReviewAppError("Escolha uma pasta ou selecione apenas arquivos.")
                        }
                        showReader(try LocalMarkdown(folder: folders[0], restrictToAuthorizedFiles: ReviewEdition.isStore), access: access)
                        return true
                    }
                    if !urls.isEmpty, urls.allSatisfy(LocalMarkdown.supports) {
                        showReader(LocalMarkdown(files: urls, restrictToAuthorizedFiles: ReviewEdition.isStore), access: access)
                        return true
                    }
                }
                if ReviewEdition.isStore {
                    request = try ReviewRequest(authorizedFiles: urls, mode: manualReview ? .review : .reading)
                } else {
                    request = try ReviewRequest(urls: urls)
                }
            }
            _ = try showReview(request, responseURL: responseURL)
            return true
        } catch {
            if let responseURL {
                let failure = ["status": "failed", "error": error.localizedDescription]
                if let data = try? JSONEncoder().encode(failure) { try? data.write(to: responseURL, options: .atomic) }
            }
            let alert = NSAlert(error: error)
            if let window = NSApp.keyWindow { alert.beginSheetModal(for: window) }
            else { alert.runModal() }
            return false
        }
    }

    private func showReview(_ request: ReviewRequest, responseURL: URL? = nil,
                            deliverAgentResult: ((ReviewResult?) -> Void)? = nil) throws -> ReviewWindow {
        let codeReview = request.codeReview
        let documents = try request.snapshots.map { try MarkdownDocument(snapshot: $0, codeReview: codeReview) }
        let reading = try request.readingFiles.map { try MarkdownDocument(snapshot: $0) }
        let references = try request.relatedFiles.map { try MarkdownDocument(snapshot: $0) }
        let paths = (documents + reading + references).map(\.identity.path)
        guard request.interaction != nil || !documents.isEmpty || !reading.isEmpty,
              Set(paths).count == paths.count else {
            throw ReviewAppError("Abra pelo menos um documento. Cada entrada deve ser distinta.")
        }
        if request.interaction?.findingActions != nil && documents.allSatisfy({ $0.codeReviewItems.isEmpty }) {
            throw ReviewAppError("Para usar findingActions, inclua uma lista de itens em um Markdown em revisão.")
        }
        let session = ReviewSession(documents: documents, reading: reading, references: references,
                                    responseURL: responseURL, codeReview: codeReview, interaction: request.interaction,
                                    live: request.live != nil, deliverAgentResult: deliverAgentResult)
        let controller = ReviewWindow(session: session, open: { [weak self] in self?.chooseFile() })
        let id = ObjectIdentifier(controller)
        controller.didClose = { [weak self] in self?.windows.removeValue(forKey: id) }
        windows[id] = controller
        if session.deliversResult {
            NSApp.unhideWithoutActivation()
            controller.window?.collectionBehavior.insert(.moveToActiveSpace)
        }
        NSApp.activate()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        if session.deliversResult {
            controller.window?.orderFrontRegardless()
        }
        welcome?.close()
        welcome = nil
        return controller
    }

    private func showReader(_ library: LocalMarkdown, fragment: String? = nil, access: StoreFileAccess? = nil) {
        let controller = LocalReaderWindow(
            reader: LocalReader(library: library, fragment: fragment),
            open: { [weak self] in self?.chooseFile() },
            access: access,
            openOutside: { [weak self] url, fragment in
                guard !ReviewEdition.isStore, let self else { return }
                do {
                    let file = try library.localFile(at: url)
                    self.showReader(LocalMarkdown(files: [file]), fragment: fragment)
                } catch {
                    if let window = NSApp.keyWindow { NSAlert(error: error).beginSheetModal(for: window) }
                }
            }
        )
        let id = ObjectIdentifier(controller)
        controller.didClose = { [weak self] in self?.readers.removeValue(forKey: id) }
        readers[id] = controller
        NSApp.activate()
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        welcome?.close()
        welcome = nil
    }

    private func showWelcome() {
        if let welcome {
            welcome.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 500),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false
        )
        window.title = "Markdown Review"
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.contentView = NSHostingView(rootView: WelcomeView(
            open: { [weak self] in self?.chooseFile() },
            openPullRequest: ReviewEdition.isStore ? nil : { [weak self] in self?.choosePullRequest() },
            openSettings: { [weak self] in self?.showSettings() }
        ))
        window.center()
        window.makeKeyAndOrderFront(nil)
        welcome = window
    }

    @objc private func showSettings() {
        if let settings {
            settings.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 456),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "Configurações"
        window.isReleasedWhenClosed = false
        if ReviewEdition.isStore {
            window.contentView = NSHostingView(rootView: MCPSettingsView(integration: integration))
        } else {
            window.contentView = NSHostingView(rootView: AgentSettingsView())
        }
        window.delegate = self
        settings = window
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settings {
            settings = nil
        }
    }

    private func installMenu() {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Sobre Markdown Review", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        add(app, "Configurações…", #selector(showSettings), ",")
        app.addItem(.separator())
        app.addItem(withTitle: "Encerrar Markdown Review", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        attach(app, to: main, title: "Markdown Review")

        let file = NSMenu(title: "Arquivo")
        add(file, "Abrir…", #selector(chooseFile), "o")
        add(file, "Revisar arquivos…", #selector(chooseReviewFiles), "")
        if !ReviewEdition.isStore { add(file, "Revisar Pull Request…", #selector(choosePullRequest), "") }
        add(file, "Revisar texto copiado", #selector(reviewCopiedText), "")
        add(file, "Revisar código copiado…", #selector(reviewCopiedCode), "")
        add(file, "Ler texto copiado", #selector(readCopiedText), "")
        file.addItem(.separator())
        add(file, "Exportar JSON…", #selector(exportReview), "s")
        add(file, "Aprovar", #selector(finishReview), "\r", modifiers: [.command, .shift])
        file.addItem(.separator())
        file.addItem(withTitle: "Fechar janela", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        attach(file, to: main, title: "Arquivo")

        let edit = NSMenu(title: "Editar")
        for (title, selector, key) in [
            ("Desfazer", "undo:", "z"), ("Recortar", "cut:", "x"), ("Copiar", "copy:", "c"),
            ("Colar", "paste:", "v"), ("Selecionar tudo", "selectAll:", "a")
        ] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        edit.addItem(.separator())
        add(edit, "Buscar…", #selector(findText), "f")
        add(edit, "Buscar próximo", #selector(findNext), "g")
        add(edit, "Buscar anterior", #selector(findPrevious), "g", modifiers: [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Comentar seleção", #selector(commentOnSelection), "m", modifiers: [.command, .shift])
        attach(edit, to: main, title: "Editar")

        let window = NSMenu(title: "Janela")
        window.addItem(withTitle: "Minimizar", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        attach(window, to: main, title: "Janela")
        NSApp.windowsMenu = window
        NSApp.mainMenu = main
    }

    private func add(
        _ menu: NSMenu, _ title: String, _ action: Selector, _ key: String,
        modifiers: NSEvent.ModifierFlags = .command
    ) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = modifiers
    }

    private func attach(_ submenu: NSMenu, to menu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
    }
}

@MainActor
final class ReviewWindow: NSWindowController, NSWindowDelegate {
    private static let documentMinimum = NSSize(width: 795, height: 490)
    let session: ReviewSession
    var didClose: (() -> Void)?

    init(session: ReviewSession, open: @escaping () -> Void) {
        self.session = session
        let formOnly = session.activeFile == nil
        let hasSidebar = !session.tree.isEmpty || session.activeFile?.document.sections.isEmpty == false
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: formOnly ? 640 : hasSidebar ? 1280 : 1120,
                                height: formOnly ? 520 : 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        super.init(window: window)
        window.title = session.title
        window.titleVisibility = .hidden
        window.minSize = formOnly ? NSSize(width: 480, height: 360) : Self.documentMinimum
        window.contentView = NSHostingView(rootView: ReviewView(
            session: session, open: open,
            finish: { [weak session, weak window] in session?.finish(in: window) },
            submit: { [weak session, weak window] action in session?.submit(action, in: window) }
        ))
        window.delegate = self
        window.center()
        session.closeWindow = { [weak window] in window?.performClose(nil) }
    }

    required init?(coder: NSCoder) { nil }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard session.activeFile != nil else { return frameSize }
        // SwiftUI can report a smaller minimum for the flexible document canvas.
        // Enforce the review layout's bounds on each interactive resize.
        return NSSize(
            width: max(frameSize.width, Self.documentMinimum.width),
            height: max(frameSize.height, Self.documentMinimum.height)
        )
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { session.approveClosing() }

    func windowWillClose(_ notification: Notification) {
        session.notifyCancellation()
        didClose?()
    }
}


@MainActor
private final class LocalReaderWindow: NSWindowController, NSWindowDelegate {
    let reader: LocalReader
    private let access: StoreFileAccess?
    var didClose: (() -> Void)?

    init(reader: LocalReader, open: @escaping () -> Void, access: StoreFileAccess?, openOutside: @escaping (URL, String?) -> Void) {
        self.reader = reader
        self.access = access
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1260, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        super.init(window: window)
        window.title = reader.title
        window.minSize = NSSize(width: 795, height: 490)
        window.contentView = NSHostingView(rootView: LocalReaderView(reader: reader, open: open, openOutside: openOutside))
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func windowShouldClose(_ sender: NSWindow) -> Bool { reader.approveClosing() }
    func windowWillClose(_ notification: Notification) { didClose?() }
}


@MainActor
private final class FolderPicker: NSObject {
    let field: NSTextField
    init(field: NSTextField) { self.field = field }

    @objc func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Escolher"
        if panel.runModal() == .OK, let url = panel.url { field.stringValue = url.path }
    }
}

@MainActor
private final class PullRequestWindow: NSWindowController, NSWindowDelegate {
    let session: PullRequestSession
    var didClose: (() -> Void)?

    init(launch: PullRequestLaunch) {
        session = PullRequestSession(launch)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Revisar Pull Request"
        window.minSize = NSSize(width: 900, height: 500)
        window.contentView = NSHostingView(rootView: PullRequestView(session: session))
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) { nil }
    func windowShouldClose(_ sender: NSWindow) -> Bool { session.prepareClose() }
    func windowWillClose(_ notification: Notification) { didClose?() }
}


private final class StoreFileAccess {
    private let scoped: [URL]

    init(urls: [URL]) {
        scoped = ReviewEdition.isStore ? urls.filter { $0.startAccessingSecurityScopedResource() } : []
    }

    deinit { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }
}
