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
    let openReference: (SourceReference) -> Void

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

    private static func resource(_ name: String, withExtension ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.module.url(forResource: name, withExtension: ext)
    }

    func makeCoordinator() -> Coordinator { Coordinator(file: file, openReference: openReference) }

    func makeNSView(context: Context) -> WKWebView {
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
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: "fileReferences")
        if commentsEnabled {
            configuration.userContentController.add(context.coordinator, name: "anchors")
        }
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.underPageBackgroundColor = NSColor(red: 252 / 255, green: 251 / 255, blue: 248 / 255, alpha: 1)
        webView.allowsLinkPreview = false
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
            let nonce = UUID().uuidString
            let stylePolicy = hasDiagrams ? "style-src 'unsafe-inline'" : "style-src 'nonce-\(nonce)'"
            let content = page
                .replacingOccurrences(of: "__REVIEW_NONCE__", with: nonce)
                .replacingOccurrences(of: "__STYLE_POLICY__", with: stylePolicy)
                .replacingOccurrences(of: "__REVIEW_MODE__", with: commentsEnabled ? "document" : "read-only")
                .replacingOccurrences(of: "<!--DOCUMENT-->", with: body)
            webView.loadHTMLString(content, baseURL: nil)
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.update(saved: saved, active: active, jumpRequest: jumpRequest,
                                   location: location, in: webView)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "anchors")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "fileReferences")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var file: ReviewFile?
        private let openReference: (SourceReference) -> Void
        private var saved: [CanvasTarget] = []
        private var active: [CanvasTarget] = []
        private var jumpRequest = 0
        private var location: SourceReference?
        private var pendingSection: String?
        private var ready = false

        init(file: ReviewFile, openReference: @escaping (SourceReference) -> Void) {
            self.file = file
            self.openReference = openReference
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let json = message.body as? String else { return }
            if message.name == "fileReferences" {
                if let reference = file?.document.references[json] { openReference(reference) }
                return
            }
            guard let anchors = try? JSONDecoder().decode([CanvasTarget].self, from: Data(json.utf8)) else { return }
            file?.startComment(anchors)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            paint(in: webView, jump: false)
            showLocation(in: webView, jump: location != nil)
            if let id = pendingSection {
                pendingSection = nil
                showSection(id, in: webView)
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
            if locationChanged || (jump && location != nil) { showLocation(in: webView, jump: jump && location != nil) }
        }

        private func showLocation(in webView: WKWebView, jump: Bool) {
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
