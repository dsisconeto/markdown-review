import ReviewCore
import SwiftUI
import WebKit

struct PullRequestCanvas: NSViewRepresentable {
    @ObservedObject var session: PullRequestSession

    func makeCoordinator() -> Bridge { Bridge(session) }

    func makeNSView(context: Context) -> ReviewWebCanvas {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "pullRequest")
        let canvas = ReviewWebCanvas(configuration: config, lightBackground: 0xfbfaf7)
        let webView = canvas.webView
        context.coordinator.canvas = canvas
        webView.navigationDelegate = context.coordinator
        if let url = Bundle.main.url(forResource: "pull-request", withExtension: "html") ?? packageResourceURL("pull-request", "html"),
           webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) != nil {
            return canvas
        }
        canvas.showLoadFailure()
        return canvas
    }

    func updateNSView(_ canvas: ReviewWebCanvas, context: Context) {
        context.coordinator.render(in: canvas.webView)
    }

    static func dismantleNSView(_ canvas: ReviewWebCanvas, coordinator: Bridge) {
        canvas.webView.configuration.userContentController.removeScriptMessageHandler(forName: "pullRequest")
        canvas.webView.navigationDelegate = nil
    }

    @MainActor
    final class Bridge: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        private struct Row: Encodable {
            let kind: String
            let text: String
            var old: Int? = nil
            var new: Int? = nil
            var contextStart: Int? = nil
            var contextEnd: Int? = nil
            var threads: [String] = []
            var implementation: Int? = nil
            var direction: String? = nil
        }

        private struct Document: Encodable {
            let generation: Int
            let language: String?
            let rows: [Row]
            let complete: [String]
            let jump: Int
            let side: PullRequestDiff.Side?
            let scroll: Double?
            let expanded: [Int]
            let draftLines: [Int]
            let capabilities: [String]
        }

        weak var canvas: ReviewWebCanvas?
        let session: PullRequestSession
        private var ready = false
        private var last: Data?

        init(_ session: PullRequestSession) { self.session = session }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            render(in: webView)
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

        func render(in webView: WKWebView) {
            guard ready, let cursor = session.cursor else { return }
            let changed = session.changed
            let lines = session.lines
            let hunks = changed?.diff.hunks ?? []
            var rows: [Row] = []
            var implementations: [Int: PullRequestSession.Destination] = [:]
            if session.features.contains(.implementation) {
                for symbol in session.outline where symbol.implementationDirection != nil {
                    if implementations[symbol.line] == nil { implementations[symbol.line] = symbol }
                }
            }
            func threads(_ number: Int?, _ side: PullRequestDiff.Side) -> [String] {
                guard let number else { return [] }
                return (session.loaded?.threads ?? []).filter {
                    $0.path == cursor.path && $0.line == number && $0.side == side
                }.flatMap { thread in
                    thread.comments.map { comment in
                        "\(comment.author?.login ?? "GitHub") · \(comment.createdAt)\(thread.resolved ? " · Resolvida" : "")\n\(comment.body)"
                    }
                }
            }
            if cursor.diff {
                var last = 0
                var lastOld = 0
                for hunk in hunks {
                    let first = hunk.newBefore + 1
                    if first > last + 1 {
                        rows.append(Row(kind: "gap", text: "Expandir \(first - last - 1) linhas de contexto",
                                        old: hunk.oldBefore - hunk.newBefore, contextStart: last + 1, contextEnd: first - 1))
                    }
                    rows.append(Row(kind: "hunk", text: hunk.header))
                    for line in hunk.lines {
                        rows.append(Row(kind: line.kind.rawValue, text: line.text, old: line.old, new: line.new,
                                        threads: threads(line.new, .right) + threads(line.old, .left),
                                        implementation: line.new.flatMap { implementations[$0]?.character },
                                        direction: line.new.flatMap { implementations[$0]?.implementationDirection }))
                    }
                    last = hunk.newAfter
                    lastOld = hunk.oldAfter
                }
                if !hunks.isEmpty && last < lines.count {
                    rows.append(Row(kind: "gap", text: "Expandir \(lines.count - last) linhas de contexto",
                                    old: lastOld - last, contextStart: last + 1, contextEnd: lines.count))
                }
                if hunks.isEmpty { rows.append(Row(kind: "hunk", text: "Sem diff de texto disponível no GitHub.")) }
            } else {
                var kinds: [Int: String] = [:]
                var leftThreads: [Int: [String]] = [:]
                for hunk in hunks {
                    var next = hunk.newBefore + 1
                    for line in hunk.lines {
                        if let current = line.new {
                            if line.kind == .addition { kinds[current] = "full-addition" }
                            if let old = line.old {
                                leftThreads[current, default: []] += threads(old, .left)
                            }
                            next = current + 1
                        } else if let old = line.old {
                            let neighbor = min(next, max(lines.count, 1))
                            kinds[neighbor] = kinds[neighbor] ?? "full-removal"
                            leftThreads[neighbor, default: []] += threads(old, .left).map {
                                "Linha removida \(old) · LEFT\n\(line.text)\n\($0)"
                            }
                        }
                    }
                }
                rows = lines.enumerated().map {
                    let line = $0.offset + 1
                    return Row(kind: kinds[line] ?? "full", text: $0.element, new: line, threads: threads(line, .right) + (leftThreads[line] ?? []),
                               implementation: implementations[line]?.character,
                               direction: implementations[line]?.implementationDirection)
                }
                if rows.isEmpty {
                    let removed = leftThreads.keys.sorted().flatMap { leftThreads[$0] ?? [] }
                    if !removed.isEmpty {
                        rows = [Row(kind: "removal-anchor", text: "Comentários de linhas removidas", threads: removed)]
                    } else if let message = session.fileError {
                        rows = [Row(kind: "hunk", text: message)]
                    }
                }
            }
            let language = ReviewInput.language(for: cursor.path)
            let info = Document(generation: session.selectionJump, language: language, rows: rows, complete: cursor.diff ? lines : [],
                                jump: cursor.line, side: cursor.side, scroll: cursor.scroll, expanded: cursor.expandedContext.sorted(),
                                draftLines: session.annotation.drafts.filter { $0.path == cursor.path }.map(\.line),
                                capabilities: session.features.map(\.rawValue).sorted())
            guard let data = try? JSONEncoder().encode(info), data != last else { return }
            last = data
            webView.callAsyncJavaScript("render(documentModel)", arguments: [
                "documentModel": (try? JSONSerialization.jsonObject(with: data)) ?? [:]
            ], in: nil, in: .page, completionHandler: nil)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let action = body["action"] as? String,
                  body["generation"] as? Int == session.selectionJump else { return }
            if action == "viewport", let offset = body["offset"] as? Double, let expanded = body["expanded"] as? [Int] {
                session.noteViewport(scroll: offset, expanded: expanded)
                return
            }
            if action == "leave" { session.clearHover(); return }
            guard let first = body["first"] as? Int, first > 0,
                  let last = body["last"] as? Int, last > 0,
                  let code = body["side"] as? String, let side = PullRequestDiff.Side(rawValue: code) else { return }
            let selected = PullRequestSession.Selection(first: first, last: last, side: side,
                                                        character: body["character"] as? Int ?? 0, token: body["token"] as? String ?? "")
            let passive = action == "hover" && body["passive"] as? Bool == true
            if !passive { session.selecting = selected }
            if action == "comment" { session.createComment() }
            else if let feature = LanguageFeature(rawValue: action) { session.use(feature, cursor: selected, passive: passive) }
        }
    }
}
