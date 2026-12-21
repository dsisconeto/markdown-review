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
}
