import AppKit
import SwiftUI

struct CaptureTileButton: NSViewRepresentable {
    let title: String
    @EnvironmentObject private var localization: Localization

    func makeNSView(context: Context) -> CameraButton {
        let button = CameraButton(title: "", target: nil, action: nil)
        button.isBordered = false
        button.isTransparent = true
        button.target = button
        button.action = #selector(CameraButton.showCameraMenu)
        return button
    }

    func updateNSView(_ button: CameraButton, context: Context) {
        button.setAccessibilityLabel(title)
        button.helpTitle = localization.string(.personalCameraHelp)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CameraButton, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }
}

final class CameraButton: NSButton {
    var helpTitle = ""

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func validRequestor(
        forSendType sendType: NSPasteboard.PasteboardType?,
        returnType: NSPasteboard.PasteboardType?
    ) -> Any? {
        if sendType == nil, let returnType, NSImage.imageTypes.contains(returnType.rawValue) { return PersonalActions.shared }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    override func mouseDown(with event: NSEvent) {
        showCameraMenu(with: event)
    }

    @objc func showCameraMenu() {
        guard let window else { return }
        let point = convert(NSPoint(x: bounds.minX, y: isFlipped ? bounds.maxY : bounds.minY), to: nil)
        guard let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 0
        ) else { return }
        showCameraMenu(with: event)
    }

    private func showCameraMenu(with event: NSEvent) {
        PersonalActions.shared.clearMessage()
        window?.makeFirstResponder(self)
        // AppKit adds the available Continuity Camera devices to this contextual menu.
        let menu = NSMenu()
        let help = menu.addItem(withTitle: helpTitle, action: #selector(openCameraHelp), keyEquivalent: "")
        help.target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func openCameraHelp() {
        if let url = URL(string: "https://support.apple.com/102332") {
            NSWorkspace.shared.open(url)
        }
    }
}
