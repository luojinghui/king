import SwiftUI
import AppKit

/// Borderless text field reporting ↩ (with ⇧), esc and ↑ / ↓, and focusing + selecting all when
/// `focusRequest` changes. Used by the find bar and quick open.
struct KeyCommandField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    var focusRequest = 0
    var fontSize: CGFloat = 13
    var onChange: () -> Void = {}
    var onSubmit: (_ shift: Bool) -> Void = { _ in }
    var onCancel: () -> Void = {}
    var onMove: ((_ delta: Int) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize)
        field.placeholderString = placeholder
        field.delegate = context.coordinator
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setAccessibilityLabel(placeholder)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let c = context.coordinator
        c.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = placeholder
        if c.appliedFocusRequest != focusRequest {
            c.appliedFocusRequest = focusRequest
            DispatchQueue.main.async {
                field.window?.makeFirstResponder(field)
                field.currentEditor()?.selectAll(nil)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: KeyCommandField
        var appliedFocusRequest = -1
        init(_ parent: KeyCommandField) { self.parent = parent }

        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField else { return }
            parent.text = field.stringValue
            parent.onChange()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit(NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
                return true
            case #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
                parent.onSubmit(true)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            case #selector(NSResponder.moveUp(_:)):
                guard let onMove = parent.onMove else { return false }
                onMove(-1)
                return true
            case #selector(NSResponder.moveDown(_:)):
                guard let onMove = parent.onMove else { return false }
                onMove(1)
                return true
            default:
                return false
            }
        }
    }
}
