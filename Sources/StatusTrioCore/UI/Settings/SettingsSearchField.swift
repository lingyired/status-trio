import AppKit
import SwiftUI

/// A native `NSSearchField` bridged into SwiftUI.
///
/// The sidebar search previously hand-rolled a `TextField` with a magnifier
/// glyph and a custom rounded background, which never matched the system
/// search-field appearance (focus ring, placeholder highlight, the built-in
/// clear button). `NSSearchField` gives the exact System Settings look for
/// free and keeps the same two-way text binding.
struct SettingsSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.delegate = context.coordinator
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.font = .systemFont(ofSize: 13)
        field.focusRingType = .default
        return field
    }

    func updateNSView(_ nsView: NSSearchField, context: Context) {
        nsView.placeholderString = placeholder
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        private var parent: SettingsSearchField

        init(_ parent: SettingsSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }

        /// The built-in clear (×) button goes through this delegate callback
        /// rather than `controlTextDidChange`, so sync the binding here too.
        func searchFieldDidEndSearching(_ sender: NSSearchField) {
            parent.text = sender.stringValue
        }

        /// Esc clears the search, matching System Settings.
        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.text = ""
                return true
            }
            return false
        }
    }
}