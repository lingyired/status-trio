import AppKit
import XCTest
@testable import StatusTrioCore

/// A ring instance turns one `IconSceneState` into the image a status item
/// draws plus the width that item claims. These pin the contract the runtime
/// depends on: a real raster for a supported scene, the same pixels for the same
/// request, and `nil` — never a blank or half-drawn image — for a request the
/// shared renderer cannot serve.
@MainActor
final class RingIconInstanceRendererTests: XCTestCase {
    private let size: CGFloat = 18
    private let scale: CGFloat = 2

    // MARK: - Rendering

    func testRendersNonNil() throws {
        let render = try XCTUnwrap(RingIconInstanceRenderer.render(
            scene: Self.ringScene,
            size: size,
            scale: scale,
            appearance: .default,
            phase: nil
        ))

        let pad = StatusIconRenderer.menuBarArtworkBottomPad
        XCTAssertGreaterThan(render.width, 0)
        XCTAssertEqual(render.width, render.image.size.width)
        // The menu-bar raster carries the transparent bottom pad that lifts the
        // artwork inside the status button.
        XCTAssertEqual(render.image.size.height, size + pad)

        // A non-nil result has to carry actual ink, not an empty raster sized
        // to the request.
        let pixels = try pixels(of: render.image)
        XCTAssertEqual(pixels.width, Int(size * scale))
        XCTAssertEqual(pixels.height, Int(((size + pad) * scale).rounded(.up)))
        XCTAssertTrue(pixels.bytes.contains { $0 > 0 })
    }

    func testRejectsInvalidSize() {
        let invalid: [(size: CGFloat, scale: CGFloat)] = [
            (0, scale),
            (-size, scale),
            (.nan, scale),
            (size, 0),
            (size, -scale),
            (size, .infinity),
        ]

        for request in invalid {
            XCTAssertNil(
                RingIconInstanceRenderer.render(
                    scene: Self.ringScene,
                    size: request.size,
                    scale: request.scale,
                    appearance: .default,
                    phase: nil
                ),
                "size \(request.size), scale \(request.scale) must not render"
            )
        }
    }

    func testThemeChangesImage() throws {
        let light = try XCTUnwrap(RingIconInstanceRenderer.render(
            scene: Self.ringScene,
            size: size,
            scale: scale,
            appearance: SystemIconAppearanceTheme(style: .defaultStyle, appearance: .light),
            phase: nil
        ))
        let dark = try XCTUnwrap(RingIconInstanceRenderer.render(
            scene: Self.ringScene,
            size: size,
            scale: scale,
            appearance: SystemIconAppearanceTheme(style: .defaultStyle, appearance: .dark),
            phase: nil
        ))

        XCTAssertEqual(light.width, dark.width)
        XCTAssertNotEqual(try pixels(of: light.image).bytes, try pixels(of: dark.image).bytes)
    }

    func testPhaseChangesImage() throws {
        let first = try XCTUnwrap(RingIconInstanceRenderer.render(
            scene: Self.chargingRingScene,
            size: size,
            scale: scale,
            appearance: .default,
            phase: ChargingEffectPhase(step: 2, stepsPerCycle: 20, kind: .steady)
        ))
        let later = try XCTUnwrap(RingIconInstanceRenderer.render(
            scene: Self.chargingRingScene,
            size: size,
            scale: scale,
            appearance: .default,
            phase: ChargingEffectPhase(step: 8, stepsPerCycle: 20, kind: .steady)
        ))

        XCTAssertEqual(first.width, later.width)
        XCTAssertNotEqual(try pixels(of: first.image).bytes, try pixels(of: later.image).bytes)
    }

    // MARK: - Fixtures

    private static let ringScene = IconSceneState(
        outerRing: OuterRingState(
            segments: [RingSegmentState(progress: 0.62, color: .critical)],
            gap: .closed
        ),
        center: .text(IconTextState(text: "62", color: .primary, scale: 1))
    )

    /// The charging effect is only drawn for a ring that carries the shared
    /// effect metadata, so a phase test needs one or the two frames would be
    /// identical for a reason unrelated to the phase.
    private static let chargingRingScene = IconSceneState(
        outerRing: OuterRingState(
            segments: [RingSegmentState(progress: 0.55, color: .powered)],
            gap: .closed,
            effect: RingEffectState(pulsesAccessory: false, tintsAccessory: false)
        ),
        center: .text(IconTextState(text: "85%", color: .primary, scale: 1))
    )

    private func pixels(of image: NSImage) throws -> PixelBuffer {
        let cgImage = try XCTUnwrap(
            image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        )
        return try PixelBuffer(image: cgImage)
    }
}
