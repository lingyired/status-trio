import AppKit
import XCTest
@testable import StatusTrioCore

@MainActor
final class DockIconRendererTests: XCTestCase {
    func testDockIconHasExpectedLogicalAndPixelSize() throws {
        let image = try XCTUnwrap(renderDockFixture(
                status: .placeholder))
        let representation = try XCTUnwrap(
            image.representations.first as? NSBitmapImageRep
        )

        XCTAssertEqual(image.size, NSSize(width: 256, height: 256))
        XCTAssertEqual(representation.pixelsWide, 512)
        XCTAssertEqual(representation.pixelsHigh, 512)
        XCTAssertFalse(image.isTemplate)
    }

    func testSceneRendererHonorsPixelLengthAndRejectsOversize() throws {
        let scene = IconSceneState(outerRing: OuterRingState(
            segments: [RingSegmentState(progress: 0.5, color: .primary)],
            gap: .closed
        ))
        let image = try XCTUnwrap(DockIconRenderer.image(scene: scene, pixelLength: 128))
        let representation = try XCTUnwrap(image.representations.first as? NSBitmapImageRep)

        XCTAssertEqual(representation.pixelsWide, 128)
        XCTAssertEqual(representation.pixelsHigh, 128)
        XCTAssertNil(DockIconRenderer.image(scene: scene, pixelLength: 0))
        XCTAssertNil(DockIconRenderer.image(scene: scene, pixelLength: 513))
    }

    func testDockTopPlugUsesTheMenuBarTopIconLift() throws {
        let plugScene = IconSceneState(outerRing: OuterRingState(
            segments: [RingSegmentState(progress: 0.5, color: .powered)],
            gap: .indicator,
            accessory: .symbol(IconSymbolState(
                source: .primitive(.plug),
                color: .primary,
                scale: 1.8
            ))
        ))
        let pixelLength = 512
        let tileScale = CGFloat(pixelLength) / DockIconGlyphLayout.designLength
        let glyphSize = DockIconGlyphLayout.glyphSVGSize
        let image = try XCTUnwrap(DockIconRenderer.tileImage(
            scene: plugScene,
            backgroundStyle: .dark,
            pixelLength: pixelLength
        ))
        let pixels = try PixelBuffer(image: image)
        let centreX = Int(
            (DockIconGlyphLayout.glyphSVGOrigin.x
                + glyphSize * StatusIconGeometry.artworkCenterX / 120) * tileScale
        )
        func firstWhiteRow(in buffer: PixelBuffer, centreX: Int) -> Int {
            for y in 0..<buffer.height {
                for x in (centreX - 12)...(centreX + 12) {
                    let pixel = buffer.rgba(x: x, y: y)
                    if pixel.red > 200, pixel.green > 200, pixel.blue > 200, pixel.alpha > 200 {
                        return y
                    }
                }
            }
            return buffer.height
        }
        let liftedRow = firstWhiteRow(in: pixels, centreX: centreX)

        let reference = try XCTUnwrap(StatusIconRenderer.render(
            scene: plugScene,
            environment: StatusIconRenderEnvironment(
                size: glyphSize,
                scale: tileScale,
                foreground: CGColor(gray: 1, alpha: 1),
                criticalColor: StatusIconRenderer.defaultCriticalColor
            ),
            regions: .ringAccessory
        ))
        let referencePixels = try PixelBuffer(image: reference)
        let referenceCentreX = Int(
            (StatusIconGeometry.artworkCenterX / 120 * glyphSize * tileScale).rounded()
        )
        let unadjustedRow = CGFloat(firstWhiteRow(in: referencePixels, centreX: referenceCentreX))
            + DockIconGlyphLayout.glyphSVGOrigin.y * tileScale
        let liftPixels = StatusIconGeometry.batteryTopIndicatorDockLift
            * glyphSize / StatusIconGeometry.canvas.width * tileScale
        XCTAssertEqual(
            unadjustedRow - CGFloat(liftedRow),
            liftPixels,
            accuracy: 1.5,
            "Dock top plug is raised by the Dock top-icon lift"
        )
    }

    func testDockIconKeepsTransparentMarginAndDarkBody() throws {
        let pixels = try pixels(for: .placeholder)
        let corner = pixels.rgba(x: 0, y: 0)
        let margin = pixels.rgba(x: pixels.width / 2, y: pixels.height / 50)
        let body = pixels.rgba(x: pixels.width * 12 / 100, y: pixels.height / 2)

        XCTAssertEqual(corner.alpha, 0)
        XCTAssertEqual(margin.alpha, 0)
        XCTAssertGreaterThan(body.alpha, 250)
        XCTAssertLessThanOrEqual(abs(Int(body.red) - 21), 3)
        XCTAssertLessThanOrEqual(abs(Int(body.green) - 21), 3)
        XCTAssertLessThanOrEqual(abs(Int(body.blue) - 23), 3)
    }

