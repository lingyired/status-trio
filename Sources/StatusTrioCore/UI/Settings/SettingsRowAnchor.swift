import SwiftUI

#if DEBUG
/// A zero-size AppKit anchor that carries a stable identifier for a row drawn
/// entirely by SwiftUI.
///
/// A headless `NSHostingView` exposes no SwiftUI accessibility elements, so a
/// rendered row cannot be found from the AppKit hierarchy by its
/// `.accessibilityIdentifier` alone. The layout tests find this anchor instead
/// of guessing from a page height. It draws nothing, takes no space and is
/// compiled out of release builds.
struct SettingsRowAnchor: NSViewRepresentable {
    let identifier: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.setAccessibilityIdentifier(identifier)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.setAccessibilityIdentifier(identifier)
    }
}

extension View {
    /// Marks a SwiftUI row with a stable AppKit-visible identifier for the
    /// rendered-layout tests.
    func settingsRowAnchor(_ identifier: String) -> some View {
        background(SettingsRowAnchor(identifier: identifier).frame(width: 0, height: 0))
    }

    /// An optional anchor: `nil` draws no anchor at all, so a row that has no
    /// state to report does not leave an empty identifier behind.
    @ViewBuilder
    func settingsRowAnchor(_ identifier: String?) -> some View {
        if let identifier {
            settingsRowAnchor(identifier)
        } else {
            self
        }
    }
}
#else
extension View {
    func settingsRowAnchor(_: String) -> some View { self }
    func settingsRowAnchor(_: String?) -> some View { self }
}
#endif
