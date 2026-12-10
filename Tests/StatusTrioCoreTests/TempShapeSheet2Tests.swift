import AppKit
import Testing
@testable import StatusTrioCore

@Suite("TEMP shape sheet2")
@MainActor
struct TempShapeSheet2Tests {
    private func scene(_ shape: IconRingShape) -> IconSceneState {
        IconSceneState(
            outerRing: OuterRingState(
                segments: [RingSegmentState(progress: 0.62, color: .primary)],
                gap: .value,
                accessory: .text(IconTextState(text: "62", color: .primary, scale: 1.8)),
                strokeScale: 1.25,
                shape: shape
            ),
            center: .symbol(IconSymbolState(
                source: .symbol(name: "wifi", variableValue: nil, fallback: nil),
                color: .primary,
                scale: 1.6
            )),
            footer: .dots(DotsState(count: 4, activeCount: 3, color: .primary, strokeScale: 1.25))
        )
    }

    @Test
    func write() throws {
        let shapes: [IconRingShape] = [.roundedSquare, .square]
        let cell: CGFloat = 260
        let sheet = NSImage(size: NSSize(width: cell * CGFloat(shapes.count), height: 300))
        sheet.lockFocus()
        NSColor(white: 0.95, alpha: 1).setFill()
        NSRect(origin: .zero, size: sheet.size).fill()
        for (i, shape) in shapes.enumerated() {
            let image = try #require(StatusIconRenderer.menuBarImage(scene: scene(shape), size: 24, scale: 2))
            let x = CGFloat(i) * cell
            (shape.rawValue as NSString).draw(
                at: CGPoint(x: x + 20, y: 260),
                withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]
            )
            image.draw(in: NSRect(x: x + 80, y: 150, width: 72, height: 75))
            let big = try #require(StatusIconRenderer.render(
                scene: scene(shape),
                environment: StatusIconRenderEnvironment(
                    size: 120, scale: 2,
                    foreground: CGColor(gray: 0, alpha: 1),
                    criticalColor: StatusIconRenderer.defaultCriticalColor
                )
            ))
            NSImage(cgImage: big, size: NSSize(width: 120, height: 120))
                .draw(in: NSRect(x: x + 60, y: 20, width: 120, height: 120))
        }
        sheet.unlockFocus()
        let rep = NSBitmapImageRep(data: sheet.tiffRepresentation!)!
        try #require(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: "/tmp/ringshape/shape-heights-after.png"))
    }
}
