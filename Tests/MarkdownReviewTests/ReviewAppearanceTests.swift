import AppKit
import WebKit
import XCTest
@testable import MarkdownReview

final class ReviewAppearanceTests: XCTestCase {
    func testPreferenceDefaultsToSystemAndPersistsEachSelection() throws {
        let name = "review-appearance-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        XCTAssertEqual(ReviewAppearance(defaults: defaults), .system)
        for mode in ReviewAppearance.allCases {
            mode.save(to: defaults)
            let reopened = try XCTUnwrap(UserDefaults(suiteName: name))
            XCTAssertEqual(ReviewAppearance(defaults: reopened), mode)
        }

        defaults.set("future-mode", forKey: ReviewAppearance.preferenceKey)
        XCTAssertEqual(ReviewAppearance(defaults: defaults), .system)
    }

    @MainActor
    func testSystemInheritsAppearanceAndOverridesUseAquaOrDarkAqua() {
        XCTAssertNil(ReviewAppearance.system.appKitAppearance)
        XCTAssertEqual(ReviewAppearance.light.appKitAppearance?.name, .aqua)
        XCTAssertEqual(ReviewAppearance.dark.appKitAppearance?.name, .darkAqua)
    }

    @MainActor
    func testWebCanvasLoadingCoverUsesCurrentAppearance() throws {
        _ = NSApplication.shared
        for lightBackground: UInt32 in [0xfcfbf8, 0xfbfaf7] {
            let canvas = ReviewWebCanvas(configuration: WKWebViewConfiguration(), lightBackground: lightBackground)
            let cover = try XCTUnwrap(canvas.subviews.last)
            XCTAssertFalse(cover.isHidden)
            XCTAssertFalse(canvas.webView.isHidden)

            canvas.appearance = NSAppearance(named: .darkAqua)
            XCTAssertEqual(cover.layer?.backgroundColor, ReviewPalette.rgb(0x242220).cgColor)
            canvas.appearance = NSAppearance(named: .aqua)
            XCTAssertEqual(cover.layer?.backgroundColor, ReviewPalette.rgb(lightBackground).cgColor)
            XCTAssertFalse(cover.isHidden)
        }
    }

    @MainActor
    func testWebCanvasCanRevealAnOccludedPageOrShowAnError() async throws {
        _ = NSApplication.shared
        let canvas = ReviewWebCanvas(configuration: WKWebViewConfiguration(), lightBackground: 0xfcfbf8)
        let cover = try XCTUnwrap(canvas.subviews.last)
        canvas.revealAfterPaint()
        for _ in 0..<20 where !cover.isHidden {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(cover.isHidden)

        canvas.showLoadFailure()
        canvas.revealAfterPaint()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertFalse(cover.isHidden)
        let message = try XCTUnwrap(cover.subviews.first as? NSTextField)
        XCTAssertFalse(message.isHidden)
    }
}
