import AppKit
import SwiftUI

enum DocumentSidebar: String {
    case navigation
    case feedback

    var minimumWidth: CGFloat {
        switch self {
        case .navigation: 160
        case .feedback: 250
        }
    }

    var symbol: String {
        switch self {
        case .navigation: "sidebar.left"
        case .feedback: "sidebar.right"
        }
    }
}

struct DocumentSidebarSizing {
    static let minimumDocumentWidth: CGFloat = 360
    static let dividerWidth: CGFloat = 7
    static let maximumSidebarWidth: CGFloat = 540

    struct Space {
        let windowWidth: CGFloat
        var showsNavigation = true
        var showsFeedback = true

        var sidebarWidth: CGFloat {
            let dividerCount = (showsNavigation ? 1 : 0) + (showsFeedback ? 1 : 0)
            return windowWidth - minimumDocumentWidth - dividerWidth * CGFloat(dividerCount)
        }
    }

    private(set) var navigationWidth: CGFloat = 220
    private(set) var feedbackWidth: CGFloat = 322
    private var lastResizedSidebar: DocumentSidebar?

    init(feedbackWidth: CGFloat = 322) {
        self.feedbackWidth = feedbackWidth
    }

    func visibleWidths(in space: Space) -> (navigation: CGFloat, feedback: CGFloat) {
        let navigation = space.showsNavigation ? navigationWidth : 0
        let feedback = space.showsFeedback ? feedbackWidth : 0
        let navigationRoom = max(0, navigation - DocumentSidebar.navigation.minimumWidth)
        let feedbackRoom = max(0, feedback - DocumentSidebar.feedback.minimumWidth)
        let excess = max(0, navigation + feedback - space.sidebarWidth)
        // Preserve the last dragged width as far as space and the other pane's
        // minimum allow. On a fresh window, shrink both panes evenly.
        let navigationShare = switch lastResizedSidebar {
        case .navigation: CGFloat.zero
        case .feedback: excess
        case nil: excess / 2
        }
        let navigationReduction = min(navigationRoom, max(navigationShare, excess - feedbackRoom))
        let feedbackReduction = min(feedbackRoom, excess - navigationReduction)
        return (navigation - navigationReduction, feedback - feedbackReduction)
    }

    mutating func resize(_ side: DocumentSidebar, to width: CGFloat, in space: Space) {
        let otherMinimum: CGFloat
        switch side {
        case .navigation:
            otherMinimum = space.showsFeedback ? DocumentSidebar.feedback.minimumWidth : 0
        case .feedback:
            otherMinimum = space.showsNavigation ? DocumentSidebar.navigation.minimumWidth : 0
        }
        let chosenWidth = max(side.minimumWidth, min(width, Self.maximumSidebarWidth, space.sidebarWidth - otherMinimum))
        lastResizedSidebar = side
        switch side {
        case .navigation: navigationWidth = chosenWidth
        case .feedback: feedbackWidth = chosenWidth
        }
    }

}

struct DocumentSidebarLayout<Navigation: View, Document: View, Feedback: View>: View {
    let showsNavigation: Bool
    private let keepsNavigationMounted: Bool
    let showsFeedback: Bool
    let panelColor: Color
    @State private var sizing: DocumentSidebarSizing
    private let navigation: Navigation
    private let document: Document
    private let feedback: Feedback

    init(
        showsNavigation: Bool,
        keepsNavigationMounted: Bool = false,
        showsFeedback: Bool,
        panelColor: Color,
        initialFeedbackWidth: CGFloat = 322,
        @ViewBuilder navigation: () -> Navigation,
        @ViewBuilder document: () -> Document,
        @ViewBuilder feedback: () -> Feedback
    ) {
        self.showsNavigation = showsNavigation
        self.keepsNavigationMounted = keepsNavigationMounted
        self.showsFeedback = showsFeedback
        self.panelColor = panelColor
        _sizing = State(initialValue: DocumentSidebarSizing(feedbackWidth: initialFeedbackWidth))
        self.navigation = navigation()
        self.document = document()
        self.feedback = feedback()
    }

    var body: some View {
        GeometryReader { geometry in
            let space = DocumentSidebarSizing.Space(
                windowWidth: geometry.size.width, showsNavigation: showsNavigation, showsFeedback: showsFeedback
            )
            let widths = sizing.visibleWidths(in: space)
            HStack(spacing: 0) {
                if showsNavigation || keepsNavigationMounted {
                    // Keep the scroll views laid out while the review sidebar is hidden.
                    let navigationWidth = showsNavigation ? widths.navigation : sizing.visibleWidths(
                        in: .init(windowWidth: geometry.size.width, showsFeedback: showsFeedback)
                    ).navigation
                    navigation
                        .frame(width: navigationWidth)
                        .frame(maxHeight: .infinity)
                        .background(panelColor)
                        .opacity(showsNavigation ? 1 : 0)
                        .allowsHitTesting(showsNavigation)
                        .accessibilityHidden(!showsNavigation)
                        .frame(width: widths.navigation)
                }
                if showsNavigation {
                    divider(.navigation, width: widths.navigation) {
                        sizing.resize(.navigation, to: $0, in: space)
                    }
                }
                document.frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsFeedback {
                    divider(.feedback, width: widths.feedback) {
                        sizing.resize(.feedback, to: $0, in: space)
                    }
                    feedback
                        .frame(width: widths.feedback)
                        .frame(maxHeight: .infinity)
                        .background(panelColor)
                }
            }
        }
    }

    private func divider(_ side: DocumentSidebar, width: CGFloat, resize: @escaping (CGFloat) -> Void) -> some View {
        Rectangle()
            .fill(ReviewPalette.line)
            .frame(width: 1)
            .frame(width: DocumentSidebarSizing.dividerWidth)
            .background(panelColor)
            .overlay {
                DocumentSidebarDivider(side: side, width: width, resize: resize)
            }
    }
}

private struct DocumentSidebarDivider: NSViewRepresentable {
    let side: DocumentSidebar
    let width: CGFloat
    let resize: (CGFloat) -> Void

    func makeNSView(context: Context) -> DividerView {
        let view = DividerView()
        view.side = side
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.splitter)
        view.setAccessibilityIdentifier("\(side.rawValue)-divider")
        view.setAccessibilityLabel(side == .navigation ? "Divisor da navegação" : "Divisor do painel direito")
        return view
    }

    func updateNSView(_ view: DividerView, context: Context) {
        view.visibleWidth = width
        view.resize = resize
    }

    final class DividerView: NSView {
        var side: DocumentSidebar = .navigation
        var visibleWidth: CGFloat = 0
        var resize: ((CGFloat) -> Void)?
        private var dragStart: (location: CGFloat, width: CGFloat)?

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func mouseDown(with event: NSEvent) {
            dragStart = (event.locationInWindow.x, visibleWidth)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let dragStart else { return }
            let translation = event.locationInWindow.x - dragStart.location
            resize?(dragStart.width + (side == .navigation ? translation : -translation))
        }

        override func mouseUp(with event: NSEvent) {
            dragStart = nil
        }
    }
}
