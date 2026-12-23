import ReviewCore
import SwiftUI
import WebKit

struct DocumentCanvas: NSViewRepresentable {
    let file: ReviewFile
    let commentsEnabled: Bool
    let saved: [CanvasTarget]
    let active: [CanvasTarget]
    let jumpRequest: Int
    let location: SourceReference?
    var widthMode: MarkdownWidthMode = .reading
    var reader: ReaderActions? = nil
    var search = SessionSearch.CanvasState.empty
    var searchRequest: SessionSearch.IndexRequest?
    var receiveSearchIndex: (([[String]]?, UUID) -> Void)?
    let openReference: (SourceReference) -> Void

    struct ReaderActions {
        let request: ReaderPosition
        let link: (String, Double) -> Void
        let scrolled: (Double) -> Void
    }

    private static let mermaidScript: String? = {
        guard let library = resource("mermaid.min", withExtension: "js"),
              let renderer = resource("render-diagrams", withExtension: "js"),
              let librarySource = try? String(contentsOf: library, encoding: .utf8),
              let rendererSource = try? String(contentsOf: renderer, encoding: .utf8) else { return nil }
        return librarySource + "\n" + rendererSource
    }()

    private static let syntaxScript: String? = {
        let names = ["highlight.min", "highlight-extra.min", "render-syntax"]
        let sources = names.compactMap { name in
            resource(name, withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        return sources.count == names.count ? sources.joined(separator: "\n") : nil
    }()

    private static let searchScript = resource("document-search", withExtension: "js").flatMap {
        try? String(contentsOf: $0, encoding: .utf8)
    }

    private static func resource(_ name: String, withExtension ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? packageResourceURL(name, ext)
    }

    nonisolated static func renderPage(
        template: String,
        body: String,
        nonce: String,
        hasDiagrams: Bool,
        commentsEnabled: Bool,
        widthMode: MarkdownWidthMode
    ) -> String {
        let stylePolicy = hasDiagrams ? "style-src 'unsafe-inline'" : "style-src 'nonce-\(nonce)'"
        return template
            .replacingOccurrences(of: "__REVIEW_NONCE__", with: nonce)
            .replacingOccurrences(of: "__STYLE_POLICY__", with: stylePolicy)
            .replacingOccurrences(of: "__REVIEW_MODE__", with: commentsEnabled ? "document" : "read-only")
            .replacingOccurrences(of: "__WIDTH_MODE__", with: widthMode.rawValue)
            .replacingOccurrences(of: "<!--DOCUMENT-->", with: body)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(file: file, widthMode: widthMode, reader: reader, openReference: openReference)
    }

    func makeNSView(context: Context) -> ReviewWebCanvas {
        let html = file.document.html
        let hasDiagrams = html.contains("data-kind=\"mermaid\"")
        let configuration = WKWebViewConfiguration()
        if hasDiagrams, let script = Self.mermaidScript {
            configuration.userContentController.addUserScript(WKUserScript(
                source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true,
                in: .world(name: "Mermaid")
            ))
        }
        if html.contains("data-syntax="), let script = Self.syntaxScript {
            configuration.userContentController.addUserScript(WKUserScript(
                source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true,
                in: .world(name: "Syntax Highlighting")
            ))
        }
        if receiveSearchIndex != nil, let script = Self.searchScript {
            configuration.userContentController.addUserScript(WKUserScript(
                source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true,
                in: .world(name: "Document Search")
            ))
        }
        configuration.websiteDataStore = .nonPersistent()
        // Remote images can outlive the document's own HTML and styles.
        configuration.userContentController.addUserScript(WKUserScript(
            source: "window.webkit.messageHandlers.documentReady.postMessage(null)",
            injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
        configuration.userContentController.add(context.coordinator, contentWorld: .defaultClient, name: "documentReady")
        configuration.userContentController.add(context.coordinator, name: "fileReferences")
        configuration.userContentController.add(context.coordinator, name: "expandMedia")
        configuration.userContentController.add(context.coordinator, name: "closeMedia")
        if reader != nil {
            configuration.userContentController.add(context.coordinator, name: "readerLinks")
            configuration.userContentController.add(context.coordinator, name: "readerScroll")
        }
        if commentsEnabled {
            configuration.userContentController.add(context.coordinator, name: "anchors")
        }
        let canvas = ReviewWebCanvas(configuration: configuration, lightBackground: 0xfcfbf8)
        let webView = canvas.webView
        context.coordinator.canvas = canvas
        webView.navigationDelegate = context.coordinator
        webView.allowsLinkPreview = false
        if receiveSearchIndex != nil {
            file.focusDocument = { [weak webView] in
                guard let webView else { return }
                webView.window?.makeFirstResponder(webView)
            }
        }
        if !file.document.sections.isEmpty {
            file.jumpToSection = { [weak webView, weak coordinator = context.coordinator] id in
                guard let webView else { return }
                coordinator?.showSection(id, in: webView)
            }
        }
        if commentsEnabled {
            file.commentSelection = { [weak webView] in
                webView?.evaluateJavaScript("window.commentSelection?.()")
            }
        }

        let body = html.isEmpty ? "<p class=\"empty-doc\">Este Markdown está vazio.</p>" : html
        if let template = Self.resource("document", withExtension: "html"),
           let page = try? String(contentsOf: template, encoding: .utf8) {
            let content = Self.renderPage(
                template: page,
                body: body,
                nonce: UUID().uuidString,
                hasDiagrams: hasDiagrams,
                commentsEnabled: commentsEnabled,
                widthMode: widthMode
            )
            if webView.loadHTMLString(content, baseURL: nil) == nil { canvas.showLoadFailure() }
        } else {
            canvas.showLoadFailure()
        }
        return canvas
    }

    func updateNSView(_ canvas: ReviewWebCanvas, context: Context) {
        let webView = canvas.webView
        context.coordinator.updateWidthMode(widthMode, in: webView)
        context.coordinator.updateReader(reader, in: webView)
        context.coordinator.update(saved: saved, active: active, jumpRequest: jumpRequest,
                                   location: location, in: webView)
        context.coordinator.updateSearch(search, request: searchRequest, receive: receiveSearchIndex, in: webView)
    }

    static func dismantleNSView(_ canvas: ReviewWebCanvas, coordinator: Coordinator) {
        let webView = canvas.webView
        webView.navigationDelegate = nil
        coordinator.stopSearch()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "anchors")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "documentReady", contentWorld: .defaultClient)
        coordinator.closeMedia()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "fileReferences")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "expandMedia")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "closeMedia")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "readerLinks")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "readerScroll")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var canvas: ReviewWebCanvas?
        weak var file: ReviewFile?
        private let openReference: (SourceReference) -> Void
        private var mediaWindow: MediaOverlayWindow?
        private var mediaObservers: [NSObjectProtocol] = []
        private weak var mediaParent: NSWindow?
        private var saved: [CanvasTarget] = []
        private var active: [CanvasTarget] = []
        private var jumpRequest = 0
        private var location: SourceReference?
        private var widthMode: MarkdownWidthMode
        private var pendingSection: String?
        private var ready = false
        private var reader: ReaderActions?
        private var searchState = SessionSearch.CanvasState.empty
        private var searchRequest: SessionSearch.IndexRequest?
        private var receiveSearchIndex: (([[String]]?, UUID) -> Void)?
        private var startedSearchRequest: UUID?
        private var searchPaintSequence = 0
        private static let searchWorld = WKContentWorld.world(name: "Document Search")

        init(file: ReviewFile, widthMode: MarkdownWidthMode, reader: ReaderActions?,
             openReference: @escaping (SourceReference) -> Void) {
            self.file = file
            self.widthMode = widthMode
            self.reader = reader
            self.openReference = openReference
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame else { return }
            if message.name == "closeMedia" {
                closeMedia()
                return
            }
            if message.name == "expandMedia" {
                showMedia()
                return
            }
            if message.name == "documentReady" {
                canvas?.revealAfterPaint()
                return
            }
            if message.name == "readerLinks",
               let request = message.body as? [String: Any],
               let link = request["link"] as? String, let scroll = request["scroll"] as? Double {
                reader?.link(link, scroll)
                return
            }
            if message.name == "readerScroll", let scroll = message.body as? Double {
                reader?.scrolled(scroll)
                return
            }
            guard let json = message.body as? String else { return }
            if message.name == "fileReferences" {
                if let reference = file?.document.references[json] { openReference(reference) }
                return
            }
            guard let anchors = try? JSONDecoder().decode([CanvasTarget].self, from: Data(json.utf8)) else { return }
            file?.startComment(anchors)
        }

        private func showMedia() {
            guard mediaWindow == nil, let canvas, let parent = canvas.window,
                  let container = parent.contentView else { return }
            let frame = parent.convertToScreen(container.convert(container.bounds, to: nil))
            let overlay = MediaOverlayWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            overlay.isReleasedWhenClosed = false
            overlay.hasShadow = false
            overlay.backgroundColor = .windowBackgroundColor
            overlay.collectionBehavior = [.transient, .ignoresCycle]
            let webView = canvas.webView
            webView.removeFromSuperview()
            webView.frame = overlay.contentView?.bounds ?? .zero
            webView.autoresizingMask = [.width, .height]
            overlay.contentView?.addSubview(webView)
            mediaWindow = overlay
            mediaParent = parent
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                mediaObservers.append(NotificationCenter.default.addObserver(forName: name, object: parent, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.resizeMedia() }
                })
            }
            parent.addChildWindow(overlay, ordered: .above)
            overlay.makeKeyAndOrderFront(nil)
        }

        private func resizeMedia() {
            guard let parent = mediaParent, let container = parent.contentView, let overlay = mediaWindow else { return }
            overlay.setFrame(parent.convertToScreen(container.convert(container.bounds, to: nil)), display: true)
        }

        func closeMedia() {
            guard let overlay = mediaWindow else { return }
            mediaWindow = nil
            for observer in mediaObservers { NotificationCenter.default.removeObserver(observer) }
            mediaObservers.removeAll()
            mediaParent?.removeChildWindow(overlay)
            overlay.orderOut(nil)
            mediaParent = nil
            guard let canvas else { return }
            let webView = canvas.webView
            webView.removeFromSuperview()
            webView.frame = canvas.bounds
            webView.autoresizingMask = [.width, .height]
            canvas.addSubview(webView, positioned: .below, relativeTo: nil)
            webView.evaluateJavaScript("window.finishClosingMedia?.()")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            applyWidthMode(in: webView)
            paint(in: webView, jump: false)
            if reader != nil { restoreReader(in: webView) }
            else { showLocation(location, in: webView, jump: location != nil) }
            if let id = pendingSection {
                pendingSection = nil
                showSection(id, in: webView)
            }
            paintSearch(in: webView, jump: searchState.reveal != nil)
            collectSearchIndex(in: webView)
            canvas?.revealAfterPaint()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            canvas?.showLoadFailure()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            canvas?.showLoadFailure()
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            ready = false
            canvas?.showLoadFailure()
        }

        func updateWidthMode(_ mode: MarkdownWidthMode, in webView: WKWebView) {
            guard mode != widthMode else { return }
            widthMode = mode
            applyWidthMode(in: webView)
        }

        private func applyWidthMode(in webView: WKWebView) {
            guard ready else { return }
            webView.callAsyncJavaScript(
                "window.setWidthMode?.(mode)",
                arguments: ["mode": widthMode.rawValue],
                in: nil, in: .page, completionHandler: nil
            )
        }

        func updateReader(_ newReader: ReaderActions?, in webView: WKWebView) {
            let changed = reader?.request.id != newReader?.request.id
            reader = newReader
            if changed { restoreReader(in: webView) }
        }

        private func restoreReader(in webView: WKWebView) {
            guard ready, let reader else { return }
            switch reader.request.destination {
            case .offset(let offset):
                showLocation(nil, in: webView, jump: false)
                webView.callAsyncJavaScript("window.scrollTo(0, offset)", arguments: ["offset": offset],
                                            in: nil, in: .page, completionHandler: nil)
            case .section(let id):
                showLocation(nil, in: webView, jump: false)
                showSection(id, in: webView)
            case .lines(let reference):
                showLocation(reference, in: webView, jump: true)
            }
        }

        func showSection(_ id: String, in webView: WKWebView) {
            guard ready else {
                pendingSection = id
                return
            }
            webView.callAsyncJavaScript(
                "document.getElementById(id)?.scrollIntoView({ block: 'start' })",
                arguments: ["id": id], in: nil, in: .page, completionHandler: nil
            )
        }

        func update(saved: [CanvasTarget], active: [CanvasTarget], jumpRequest: Int,
                    location: SourceReference?, in webView: WKWebView) {
            let jump = jumpRequest != self.jumpRequest
            let locationChanged = location != self.location
            guard jump || locationChanged || saved != self.saved || active != self.active else { return }
            self.saved = saved
            self.active = active
            self.jumpRequest = jumpRequest
            self.location = location
            paint(in: webView, jump: jump)
            if reader != nil {
                if jump && !active.isEmpty { showLocation(nil, in: webView, jump: false) }
            } else if locationChanged || (jump && location != nil) {
                showLocation(location, in: webView, jump: jump && location != nil)
            }
        }

        func updateSearch(_ state: SessionSearch.CanvasState, request: SessionSearch.IndexRequest?,
                          receive: (([[String]]?, UUID) -> Void)?, in webView: WKWebView) {
            searchRequest = request
            receiveSearchIndex = receive
            if searchState != state {
                let jump = state.reveal != nil && state.reveal != searchState.reveal
                searchState = state
                paintSearch(in: webView, jump: jump)
            }
            collectSearchIndex(in: webView)
        }

        private func collectSearchIndex(in webView: WKWebView) {
            guard ready, let request = searchRequest, let receive = receiveSearchIndex,
                  startedSearchRequest != request.id else { return }
            startedSearchRequest = request.id
            webView.callAsyncJavaScript(
                "return window.indexReviewDocuments(documents)",
                arguments: ["documents": request.documents],
                in: nil, in: Self.searchWorld
            ) { [weak self] result in
                guard self?.searchRequest?.id == request.id else { return }
                receive((try? result.get()) as? [[String]], request.id)
            }
        }

        func stopSearch() {
            searchRequest = nil
            receiveSearchIndex = nil
        }

        private func paintSearch(in webView: WKWebView, jump: Bool) {
            guard ready, receiveSearchIndex != nil, let data = try? JSONEncoder().encode(searchState.matches)
            else { return }
            searchPaintSequence += 1
            webView.callAsyncJavaScript(
                "window.paintReviewSearch(JSON.parse(matches), active, jump, sequence)",
                arguments: [
                    "matches": String(decoding: data, as: UTF8.self),
                    "active": searchState.active.map { $0 as Any } ?? NSNull(),
                    "jump": jump,
                    "sequence": searchPaintSequence
                ], in: nil, in: Self.searchWorld, completionHandler: nil
            )
        }

        private func showLocation(_ location: SourceReference?, in webView: WKWebView, jump: Bool) {
            guard ready else { return }
            webView.callAsyncJavaScript(
                "window.showSourceLocation(first, last, jump)",
                arguments: [
                    "first": location?.firstLine.map { $0 as Any } ?? NSNull(),
                    "last": location?.lastLine.map { $0 as Any } ?? NSNull(),
                    "jump": jump
                ],
                in: nil, in: .page, completionHandler: nil
            )
        }

        private func paint(in webView: WKWebView, jump: Bool) {
            let encoder = JSONEncoder()
            guard ready,
                  let savedData = try? encoder.encode(saved),
                  let activeData = try? encoder.encode(active) else { return }
            webView.callAsyncJavaScript(
                "window.paintComments(JSON.parse(saved), JSON.parse(active), jump)",
                arguments: [
                    "saved": String(decoding: savedData, as: UTF8.self),
                    "active": String(decoding: activeData, as: UTF8.self),
                    "jump": jump
                ],
                in: nil, in: .page, completionHandler: nil
            )
        }
    }
}


func packageResourceURL(_ name: String, _ ext: String) -> URL? {
    #if SWIFT_PACKAGE
    Bundle.module.url(forResource: name, withExtension: ext)
    #else
    nil
    #endif
}

// A child window composites above SwiftUI's hosted layers while remaining tied to
// the review window. The original WebKit view is reused to keep loaded media.
private final class MediaOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}