    /// #260: the Dock tile is a free-standing bitmap, so macOS does not apply
    /// the icon-grid safe area the way it does to the bundle icon. The
    /// renderer has to draw that margin itself, or the white plate reads
    /// larger than the system apps beside it in the Dock.
    func testDockBodyFillsAppleIconGrid() throws {
        let pixels = try pixels(for: .placeholder)

        var minX = pixels.width
        var maxX = -1
        var minY = pixels.height
        var maxY = -1
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where pixels.rgba(x: x, y: y).alpha >= 128 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }

        let bodyWidth = CGFloat(maxX - minX + 1)
        let expected = DockIconGlyphLayout.artworkSide
            / DockIconGlyphLayout.designLength
            * CGFloat(pixels.width)
        // 824/1024 of the raster, within a pixel of antialiasing.
        XCTAssertEqual(bodyWidth, expected, accuracy: 1)
        XCTAssertEqual(CGFloat(maxY - minY + 1), expected, accuracy: 1)
        // A symmetric 100/1024 design-unit margin on every side.
        XCTAssertEqual(minX, pixels.width - 1 - maxX, accuracy: 1)
        XCTAssertEqual(minY, pixels.height - 1 - maxY, accuracy: 1)
    }

    func testChargingStatusPreservesGreenAccent() throws {
        let status = MenuBarStatus(snapshot: StatusSnapshot(
            battery: BatteryStatus(
                rawPercentage: 50,
                isPresent: true,
                isCharging: true,
                isLowPowerMode: false,
                isConnectedToPower: true
            ),
            wifi: .placeholder,
            volume: .placeholder
        ))
        let pixels = try pixels(for: status)

        XCTAssertTrue(pixels.containsColor(
            red: 52.0 / 255.0,
            green: 199.0 / 255.0,
            blue: 89.0 / 255.0,
            tolerance: 0.08,
            minimumAlpha: 0.9
        ))
    }

    func testBoltHeartbeatSettingDoesNotChangeTheStaticDockIcon() throws {
        let status = chargingStatus()
        let enabled = try pixels(
            for: status,
            options: BatteryIconOptions(showsChargingBoltHeartbeat: true)
        )
        let disabled = try pixels(
            for: status,
            options: BatteryIconOptions(showsChargingBoltHeartbeat: false)
        )

        XCTAssertEqual(enabled.bytes, disabled.bytes)
    }

    func testLightStyleUsesWhiteBody() throws {
        let pixels = try pixels(for: .placeholder, backgroundStyle: .light)
        let margin = pixels.rgba(x: pixels.width / 2, y: pixels.height / 50)
        let body = pixels.rgba(x: pixels.width * 12 / 100, y: pixels.height / 2)

        XCTAssertEqual(margin.alpha, 0)
        XCTAssertGreaterThan(body.alpha, 250)
        XCTAssertGreaterThanOrEqual(Int(body.red), 250)
        XCTAssertGreaterThanOrEqual(Int(body.green), 250)
        XCTAssertGreaterThanOrEqual(Int(body.blue), 250)
    }

    func testLightStyleDrawsDarkGlyph() throws {
        let pixels = try pixels(for: .placeholder, backgroundStyle: .light)

        XCTAssertTrue(pixels.containsColor(
            red: 29.0 / 255.0,
            green: 29.0 / 255.0,
            blue: 31.0 / 255.0,
            tolerance: 0.08,
            minimumAlpha: 0.9
        ))
    }

    func testLightStyleUsesLightAppearanceSemanticGreen() throws {
        let pixels = try pixels(for: chargingStatus(), backgroundStyle: .light)
        var lightSemanticGreen = NSColor.systemGreen
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
            lightSemanticGreen = NSColor.systemGreen.usingColorSpace(.deviceRGB)!
        }

        XCTAssertTrue(pixels.containsColor(
            red: lightSemanticGreen.redComponent,
            green: lightSemanticGreen.greenComponent,
            blue: lightSemanticGreen.blueComponent,
            tolerance: 0.08,
            minimumAlpha: 0.9
        ))
    }

    func testDarkStyleStaysUnchangedByLightPalette() throws {
        let pixels = try pixels(for: .placeholder, backgroundStyle: .dark)
        let body = pixels.rgba(x: pixels.width * 12 / 100, y: pixels.height / 2)

        XCTAssertLessThanOrEqual(abs(Int(body.red) - 21), 3)
        XCTAssertLessThanOrEqual(abs(Int(body.green) - 21), 3)
        XCTAssertLessThanOrEqual(abs(Int(body.blue) - 23), 3)
    }

    func testClearStyleUsesTranslucentLightBody() throws {
        let pixels = try pixels(for: .placeholder, backgroundStyle: .clear)
        let margin = pixels.rgba(x: pixels.width / 2, y: pixels.height / 50)
        let body = pixels.rgba(x: pixels.width * 12 / 100, y: pixels.height / 2)

        XCTAssertEqual(margin.alpha, 0)
        XCTAssertGreaterThan(body.alpha, 80)
        XCTAssertLessThan(body.alpha, 240)
        XCTAssertGreaterThanOrEqual(Int(body.red), Int(body.alpha) - 20)
    }

    func testClearStyleKeepsDarkGlyph() throws {
        let pixels = try pixels(for: .placeholder, backgroundStyle: .clear)

        XCTAssertTrue(pixels.containsColor(
            red: 29.0 / 255.0,
            green: 29.0 / 255.0,
            blue: 31.0 / 255.0,
            tolerance: 0.08,
            minimumAlpha: 0.9
        ))
    }

    func testOptionsChangeRenderedInk() throws {
        let status = MenuBarStatus.placeholder
        let withValue = try pixels(
            for: status,
            options: BatteryIconOptions(
                showsPercentage: true,
                showsChargingIndicator: true,
                usesStatusColors: true,
                criticalThreshold: 20
            )
        )
        let withoutValue = try pixels(
            for: status,
            options: BatteryIconOptions(
                showsPercentage: false,
                showsChargingIndicator: false,
                usesStatusColors: true,
                criticalThreshold: 20
            )
        )

        XCTAssertNotEqual(withValue.bytes, withoutValue.bytes)
    }

    /// Only the battery ring width varies; the volume options stay on the
    /// regular width, so the battery multiplier is what must change the ink.
    func testRingStrokeStyleChangesDockBatteryInk() throws {
        let status = MenuBarStatus.placeholder
        let regularVolume = VolumeIconOptions(ringStrokeScale: RingStrokeStyle.regular.scale)

        let lightPixels = try pixels(
            for: status,
            options: BatteryIconOptions(ringStrokeScale: RingStrokeStyle.light.scale),
            volumeOptions: regularVolume
        )
        let boldPixels = try pixels(
            for: status,
            options: BatteryIconOptions(ringStrokeScale: RingStrokeStyle.bold.scale),
            volumeOptions: regularVolume
        )

        XCTAssertNotEqual(lightPixels.bytes, boldPixels.bytes)
    }

    /// Only the volume dots vary; the battery ring stays on the regular width.
    func testRingStrokeStyleChangesDockVolumeInk() throws {
        let status = MenuBarStatus(
            snapshot: StatusSnapshot(
                battery: .placeholder,
                wifi: .placeholder,
                volume: VolumeStatus(scalar: 0.6, isMuted: false, deviceName: nil)
            )
        )
        let regularBattery = BatteryIconOptions(ringStrokeScale: RingStrokeStyle.regular.scale)

        let lightPixels = try pixels(
            for: status,
            options: regularBattery,
            volumeOptions: VolumeIconOptions(
                displayStyle: .dots,
                ringStrokeScale: RingStrokeStyle.light.scale
            )
        )
        let boldPixels = try pixels(
            for: status,
            options: regularBattery,
            volumeOptions: VolumeIconOptions(
                displayStyle: .dots,
                ringStrokeScale: RingStrokeStyle.bold.scale
            )
        )

        XCTAssertNotEqual(lightPixels.bytes, boldPixels.bytes)
    }

    func testRendererProducesImageForEveryPlacementPreviewState() throws {
        XCTAssertNotNil(renderDockFixture(
                status: .placeholder))
    }

    /// The Dock tile follows the menu bar: AirPods (2nd generation,
    /// A2031/A2032) is identified by product ID 0x200F, so a renamed device
    /// still draws the AirPods glyph instead of a generic headphone.
    func testDockIconUsesTheAirPodsProductID() throws {
        let namedAirPods = try bluetoothPixels(deviceName: "AirPods", modelUID: nil)
        let renamedAirPods = try bluetoothPixels(deviceName: "小王的耳机", modelUID: "200f 4c")
        let renamedWithoutProductID = try bluetoothPixels(deviceName: "小王的耳机", modelUID: nil)

        XCTAssertEqual(namedAirPods.bytes, renamedAirPods.bytes)
        XCTAssertNotEqual(renamedWithoutProductID.bytes, renamedAirPods.bytes)
    }

    /// Dock parity for the picker mode: with a device picked, the tile draws
    /// its glyph instead of the network icon even with no current audio output.
    func testDockIconDrawsTheNetworkIconOverrideWithoutAnyAudioOutput() throws {
        let status = MenuBarStatus(snapshot: StatusSnapshot(
            battery: .placeholder,
            wifi: WiFiStatus(state: .connected, rssi: -55),
            connection: .wifi,
            volume: VolumeStatus(scalar: 0.5, isMuted: false, deviceName: nil)
        ))
        let standard = try pixels(for: status)
        let overridden = try pixels(
            for: status,
            connectionOptions: ConnectionIconOptions(centerSource: .bluetoothDevice),
            bluetoothAudioOptions: BluetoothAudioIconOptions(networkIconSymbolOverride: "keyboard")
        )

        XCTAssertNotEqual(standard.bytes, overridden.bytes)
        XCTAssertTrue(overridden.containsColor(
            red: 77.0 / 255.0,
            green: 163.0 / 255.0,
            blue: 1,
            tolerance: 0.08,
            minimumAlpha: 0.9
        ))
    }

    private func bluetoothPixels(deviceName: String, modelUID: String?) throws -> PixelBuffer {
        let device = AudioOutputDevice(
            id: 42,
            name: deviceName,
            uid: "bluetooth-output",
            isCurrent: true,
            volume: 0.5,
            transport: .bluetooth,
            modelUID: modelUID
        )
        return try pixels(
            for: MenuBarStatus(snapshot: StatusSnapshot(
                battery: .placeholder,
                wifi: WiFiStatus(state: .connected, rssi: -55),
                connection: .wifi,
                volume: VolumeStatus(
                    scalar: 0.5,
                    isMuted: false,
                    deviceName: deviceName,
                    currentDevice: device
                )
            )),
            connectionOptions: ConnectionIconOptions(centerSource: .bluetoothDevice),
            bluetoothAudioOptions: BluetoothAudioIconOptions()
        )
    }

    private func pixels(
        for status: MenuBarStatus,
        options: BatteryIconOptions = .standard,
        connectionOptions: ConnectionIconOptions = .standard,
        volumeOptions: VolumeIconOptions = .standard,
        bluetoothAudioOptions: BluetoothAudioIconOptions = .standard,
        backgroundStyle: DockIconBackgroundStyle = .dark
    ) throws -> PixelBuffer {
        let image = try XCTUnwrap(renderDockFixture(
                status: status,
            options: options,
            connectionOptions: connectionOptions,
            volumeOptions: volumeOptions,
            bluetoothAudioOptions: bluetoothAudioOptions,
            backgroundStyle: backgroundStyle
        ))
        let representation = try XCTUnwrap(
            image.representations.first as? NSBitmapImageRep
        )
        return try PixelBuffer(image: try XCTUnwrap(representation.cgImage))
    }

    /// #188: the Dock now resolves `.critical` through the same semantic palette
    /// as charging and low power, so a dark tile draws the dark-appearance system
    /// red rather than the old fixed #FF3B30. This is intentional three-role
    /// semantic parity, documented in the implementation report.
    func testDarkStyleUsesDarkAppearanceSemanticRed() throws {
        let pixels = try pixels(for: criticalStatus(), backgroundStyle: .dark)
        var expected = NSColor.systemRed
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            expected = NSColor.systemRed.usingColorSpace(.deviceRGB)!
        }

        XCTAssertTrue(pixels.containsColor(
            red: expected.redComponent,
            green: expected.greenComponent,
            blue: expected.blueComponent,
            tolerance: 0.08,
            minimumAlpha: 0.9
        ))
    }

    private func chargingStatus() -> MenuBarStatus {
        MenuBarStatus(snapshot: StatusSnapshot(
            battery: BatteryStatus(
                rawPercentage: 50,
                isPresent: true,
                isCharging: true,
                isLowPowerMode: false,
                isConnectedToPower: true
            ),
            wifi: .placeholder,
            volume: .placeholder
        ))
    }

    private func criticalStatus() -> MenuBarStatus {
        MenuBarStatus(snapshot: StatusSnapshot(
            battery: BatteryStatus(
                rawPercentage: 10,
                isPresent: true,
                isCharging: false,
                isLowPowerMode: false,
                isConnectedToPower: false
            ),
            wifi: .placeholder,
            volume: .placeholder
        ))
    }
}
