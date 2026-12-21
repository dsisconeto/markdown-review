import AppKit
import SwiftUI
import WebKit

enum ReviewAppearance: String, CaseIterable {
    static let preferenceKey = "reviewAppearance"

    case system, light, dark

    init(defaults: UserDefaults) {
        self = defaults.string(forKey: Self.preferenceKey).flatMap(Self.init(rawValue:)) ?? .system
    }

    func save(to defaults: UserDefaults) {
        defaults.set(rawValue, forKey: Self.preferenceKey)
    }

    var title: String {
        switch self {
        case .system: "Sistema"
        case .light: "Claro"
        case .dark: "Escuro"
        }
    }

    var appKitAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum ReviewPalette {
    static let ink = color(light: 0x26241f, dark: 0xf0ebe3)
    static let muted = color(light: 0x665e52, dark: 0xc6beb1)
    static let line = color(light: 0xe6ded1, dark: 0x534b44)
    static let paper = color(light: 0xfcfbf8, dark: 0x242220)
    static let sidebar = color(light: 0xf5f2ec, dark: 0x302d2a)
    static let surface = color(light: 0xffffff, dark: 0x211f1d)
    static let accent = color(light: 0xa13b26, dark: 0xffa384)
    static let approval = color(light: 0x216642, dark: 0x9bceab)
    static let wash = color(light: 0xf8e8df, dark: 0x55392f)
    static let filledLabel = color(light: 0xffffff, dark: 0x271e1a)

    static func color(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            rgb(isDark(appearance) ? dark : light)
        })
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func rgb(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 255) / 255,
            green: CGFloat((value >> 8) & 255) / 255,
            blue: CGFloat(value & 255) / 255,
            alpha: 1
        )
    }
}

struct ProminentActionLabel: View {
    let title: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        if isEnabled {
            Text(title).foregroundStyle(ReviewPalette.filledLabel)
        } else {
            Text(title)
        }
    }
}

final class ReviewWebView: WKWebView {
    private let lightBackground: UInt32

    init(configuration: WKWebViewConfiguration, lightBackground: UInt32) {
        self.lightBackground = lightBackground
        super.init(frame: .zero, configuration: configuration)
        updateBackground()
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    private func updateBackground() {
        let appearance = window == nil ? NSApp.effectiveAppearance : effectiveAppearance
        underPageBackgroundColor = ReviewPalette.rgb(ReviewPalette.isDark(appearance) ? 0x242220 : lightBackground)
    }
}
