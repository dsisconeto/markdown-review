import AppKit
import WebKit
import XCTest
@testable import ReviewCore
@testable import MarkdownReview

@MainActor
final class MediaViewerTests: XCTestCase {
    private final class Handler: NSObject, WKScriptMessageHandler {
        var messages: [String: Any] = [:]
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            messages[message.name] = message.body
        }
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
    private func template() throws -> String {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/MarkdownReview/Resources/document.html")
        return try String(contentsOf: path, encoding: .utf8)
    }
    private let image = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/lX8AAAAASUVORK5CYII="

    private func makeView() -> (WKWebView, Handler, Navigation) {
        let configuration = WKWebViewConfiguration()
        let handler = Handler()
        for name in ["fileReferences", "anchors", "expandMedia", "closeMedia"] {
            configuration.userContentController.add(handler, name: name)
        }
        return (WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: configuration),
                handler, Navigation())
    }

    func testViewerReusesLoadedImageAndFitsZoomsAndRefits() async throws {
        let body = """
        <span class="anchor" data-kind="image"><img width="2000" height="1000" data-viewer-title="Imagem &lt;teste&gt;" src="\(image)"></span>
        <span class="anchor" data-kind="image"><span class="image-placeholder">indisponível</span></span>
        <figure class="anchor" data-kind="mermaid"><div data-diagram hidden></div><pre>invalid</pre></figure>
        """
        let html = DocumentCanvas.renderPage(template: try template(), body: body, nonce: "test",
                                             hasDiagrams: false, commentsEnabled: false, widthMode: .reading)
        let (view, handler, navigation) = makeView()
        await load(html, into: view, navigation: navigation)
        try await Task.sleep(for: .milliseconds(100))
        let count = try await view.evaluateJavaScript("document.querySelectorAll('.expand-button').length") as? Int
        XCTAssertEqual(count, 1)
        _ = try await view.evaluateJavaScript("window.originalImage = document.querySelector('[data-kind=image] img'); document.querySelector('.expand-button').click()")
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNotNil(handler.messages["expandMedia"])
        let sameImage = try await view.evaluateJavaScript("document.querySelector('[data-kind=image] img') === window.originalImage && window.originalImage.src === '\(image)'") as? Bool
        XCTAssertEqual(sameImage, true)
        let initial = try await view.evaluateJavaScript("document.querySelector('#media-zoom').textContent") as? String
        XCTAssertNotEqual(initial, "100%")
        let title = try await view.evaluateJavaScript("document.querySelector('#media-title').textContent") as? String
        XCTAssertEqual(title, "Imagem <teste>")
        _ = try await view.evaluateJavaScript("document.querySelector('#media-plus').click()")
        let zoomed = try await view.evaluateJavaScript("document.querySelector('#media-zoom').textContent") as? String
        XCTAssertNotEqual(initial, zoomed)
        view.setFrameSize(NSSize(width: 700, height: 500))
        try await Task.sleep(for: .milliseconds(100))
        let manualAfterResize = try await view.evaluateJavaScript("document.querySelector('#media-zoom').textContent") as? String
        XCTAssertEqual(zoomed, manualAfterResize)
        _ = try await view.evaluateJavaScript("document.querySelector('#media-fit').click()")
        let fitted = try await view.evaluateJavaScript("document.querySelector('#media-zoom').textContent") as? String
        XCTAssertNotEqual(fitted, zoomed)
        view.setFrameSize(NSSize(width: 500, height: 400))
        try await Task.sleep(for: .milliseconds(100))
        let refitted = try await view.evaluateJavaScript("document.querySelector('#media-zoom').textContent") as? String
        XCTAssertNotEqual(refitted, fitted)
        _ = try await view.evaluateJavaScript("window.finishClosingMedia()")
        let restored = try await view.evaluateJavaScript("document.querySelector('#media-viewer').hidden && document.querySelector('[data-kind=image] img') === window.originalImage && window.originalImage.style.position === ''") as? Bool
        XCTAssertEqual(restored, true)
    }

    func testActualChildWindowTracksResizeAndViewportReachesFarEdge() async throws {
        let snapshot = try ReviewSnapshot(url: URL(fileURLWithPath: "/tmp/fixture.md"), bytes: Data("# Test".utf8),
            inlineTitle: nil, format: .markdown, language: nil, firstLine: nil, imageByteLimit: 0, resolve: { _ in nil })
        let file = ReviewFile(document: try MarkdownDocument(snapshot: snapshot))
        let canvas = ReviewWebCanvas(configuration: WKWebViewConfiguration(), lightBackground: 0xfcfbf8)
        let parent = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        parent.contentView?.addSubview(canvas)
        canvas.frame = parent.contentView!.bounds
        canvas.autoresizingMask = [.width, .height]
        let coordinator = DocumentCanvas.Coordinator(file: file, widthMode: .reading, reader: nil, openReference: { _ in })
        coordinator.canvas = canvas
        let handler = Handler()
        for name in ["fileReferences", "anchors", "expandMedia", "closeMedia"] { canvas.webView.configuration.userContentController.add(handler, name: name) }
        let body = "<span class=\"anchor\" data-kind=\"image\"><img width=\"2000\" height=\"1000\" src=\"\(image)\"></span>"
        let html = DocumentCanvas.renderPage(template: try template(), body: body, nonce: "test", hasDiagrams: false, commentsEnabled: false, widthMode: .reading)
        let navigation = Navigation()
        await load(html, into: canvas.webView, navigation: navigation)
        parent.orderFront(nil)
        try await Task.sleep(for: .milliseconds(100))
        _ = try await canvas.webView.evaluateJavaScript("document.querySelector('.expand-button').click()")
        coordinator.showMedia()
        let child = try XCTUnwrap(parent.childWindows?.first)
        let initial = try await canvas.webView.evaluateJavaScript("document.querySelector('#media-zoom').textContent") as? String
        parent.setContentSize(NSSize(width: 800, height: 500))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(child.frame.width, parent.contentView!.bounds.width, accuracy: 1)
        let resized = try await canvas.webView.evaluateJavaScript("document.querySelector('#media-zoom').textContent") as? String
        XCTAssertNotEqual(initial, resized)
        _ = try await canvas.webView.evaluateJavaScript("document.querySelector('#media-plus').click()")
        let manual = try await canvas.webView.evaluateJavaScript("document.querySelector('#media-zoom').textContent") as? String
        parent.setContentSize(NSSize(width: 700, height: 450))
        try await Task.sleep(for: .milliseconds(200))
        let preserved = try await canvas.webView.evaluateJavaScript("document.querySelector('#media-zoom').textContent") as? String
        XCTAssertEqual(manual, preserved)
        _ = try await canvas.webView.evaluateJavaScript("for (let i=0;i<8;i++) document.querySelector('#media-plus').click(); const v=document.querySelector('#media-viewport'); v.scrollLeft=v.scrollWidth; v.scrollTop=v.scrollHeight")
        try await Task.sleep(for: .milliseconds(100))
        let reached = try await canvas.webView.evaluateJavaScript("(() => { const v=document.querySelector('#media-viewport'); const i=document.querySelector('[data-kind=image] img').getBoundingClientRect(); const b=v.getBoundingClientRect(); return v.scrollLeft > 0 && v.scrollTop > 0 && Math.abs(i.right - (b.left + v.clientWidth - 16)) < 2 && Math.abs(i.bottom - (b.top + v.clientHeight - 16)) < 2; })()") as? Bool
        XCTAssertEqual(reached, true)
        coordinator.closeMedia()
        parent.orderOut(nil)
    }

    func testSelectionOffsetsExcludeInlineExpandButton() async throws {
        let body = """
        <p id="p1" class="anchor" data-kind="paragraph"><span data-text>antes <span id="i1" class="anchor" data-kind="image"><img src="\(image)"></span>depois</span></p>
        """
        let html = DocumentCanvas.renderPage(template: try template(), body: body, nonce: "test",
                                             hasDiagrams: false, commentsEnabled: true, widthMode: .reading)
        let (view, handler, navigation) = makeView()
        await load(html, into: view, navigation: navigation)
        try await Task.sleep(for: .milliseconds(100))
        _ = try await view.evaluateJavaScript("""
          const block = document.querySelector('[data-text]');
          const range = document.createRange();
          range.setStart(block.lastChild, 0); range.setEnd(block.lastChild, 6);
          getSelection().removeAllRanges(); getSelection().addRange(range); window.commentSelection();
        """)
        try await Task.sleep(for: .milliseconds(50))
        let json = try XCTUnwrap(handler.messages["anchors"] as? String)
        let targets = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        let selection = try XCTUnwrap(targets.first?["selection"] as? [String: Any])
        XCTAssertEqual(selection["startUTF16"] as? Int, 6)
        XCTAssertEqual(selection["endUTF16"] as? Int, 12)
        XCTAssertEqual(selection["quote"] as? String, "depois")
        _ = try await view.evaluateJavaScript("window.paintComments([], [{id:'p1', selection: {startUTF16: 6, endUTF16: 12, quote:'depois'}}], false)")
        let painted = try await view.evaluateJavaScript("Array.from(CSS.highlights.get('review-active'))[0].toString()") as? String
        XCTAssertEqual(painted, "depois")
    }
}
