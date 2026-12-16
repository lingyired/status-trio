import AppKit
import CoreGraphics
import Testing
@testable import StatusTrioCore

/// The inactive track is painted with 22% ink. Core Graphics antialiases each
/// segment of the sampled rounded-square track separately, so a translucent
/// stroke that is painted segment by segment accumulates alpha where two
/// partially covered segments overlap and shows up as bright pinpoints. The
/// finished stroke must composite once, keeping every pixel at single-pass
/// opacity.
@MainActor
struct RoundedSquareTrackOpacityTests {
    /// One 22% pass plus 8-bit rounding headroom. Double-composited pixels are
    /// about 39% (≈100/255) and fail this bound clearly.
    private static let singlePassAlphaCeiling = 70

    @Test func standardRoundedSquareTrackKeepsSinglePassOpacity() throws {
        for gap in [RingGapStyle.closed, .value] {
            for size in [22.0, 24.0, 25.0, 26.0, 28.0] as [CGFloat] {
                let scene = IconSceneState(outerRing: OuterRingState(
                    segments: [RingSegmentState(progress: 0.36, color: .powered)],
                    gap: gap,
                    shape: .roundedSquare
                ))
                let peak = try trackAlphaPeak(scene: scene, size: size)
                #expect(peak >= 50, "Expected a visible track for gap \(gap) at size \(size)")
                #expect(
                    peak <= Self.singlePassAlphaCeiling,
                    "Track alpha \(peak) exceeds one 22% pass for gap \(gap) at size \(size)"
                )
            }
        }
    }

    @Test func roundedSquareAirPodsTrackKeepsSinglePassOpacity() throws {
        for size in [22.0, 24.0, 25.0, 26.0, 28.0] as [CGFloat] {
            let scene = IconSceneState(outerRing: OuterRingState(
                segments: [
                    RingSegmentState(progress: 1, color: .powered, position: .left),
                    RingSegmentState(progress: 1, color: .powered, position: .right)
                ],
                gap: .value,
                layout: .leftRight,
                shape: .roundedSquare
            ))
            let peak = try trackAlphaPeak(scene: scene, size: size)
            #expect(peak >= 50, "Expected a visible AirPods track at size \(size)")
            #expect(
                peak <= Self.singlePassAlphaCeiling,
                "AirPods track alpha \(peak) exceeds one 22% pass at size \(size)"
            )
        }
    }

    private func trackAlphaPeak(scene: IconSceneState, size: CGFloat) throws -> Int {
        let environment = StatusIconRenderer.renderEnvironment(
            size: size,
            scale: 2,
            appearance: NSAppearance(named: .darkAqua),
            supersample: 2
        )
        let image = try #require(StatusIconRenderer.render(
            scene: scene,
            environment: environment,
            phase: nil,
            regions: .ringTrack
        ))
        let pixels = try PixelBuffer(image: image)
        var peak = 0
        for offset in stride(from: 3, to: pixels.bytes.count, by: 4) {
            peak = max(peak, Int(pixels.bytes[offset]))
        }
        return peak
    }
}
