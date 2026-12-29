import XCTest
@testable import MarkdownReview

final class DocumentSidebarSizingTests: XCTestCase {
    func testNavigationRestoresPreferredListAfterSingleListFallback() {
        let files = ReviewNavigationList.files
        XCTAssertEqual(files.displayed(hasFiles: true, hasSections: true), .files)
        XCTAssertEqual(files.displayed(hasFiles: false, hasSections: true), .sections)
        XCTAssertNil(files.displayed(hasFiles: false, hasSections: false))

        let sections = files.other
        XCTAssertEqual(sections.displayed(hasFiles: true, hasSections: true), .sections)
        XCTAssertEqual(sections.displayed(hasFiles: true, hasSections: false), .files)
        XCTAssertEqual(sections.displayed(hasFiles: true, hasSections: true), .sections)
        XCTAssertEqual(sections.other, .files)
    }

    func testDefaultWidthsShrinkAtWindowMinimumAndRestoreAtOriginalSize() {
        let sizing = DocumentSidebarSizing()
        let roomy = DocumentSidebarSizing.Space(windowWidth: 1280)
        let narrow = DocumentSidebarSizing.Space(windowWidth: 795)

        XCTAssertEqual(sizing.visibleWidths(in: roomy).navigation, 220)
        XCTAssertEqual(sizing.visibleWidths(in: roomy).feedback, 322)
        let constrained = sizing.visibleWidths(in: narrow)
        XCTAssertEqual(constrained.navigation, DocumentSidebar.navigation.minimumWidth)
        XCTAssertGreaterThanOrEqual(constrained.feedback, DocumentSidebar.feedback.minimumWidth)
        XCTAssertEqual(constrained.navigation + constrained.feedback, narrow.sidebarWidth)
        XCTAssertEqual(sizing.visibleWidths(in: roomy).navigation, 220)
        XCTAssertEqual(sizing.visibleWidths(in: roomy).feedback, 322)
    }

    func testDividersTrackDragWhenBothPreferredWidthsExceedNarrowWindow() {
        var sizing = DocumentSidebarSizing()
        let roomy = DocumentSidebarSizing.Space(windowWidth: 1600)
        let narrow = DocumentSidebarSizing.Space(windowWidth: 1034)
        sizing.resize(.navigation, to: 700, in: roomy)
        sizing.resize(.feedback, to: 700, in: roomy)
        XCTAssertEqual(sizing.navigationWidth, 540)
        XCTAssertEqual(sizing.feedbackWidth, 540)

        sizing.resize(.feedback, to: 500, in: narrow)
        XCTAssertEqual(sizing.visibleWidths(in: narrow).navigation, 160)
        XCTAssertEqual(sizing.visibleWidths(in: narrow).feedback, 500)
        XCTAssertEqual(sizing.visibleWidths(in: roomy).navigation, 540)
        XCTAssertEqual(sizing.visibleWidths(in: roomy).feedback, 500)

        sizing.resize(.navigation, to: 650, in: narrow)
        XCTAssertEqual(sizing.visibleWidths(in: narrow).navigation, 410)
        XCTAssertEqual(sizing.visibleWidths(in: narrow).feedback, 250)
        XCTAssertEqual(sizing.visibleWidths(in: roomy).feedback, 500)
    }

    func testClosingEitherSidebarReleasesItsWidthAndPreservesBothChoices() {
        var sizing = DocumentSidebarSizing(feedbackWidth: 305)
        let both = DocumentSidebarSizing.Space(windowWidth: 1280)
        sizing.resize(.navigation, to: 295, in: both)
        sizing.resize(.feedback, to: 385, in: both)

        let onlyNavigation = DocumentSidebarSizing.Space(windowWidth: 1280, showsFeedback: false)
        XCTAssertEqual(sizing.visibleWidths(in: onlyNavigation).navigation, 295)
        XCTAssertEqual(sizing.visibleWidths(in: onlyNavigation).feedback, 0)
        let onlyFeedback = DocumentSidebarSizing.Space(windowWidth: 1280, showsNavigation: false)
        XCTAssertEqual(sizing.visibleWidths(in: onlyFeedback).navigation, 0)
        XCTAssertEqual(sizing.visibleWidths(in: onlyFeedback).feedback, 385)
        XCTAssertEqual(sizing.visibleWidths(in: both).navigation, 295)
        XCTAssertEqual(sizing.visibleWidths(in: both).feedback, 385)
    }
}
