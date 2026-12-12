import AppKit
import ReviewCore
import SwiftUI
import UniformTypeIdentifiers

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
private final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var windows: [ObjectIdentifier: ReviewWindow] = [:]
    private var welcome: NSWindow?

    func applicationWillFinishLaunching(_ notification: Notification) { installMenu() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if windows.isEmpty { showWelcome() }
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showWelcome() }
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0) }
        let documents = urls.filter { $0.pathExtension != ReviewRequest.fileExtension }
        var success = documents.isEmpty || open(documents)
        for request in urls where request.pathExtension == ReviewRequest.fileExtension {
            if !open([request]) { success = false }
        }
        sender.reply(toOpenOrPrint: success ? .success : .failure)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard windows.values.allSatisfy({ $0.session.approveClosing() }) else { return .terminateCancel }
        windows.values.forEach { $0.session.notifyCancellation() }
        return .terminateNow
    }

    @objc private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md"), UTType(filenameExtension: "markdown"),
                                     UTType(filenameExtension: "mdown"), .plainText].compactMap { $0 }
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Abrir"
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK else { return }
            _ = self?.open(panel.urls)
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

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard menuItem.action == #selector(finishReview) else { return true }
        let session = (NSApp.keyWindow?.windowController as? ReviewWindow)?.session
        menuItem.title = session?.decisionTitle ?? "Aprovar"
        return session?.hasDraft == false
    }

    @objc private func exportReview() {
        guard let controller = NSApp.keyWindow?.windowController as? ReviewWindow else { return }
        controller.session.export(in: controller.window)
    }

    @objc private func commentOnSelection() {
        (NSApp.keyWindow?.windowController as? ReviewWindow)?.session.activeFile.commentSelection?()
    }

    private func open(_ urls: [URL]) -> Bool {
        var responseURL: URL?
        do {
            let documents: [MarkdownDocument]
            if urls.count == 1, let url = urls.first, url.pathExtension == ReviewRequest.fileExtension {
                let directory = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
                let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
                guard url.lastPathComponent == ReviewRequest.filename,
                      directory.deletingLastPathComponent().path == temp.path,
                      directory.lastPathComponent.hasPrefix(ReviewRequest.directoryPrefix),
                      UUID(uuidString: String(directory.lastPathComponent.dropFirst(ReviewRequest.directoryPrefix.count))) != nil else {
                    throw ReviewAppError("Solicitação de revisão inválida. Abra a spec pela CLI.")
                }
                responseURL = directory.appendingPathComponent(ReviewRequest.responseFilename)
                let request = try JSONDecoder().decode(ReviewRequest.self, from: Data(contentsOf: url))
                documents = try request.snapshots.map(MarkdownDocument.init(snapshot:))
            } else {
                documents = try urls.map(MarkdownDocument.init(url:))
            }
            guard !documents.isEmpty, Set(documents.map(\.identity.path)).count == documents.count else {
                throw ReviewAppError("A revisão precisa conter arquivos distintos.")
            }
            let session = ReviewSession(documents: documents, responseURL: responseURL)
            let controller = ReviewWindow(session: session, open: { [weak self] in self?.chooseFile() })
            let id = ObjectIdentifier(controller)
            controller.didClose = { [weak self] in self?.windows.removeValue(forKey: id) }
            windows[id] = controller
            welcome?.close()
            welcome = nil
            if responseURL != nil {
                NSApp.unhideWithoutActivation()
                controller.window?.collectionBehavior.insert(.moveToActiveSpace)
            }
            NSApp.activate()
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
            if responseURL != nil {
                controller.window?.orderFrontRegardless()
            }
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

    private func showWelcome() {
        if let welcome {
            welcome.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 490, height: 325),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false
        )
        window.title = "Markdown Review"
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: .aqua)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: WelcomeView(open: { [weak self] in self?.chooseFile() }))
        window.center()
        window.makeKeyAndOrderFront(nil)
        welcome = window
    }

    private func installMenu() {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Sobre Markdown Review", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Encerrar Markdown Review", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        attach(app, to: main, title: "Markdown Review")

        let file = NSMenu(title: "Arquivo")
        add(file, "Abrir Markdown…", #selector(chooseFile), "o")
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
private final class ReviewWindow: NSWindowController, NSWindowDelegate {
    let session: ReviewSession
    var didClose: (() -> Void)?

    init(session: ReviewSession, open: @escaping () -> Void) {
        self.session = session
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: session.files.count == 1 ? 1120 : 1280, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        super.init(window: window)
        window.title = session.title
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: session.files.count == 1 ? 795 : 978, height: 490)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: ReviewView(
            session: session, open: open, finish: { [weak session, weak window] in session?.finish(in: window) }
        ))
        window.delegate = self
        window.center()
        session.closeWindow = { [weak window] in window?.performClose(nil) }
    }

    required init?(coder: NSCoder) { nil }

    func windowShouldClose(_ sender: NSWindow) -> Bool { session.approveClosing() }

    func windowWillClose(_ notification: Notification) {
        session.notifyCancellation()
        didClose?()
    }
}
