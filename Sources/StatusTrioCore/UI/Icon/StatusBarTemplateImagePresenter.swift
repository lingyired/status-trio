import AppKit

/// Keeps monochrome primitives system-tintable without making the status
/// button's colored CALayer part of a template-image compositing group.
@MainActor
final class StatusBarTemplateImagePresenter {
    private var imageView: NSImageView?
    private(set) var contentsUpdateCount = 0
    var currentContentFrame: CGRect? { imageView?.frame }
    var presentedImageForDiagnostics: CGImage? {
        imageView?.image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    func display(_ image: NSImage, in host: NSView, contentSize: CGSize) {
        if imageView?.superview !== host {
            clear()
            let view = StatusBarTemplateImageView()
            view.contentTintColor = .labelColor
            view.imageScaling = .scaleNone
            view.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
            view.setAccessibilityElement(false)
            host.addSubview(view)
            imageView = view
        }
        imageView?.image = image
        contentsUpdateCount += 1
        imageView?.frame = StatusIconGeometry.contentFrame(in: host.bounds, contentSize: contentSize)
    }

    func clear() {
        imageView?.removeFromSuperview()
        imageView = nil
    }
}

private final class StatusBarTemplateImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
