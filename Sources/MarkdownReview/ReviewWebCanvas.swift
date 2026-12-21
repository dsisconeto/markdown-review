import AppKit
import WebKit

final class ReviewWebCanvas: NSView {
    let webView: WKWebView
    private let lightBackground: UInt32
    private let cover = NSView()
    private var revealRequested = false
    private let failureLabel = NSTextField(labelWithString: "Não foi possível carregar o conteúdo.")

    init(configuration: WKWebViewConfiguration, lightBackground: UInt32) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        self.lightBackground = lightBackground
        super.init(frame: .zero)

        webView.autoresizingMask = [.width, .height]
        addSubview(webView)
        cover.autoresizingMask = [.width, .height]
        cover.wantsLayer = true
        addSubview(cover, positioned: .above, relativeTo: webView)
        failureLabel.isHidden = true
        failureLabel.textColor = .secondaryLabelColor
        failureLabel.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(failureLabel)
        NSLayoutConstraint.activate([
            failureLabel.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            failureLabel.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
        ])
        updateBackground()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    private func updateBackground() {
        let color = ReviewPalette.rgb(ReviewPalette.isDark(effectiveAppearance) ? 0x242220 : lightBackground)
        cover.layer?.backgroundColor = color.cgColor
        webView.underPageBackgroundColor = color
    }

    func revealAfterPaint() {
        guard !revealRequested, failureLabel.isHidden else { return }
        revealRequested = true
        // Keep the web view visible under the cover so WebKit can composite the first page.
        webView.callAsyncJavaScript(
            "await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))",
            arguments: [:], in: nil, in: .defaultClient
        ) { [weak self] result in
            if case .success = result { self?.reveal() }
        }
        // Animation frames may be paused for an occluded window.
        Task { [weak self] in
            try await Task.sleep(for: .milliseconds(500))
            self?.reveal()
        }
    }

    func showLoadFailure() {
        failureLabel.isHidden = false
        cover.isHidden = false
    }

    private func reveal() {
        guard failureLabel.isHidden else { return }
        cover.isHidden = true
    }
}
