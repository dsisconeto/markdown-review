import AppKit
import SwiftUI

struct SearchField: NSViewRepresentable {
    let query: String
    let focusRequest: Int
    let change: (String) -> Void
    let move: (Int) -> Void
    let close: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.delegate = context.coordinator
        field.placeholderString = "Buscar texto"
        field.setAccessibilityLabel("Buscar texto")
        field.font = .systemFont(ofSize: 12)
        field.lineBreakMode = .byClipping
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if field.stringValue != query { field.stringValue = query }
        if coordinator.focusRequest != focusRequest {
            coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window, window.isKeyWindow else { return }
                field.selectText(nil)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField
        var focusRequest = 0

        init(_ parent: SearchField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.change(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                parent.close()
                return true
            }
            if selector == #selector(NSResponder.insertNewline(_:)) ||
                selector == #selector(NSResponder.insertLineBreak(_:)) ||
                selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
                let backwards = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
                parent.move(backwards ? -1 : 1)
                return true
            }
            return false
        }
    }
}
