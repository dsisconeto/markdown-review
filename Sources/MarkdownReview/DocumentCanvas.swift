import ReviewCore
import SwiftUI
import WebKit

struct DocumentCanvas: NSViewRepresentable {
    let file: ReviewFile
    let saved: [CanvasTarget]
    let active: [CanvasTarget]
    let jumpRequest: Int

    private static let mermaidScript: String? = {
        guard let library = resource("mermaid.min", withExtension: "js"),
              let renderer = resource("render-diagrams", withExtension: "js"),
              let librarySource = try? String(contentsOf: library, encoding: .utf8),
              let rendererSource = try? String(contentsOf: renderer, encoding: .utf8) else { return nil }
        return librarySource + "\n" + rendererSource
    }()

    private static func resource(_ name: String, withExtension ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.module.url(forResource: name, withExtension: ext)
    }

    func makeCoordinator() -> Coordinator { Coordinator(file: file) }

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
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: "anchors")
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.underPageBackgroundColor = NSColor(red: 252 / 255, green: 251 / 255, blue: 248 / 255, alpha: 1)
        webView.allowsLinkPreview = false
        file.commentSelection = { [weak webView] in
            webView?.evaluateJavaScript("window.commentSelection?.()")
        }

        let body = html.isEmpty ? "<p class=\"empty-doc\">Este Markdown está vazio.</p>" : html
        if let template = Self.resource("document", withExtension: "html"),
           let page = try? String(contentsOf: template, encoding: .utf8) {
            let nonce = UUID().uuidString
            let stylePolicy = hasDiagrams ? "style-src 'unsafe-inline'" : "style-src 'nonce-\(nonce)'"
            let content = page
                .replacingOccurrences(of: "__REVIEW_NONCE__", with: nonce)
                .replacingOccurrences(of: "__STYLE_POLICY__", with: stylePolicy)
                .replacingOccurrences(of: "<!--DOCUMENT-->", with: body)
            webView.loadHTMLString(content, baseURL: nil)
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.update(saved: saved, active: active, jumpRequest: jumpRequest, in: webView)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "anchors")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var file: ReviewFile?
        private var saved: [CanvasTarget] = []
        private var active: [CanvasTarget] = []
        private var jumpRequest = 0
        private var ready = false

        init(file: ReviewFile) {
            self.file = file
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let json = message.body as? String,
                  let anchors = try? JSONDecoder().decode([CanvasTarget].self, from: Data(json.utf8)) else { return }
            file?.startComment(anchors)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            paint(in: webView, jump: false)
        }

        func update(saved: [CanvasTarget], active: [CanvasTarget], jumpRequest: Int, in webView: WKWebView) {
            let jump = jumpRequest != self.jumpRequest
            guard jump || saved != self.saved || active != self.active else { return }
            self.saved = saved
            self.active = active
            self.jumpRequest = jumpRequest
            paint(in: webView, jump: jump)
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
