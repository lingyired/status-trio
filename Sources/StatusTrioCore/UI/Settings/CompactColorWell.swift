import AppKit
import SwiftUI

/// The app-wide custom-color well.
///
/// A standard `ColorPicker` opens the full Colors window. The minimal
/// `NSColorWell` style opens the compact system color popover instead, while
/// keeping the native color panel behavior and drag/drop support.
struct CompactColorPicker: View {
    let label: String
    @Binding var selection: Color
    var width: CGFloat = 48
    var height: CGFloat = 26

    var body: some View {
        CompactColorWell(
            color: NSColor(selection),
            accessibilityLabel: label,
            size: CGSize(width: width, height: height)
        ) { color in
            selection = Color(nsColor: color)
        }
        .frame(width: width, height: height)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct CompactColorWell: NSViewRepresentable {
    let color: NSColor
    let accessibilityLabel: String
    var size = CGSize(width: 48, height: 26)
    let onChange: (NSColor) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onChange: onChange)
    }

    func makeNSView(context: Context) -> NSColorWell {
        let well = NSColorWell()
        well.colorWellStyle = .minimal
        well.isContinuous = true
        well.target = context.coordinator
        well.action = #selector(Coordinator.colorChanged(_:))
        well.setAccessibilityLabel(accessibilityLabel)
        well.translatesAutoresizingMaskIntoConstraints = false
        well.widthAnchor.constraint(equalToConstant: size.width).isActive = true
        well.heightAnchor.constraint(equalToConstant: size.height).isActive = true
        return well
    }

    func updateNSView(_ well: NSColorWell, context: Context) {
        if !well.color.isEqual(color) { well.color = color }
        well.setAccessibilityLabel(accessibilityLabel)
        context.coordinator.onChange = onChange
    }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: (NSColor) -> Void

        init(onChange: @escaping (NSColor) -> Void) {
            self.onChange = onChange
        }

        @objc func colorChanged(_ sender: NSColorWell) {
            onChange(sender.color)
        }
    }
}
