import AppKit
import WebKit
import XCTest
@testable import MarkdownReview

@MainActor
final class MediaViewerTests: XCTestCase {
    private final class Handler: NSObject, WKScriptMessageHandler {
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {}
    }

    private final class Navigation: NSObject, WKNavigationDelegate {
        var completion: (() -> Void)?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            completion?()
            completion = nil
        }
    }

    private func load(_ html: String, into webView: WKWebView, navigation: Navigation) async {
        await withCheckedContinuation { continuation in
            navigation.completion = { continuation.resume() }
            webView.navigationDelegate = navigation
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    private func resource(_ name: String) throws -> String {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/MarkdownReview/Resources/\(name)")
        return try String(contentsOf: path, encoding: .utf8)
    }

    func testViewerFitsZoomsAndRefitsOnResize() async throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "title": "Imagem <teste>", "src": "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/lX8AAAAASUVORK5CYII=",
            "width": 2000, "height": 1000
        ])
        let html = try resource("media-viewer.html")
            .replacingOccurrences(of: "__VIEWER_NONCE__", with: "test")
            .replacingOccurrences(of: "__VIEWER_DATA__", with: data.base64EncodedString())
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
        let navigation = Navigation()
        await load(html, into: webView, navigation: navigation)
        let initial = try await webView.evaluateJavaScript("document.querySelector('#zoom').textContent") as? String
        XCTAssertNotEqual(initial, "100%")
        let title = try await webView.evaluateJavaScript("document.querySelector('#title').textContent") as? String
        XCTAssertEqual(title, "Imagem <teste>")
        _ = try await webView.evaluateJavaScript("document.querySelector('#plus').click()")
        let zoomed = try await webView.evaluateJavaScript("document.querySelector('#zoom').textContent") as? String
        XCTAssertNotEqual(initial, zoomed)
        webView.setFrameSize(NSSize(width: 700, height: 500))
        try await Task.sleep(for: .milliseconds(100))
        let manualAfterResize = try await webView.evaluateJavaScript("document.querySelector('#zoom').textContent") as? String
        XCTAssertEqual(zoomed, manualAfterResize)
        _ = try await webView.evaluateJavaScript("document.querySelector('#fit').click()")
        let fitted = try await webView.evaluateJavaScript("document.querySelector('#zoom').textContent") as? String
        XCTAssertNotEqual(fitted, zoomed)
        webView.setFrameSize(NSSize(width: 500, height: 400))
        try await Task.sleep(for: .milliseconds(100))
        let refitted = try await webView.evaluateJavaScript("document.querySelector('#zoom').textContent") as? String
        XCTAssertNotEqual(refitted, fitted)
    }

    func testExpandControlOnlyForLoadedImagesInReadOnlyMode() async throws {
        let body = """
        <span class="anchor" data-kind="image"><img data-viewer-title="" src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/lX8AAAAASUVORK5CYII="></span>
        <span class="anchor" data-kind="image"><span class="image-placeholder">indisponível</span></span>
        <figure class="anchor" data-kind="mermaid"><div data-diagram hidden></div><pre>invalid</pre></figure>
        """
        let html = DocumentCanvas.renderPage(template: try resource("document.html"), body: body,
                                             nonce: "test", hasDiagrams: false, commentsEnabled: false,
                                             widthMode: .reading)
        let configuration = WKWebViewConfiguration()
        let handler = Handler()
        configuration.userContentController.add(handler, name: "fileReferences")
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 500), configuration: configuration)
        let navigation = Navigation()
        await load(html, into: webView, navigation: navigation)
        try await Task.sleep(for: .milliseconds(100))
        let count = try await webView.evaluateJavaScript("document.querySelectorAll('.expand-button').length") as? Int
        XCTAssertEqual(count, 1)
        let placeholderCount = try await webView.evaluateJavaScript("document.querySelectorAll('.image-placeholder .expand-button, [data-diagram] .expand-button').length") as? Int
        XCTAssertEqual(placeholderCount, 0)
    }
}
