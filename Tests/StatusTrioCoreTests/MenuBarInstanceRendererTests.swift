import AppKit
import XCTest
@testable import StatusTrioCore

final class MenuBarInstanceRendererTests: XCTestCase {
    private let appearance = NSAppearance(named: .aqua)!

    private func input(
        top: MenuBarLine?,
        bottom: MenuBarLine? = nil,
        innerPadding: Double = 0,
        outerMargin: Double = 0,
        readings: [MenuBarMetricID: MenuBarMetricReading] = [:],
        batteryContext: MenuBarBatteryContext = .placeholder
    ) -> MenuBarRenderInput {
        MenuBarRenderInput(
            instance: MenuBarInstance(top: top, bottom: bottom, innerPadding: innerPadding, outerMargin: outerMargin),
            readings: readings,
            batteryContext: batteryContext
        )
    }

    private func batteryContext(
        level: Int,
        charging: Bool = false,
        connected: Bool = false
    ) -> MenuBarBatteryContext {
        MenuBarBatteryContext(
            battery: BatteryStatus(
                rawPercentage: level,
                isPresent: true,
                isCharging: charging,
                isLowPowerMode: false,
                isConnectedToPower: connected
            ),
            isHighPowerMode: false,
            options: .standard
        )
    }

    func testSharedWidthIsMaxPlusInnerPadding() {
        let top = MenuBarLine(segments: [.text("CPU")])
        let bottom = MenuBarLine(segments: [.text("CPU CPU CPU CPU")])
        let result = MenuBarInstanceRenderer.measure(
            input(top: top, bottom: bottom, innerPadding: 6, outerMargin: 4),
            appearance: appearance
        )
        let expected = max(result.lineWidths[0], result.lineWidths[1]) + 12
        XCTAssertEqual(result.totalWidth, expected, accuracy: 0.6)
    }

    func testOuterMarginDoesNotChangeMeasuredWidth() {
        let top = MenuBarLine(segments: [.text("CPU 45%")])
        let without = MenuBarInstanceRenderer.measure(
            input(top: top, innerPadding: 0, outerMargin: 0),
            appearance: appearance
        )
        let with = MenuBarInstanceRenderer.measure(
            input(top: top, innerPadding: 0, outerMargin: 24),
            appearance: appearance
        )
        XCTAssertEqual(with.totalWidth, without.totalWidth, accuracy: 0.1)
    }

    func testPerLineLeadingIconReservesOneSharedColumn() {
        let top = MenuBarLine(
            elements: [MenuBarElement(content: .text("13 KB/s"))],
            leadingIcon: MenuBarIconSpec(source: .sfSymbol("arrow.up"))
        )
        let bottom = MenuBarLine(
            elements: [MenuBarElement(content: .text("1.6 MB/s"))],
            leadingIcon: MenuBarIconSpec(source: .sfSymbol("arrow.down"))
        )
        let result = MenuBarInstanceRenderer.measure(
            input(top: top, bottom: bottom, innerPadding: 0),
            appearance: appearance
        )
        let expected = max(result.lineWidths[0], result.lineWidths[1]) + 16 + 3
        XCTAssertEqual(result.totalWidth, expected, accuracy: 0.6)
    }

    func testLongerTextWider() {
        let short = MenuBarInstanceRenderer.measure(input(top: MenuBarLine(segments: [.text("CPU")])), appearance: appearance)
        let long = MenuBarInstanceRenderer.measure(input(top: MenuBarLine(segments: [.text("CPU CPU CPU")])), appearance: appearance)
        XCTAssertGreaterThan(long.lineWidths[0], short.lineWidths[0])
    }

    func testEmptyExternalMetricCollapsesItsLine() {
        let line = MenuBarLine(segments: [.metric(.diskExternalTotal)])
        let result = MenuBarInstanceRenderer.measure(
            input(
                top: line,
                readings: [.diskExternalTotal: MenuBarMetricReading(
                    text: "",
                    value: nil,
                    availability: .temporarilyUnavailable
                )]
            ),
            appearance: appearance
        )
        XCTAssertEqual(result.lineWidths[0], 0, accuracy: 0.001)
        XCTAssertEqual(result.lineHeights[0], 0, accuracy: 0.001)
        XCTAssertEqual(result.totalWidth, 0, accuracy: 0.001)
    }

    private func hasVisiblePixels(_ image: NSImage?) -> Bool {
        guard let image,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return false }
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.01 {
                return true
            }
        }
        return false
    }

    private func inkBrightness(_ image: NSImage?) -> CGFloat? {
        guard let image,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        var total: CGFloat = 0
        var count = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      color.alphaComponent > 0.01 else { continue }
                total += (color.redComponent + color.greenComponent + color.blueComponent) / 3
                count += 1
            }
        }
        return count > 0 ? total / CGFloat(count) : nil
    }

    func testDefaultInkResolvesForDarkAndLightAppearances() throws {
        for (name, expectLightInk) in [
            (NSAppearance.Name.aqua, false),
            (NSAppearance.Name.darkAqua, true),
        ] {
            let appearance = try XCTUnwrap(NSAppearance(named: name))
            let layers = MenuBarInstanceRenderer.renderLayers(
                input(top: MenuBarLine(segments: [.text("CPU")])),
                appearance: appearance,
                scale: 2
            )
            let brightness = try XCTUnwrap(inkBrightness(layers.system))
            if expectLightInk {
                XCTAssertGreaterThan(brightness, 0.5,
                                     "dark menu bar ink must stay visible when drawn into a layer")
            } else {
                XCTAssertLessThan(brightness, 0.5,
                                  "light menu bar ink must stay visible when drawn into a layer")
            }
        }
    }

    func testDefaultInkBecomesTemplateLayer() {
        let layers = MenuBarInstanceRenderer.renderLayers(
            input(top: MenuBarLine(segments: [.text("CPU")])),
            appearance: appearance,
            scale: 2
        )
        XCTAssertTrue(hasVisiblePixels(layers.system))
        XCTAssertTrue(layers.system?.isTemplate == true)
        XCTAssertNil(layers.custom)
    }

    func testExplicitColourBecomesChromaticLayerOnly() {
        let line = MenuBarLine(elements: [
            MenuBarElement(content: .text("CPU"), color: .fixed(ColorValue(red: 1, green: 0, blue: 0))),
        ])
        let layers = MenuBarInstanceRenderer.renderLayers(
            input(top: line),
            appearance: appearance,
            scale: 2
        )
        XCTAssertNil(layers.system)
        XCTAssertTrue(hasVisiblePixels(layers.custom))
        XCTAssertTrue(layers.custom?.isTemplate == false)
    }

    func testMixedInkSplitsIntoTemplateAndChromaticLayers() {
        let line = MenuBarLine(elements: [
            MenuBarElement(content: .text("CPU")),
            MenuBarElement(content: .text("45%"), color: .fixed(ColorValue(red: 1, green: 0, blue: 0))),
        ])
        let layers = MenuBarInstanceRenderer.renderLayers(
            input(top: line),
            appearance: appearance,
            scale: 2
        )
        XCTAssertTrue(hasVisiblePixels(layers.system))
        XCTAssertTrue(hasVisiblePixels(layers.custom))
    }

    func testLeadingEmojiKeepsItsOwnColorsOutsideTheTemplate() {
        let line = MenuBarLine(elements: [], leadingIcon: MenuBarIconSpec(source: .emoji("🍎")))
        let layers = MenuBarInstanceRenderer.renderLayers(input(top: line), appearance: appearance, scale: 2)
        XCTAssertNil(layers.system)
        XCTAssertTrue(hasVisiblePixels(layers.custom))
    }

    func testInheritedBatteryDischargingStaysTemplateInk() {
        // 跟随数据源 on a normally discharging battery must match the ring's
        // system label ink, so it stays in the template layer.
        let line = MenuBarLine(elements: [
            MenuBarElement(content: .metric(.batteryLevel), color: .inheritSource),
        ])
        let layers = MenuBarInstanceRenderer.renderLayers(
            input(
                top: line,
                readings: [.batteryLevel: MenuBarMetricReading(text: "80%", value: 80, availability: .measured)],
                batteryContext: batteryContext(level: 80)
            ),
            appearance: appearance,
            scale: 2
        )
        XCTAssertTrue(hasVisiblePixels(layers.system))
        XCTAssertNil(layers.custom)
    }

    func testInheritedBatteryChargingUsesChromaticLayer() {
        let line = MenuBarLine(elements: [
            MenuBarElement(content: .metric(.batteryLevel), color: .inheritSource),
        ])
        let layers = MenuBarInstanceRenderer.renderLayers(
            input(
                top: line,
                readings: [.batteryLevel: MenuBarMetricReading(text: "50%", value: 50, availability: .measured)],
                batteryContext: batteryContext(level: 50, charging: true, connected: true)
            ),
            appearance: appearance,
            scale: 2
        )
        XCTAssertNil(layers.system)
        XCTAssertTrue(hasVisiblePixels(layers.custom))
    }

    func testInheritedBatteryCriticalUsesChromaticLayer() {
        let line = MenuBarLine(elements: [
            MenuBarElement(content: .metric(.batteryLevel), color: .inheritSource),
        ])
        let layers = MenuBarInstanceRenderer.renderLayers(
            input(
                top: line,
                readings: [.batteryLevel: MenuBarMetricReading(text: "10%", value: 10, availability: .measured)],
                batteryContext: batteryContext(level: 10)
            ),
            appearance: appearance,
            scale: 2
        )
        XCTAssertNil(layers.system)
        XCTAssertTrue(hasVisiblePixels(layers.custom))
    }

    func testSegmentConcatenation() {
        let segmented = MenuBarInstanceRenderer.measure(
            input(
                top: MenuBarLine(segments: [.text("CPU "), .metric(.cpuUsage)]),
                readings: [.cpuUsage: MenuBarMetricReading(text: "45%", value: 45, availability: .measured)]
            ),
            appearance: appearance
        )
        let combined = MenuBarInstanceRenderer.measure(
            input(top: MenuBarLine(segments: [.text("CPU 45%")])),
            appearance: appearance
        )
        XCTAssertEqual(segmented.lineWidths[0], combined.lineWidths[0], accuracy: 1.0)
    }

    func testMonospacedReducesJitter() {
        let nine = MenuBarInstanceRenderer.measure(input(top: MenuBarLine(segments: [.text("9%")])), appearance: appearance)
        let ten = MenuBarInstanceRenderer.measure(input(top: MenuBarLine(segments: [.text("10%")])), appearance: appearance)
        let digit = MenuBarInstanceRenderer.measure(input(top: MenuBarLine(segments: [.text("9")])), appearance: appearance)
        XCTAssertLessThanOrEqual(abs(ten.lineWidths[0] - nine.lineWidths[0]), digit.lineWidths[0] + 0.5)
    }

    func testSingleLineHeightCentered() {
        let result = MenuBarInstanceRenderer.measure(
            input(top: MenuBarLine(segments: [.text("CPU")])),
            appearance: appearance
        )
        XCTAssertEqual(result.lineHeights[1], 0)
        XCTAssertEqual(result.totalHeight, result.lineHeights[0], accuracy: 0.001)
    }

    func testTabularPowerReadingsUseEqualWidthsAcrossDigits() {
        for family: String? in [nil, "rounded", "serif", "Arial", "Georgia"] {
            let top = MenuBarLine(elements: [MenuBarElement(content: .metric(.inputPower))],
                                  fontSize: 9, fontFamily: family)
            let bottom = MenuBarLine(elements: [MenuBarElement(content: .metric(.systemPower))],
                                     fontSize: 9, fontFamily: family)
            for (a, b) in [("23.6 W", "23.3 W"), ("11.1 W", "88.8 W")] {
                let power = input(top: top, bottom: bottom, readings: [
                    .inputPower: MenuBarMetricReading(text: a, value: nil, availability: .measured),
                    .systemPower: MenuBarMetricReading(text: b, value: nil, availability: .measured),
                ])
                let widths = MenuBarInstanceRenderer.measure(power, appearance: appearance).lineWidths
                XCTAssertEqual(widths[0], widths[1], accuracy: 0.001, family ?? "system")
            }
        }
    }

    func testEveryInstalledFontFamilyAlignsDigitsWhenEnabled() {
        for family in MenuBarFontCatalog.installedFamilies {
            for bold in [false, true] {
                let face = MenuBarFontCatalog.face(
                    family: family, size: 9, bold: bold, monospacedDigits: true
                )
                let widths = (0...9).map {
                    face.attributed("\($0)\($0).\($0) W").size().width
                }
                XCTAssertEqual(
                    widths.min()!, widths.max()!, accuracy: 0.001, "\(family) bold=\(bold)"
                )
            }
        }
    }

    func testKokonorFallbackStillAlignsDigits() throws {
        guard let kokonor = NSFont(name: "Kokonor", size: 9) else {
            throw XCTSkip("Kokonor is not installed")
        }
        let face = MenuBarFontCatalog.face(
            family: "Kokonor", size: 9, bold: false, monospacedDigits: true
        )
        XCTAssertEqual(face.font.familyName, kokonor.familyName)

        for bold in [false, true] {
            let face = MenuBarFontCatalog.face(
                family: "Kokonor", size: 9, bold: bold, monospacedDigits: true
            )
            let widths = (0...9).map {
                face.attributed("\($0)\($0).\($0) W").size().width
            }
            XCTAssertEqual(widths.min()!, widths.max()!, accuracy: 0.001, "bold=\(bold)")
        }
    }

    func testTabularDigitsPreserveLabelsUnitsAndKeycapEmoji() throws {
        let georgia = try XCTUnwrap(NSFont(name: "Georgia", size: 9))
        func width(_ text: String, monospaced: Bool) -> Double {
            let line = MenuBarLine(
                elements: [MenuBarElement(content: .text(text))],
                fontSize: 9, fontFamily: "Georgia", usesMonospacedDigits: monospaced
            )
            return MenuBarInstanceRenderer.measure(input(top: line), appearance: appearance).lineWidths[0]
        }
        let label = "Power · W"
        XCTAssertEqual(width(label, monospaced: true), width(label, monospaced: false), accuracy: 0.001)
        let keycap = "1️⃣"
        XCTAssertEqual(
            width("\(keycap) 11.1 W", monospaced: true),
            width("\(keycap) 88.8 W", monospaced: true),
            accuracy: 0.001
        )
        XCTAssertEqual(width("🍎11.1 W", monospaced: true), width("🍎88.8 W", monospaced: true), accuracy: 0.001)
        let face = MenuBarFontCatalog.face(family: "Georgia", size: 9, bold: false, monospacedDigits: true)
        let digit = face.attributed("1").attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertEqual(digit?.familyName, georgia.familyName)
        let attributed = face.attributed("\(keycap) 11.1 W")
        let keycapRange = ("\(keycap) 11.1 W" as NSString).range(of: keycap)
        for location in keycapRange.location..<(keycapRange.location + keycapRange.length) {
            let keycapFont = attributed.attribute(.font, at: location, effectiveRange: nil) as? NSFont
            XCTAssertTrue(keycapFont === face.font)
        }
        for text in ["11.1 W", "88.8 W"] {
            let natural = (text as NSString).size(withAttributes: [.font: georgia]).width
            XCTAssertEqual(width(text, monospaced: false), natural, accuracy: 0.001)
        }
    }

    // MARK: - Line spacing

    private func spacedInstance(_ spacing: Double, layoutMode: MenuBarLayoutMode = .doubleLine) -> MenuBarInstance {
        MenuBarInstance(
            layoutMode: layoutMode,
            top: MenuBarLine(segments: [.text("CPU")]),
            bottom: MenuBarLine(segments: [.text("45%")]),
            lineSpacing: spacing
        )
    }

    func testLineSpacingOpensTheGapBetweenRows() {
        let tight = MenuBarInstanceRenderer.measure(
            MenuBarRenderInput(instance: spacedInstance(0), readings: [:]),
            appearance: appearance
        )
        let spaced = MenuBarInstanceRenderer.measure(
            MenuBarRenderInput(instance: spacedInstance(6), readings: [:]),
            appearance: appearance
        )
        XCTAssertEqual(spaced.totalHeight - tight.totalHeight, 6, accuracy: 0.001)
        // Row heights themselves are untouched; only the gap grows.
        XCTAssertEqual(spaced.lineHeights, tight.lineHeights)
    }

    func testSingleLineIgnoresLineSpacing() {
        var instance = spacedInstance(8, layoutMode: .singleLine)
        XCTAssertNotNil(instance.content.lines)
        let tight = MenuBarInstanceRenderer.measure(
            MenuBarRenderInput(instance: instance, readings: [:]),
            appearance: appearance
        )
        if case .lines(var lines) = instance.content {
            lines.lineSpacing = 0
            instance.content = .lines(lines)
        }
        let zero = MenuBarInstanceRenderer.measure(
            MenuBarRenderInput(instance: instance, readings: [:]),
            appearance: appearance
        )
        XCTAssertEqual(tight.totalHeight, zero.totalHeight, accuracy: 0.001)
    }

    func testNegativeSpacingMovesIdenticalPowerRowsCloserWithoutResizingInk() throws {
        let line = MenuBarLine(elements: [MenuBarElement(content: .text("23.6 W"))], fontSize: 9)
        for scale: CGFloat in [1, 2] {
            func raster(spacing: Double, bottom: MenuBarLine) throws -> NSBitmapImageRep {
                let instance = MenuBarInstance(top: line, bottom: bottom, lineSpacing: spacing)
                let image = try XCTUnwrap(MenuBarInstanceRenderer.render(
                    MenuBarRenderInput(instance: instance, readings: [:]), appearance: appearance, scale: scale
                ))
                return NSBitmapImageRep(cgImage: try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
            }
            let single = try raster(spacing: -2, bottom: MenuBarLine())
            let compact = try raster(spacing: -2, bottom: line)
            let standard = try raster(spacing: 0, bottom: line)
            let pitch = single.pixelsHigh - Int(2 * scale)
            XCTAssertEqual(standard.pixelsHigh, 2 * single.pixelsHigh)
            XCTAssertEqual(compact.pixelsHigh, single.pixelsHigh + pitch)
            XCTAssertEqual(compact.pixelsWide, single.pixelsWide)
            func ink(_ image: NSBitmapImageRep) -> [Int: CGFloat] {
                var pixels: [Int: CGFloat] = [:]
                for y in 0..<image.pixelsHigh {
                    for x in 0..<image.pixelsWide {
                        guard let alpha = image.colorAt(x: x, y: y)?.alphaComponent, alpha > 0 else { continue }
                        pixels[y * image.pixelsWide + x] = alpha
                    }
                }
                return pixels
            }
            let first = ink(single)
            XCTAssertFalse(first.isEmpty)
            var expected = first
            for (offset, alpha) in first {
                expected[offset + pitch * single.pixelsWide] = alpha
            }
            XCTAssertTrue(ink(compact) == expected, "Both rows must match the single-line raster at \(scale)x")
        }
    }

    func testRenderedRasterCoversWholeDevicePixels() {
        let renderInput = input(top: MenuBarLine(segments: [.text("CPU 45%")]))
        let measurement = MenuBarInstanceRenderer.measure(renderInput, appearance: appearance, scale: 2)
        let image = MenuBarInstanceRenderer.render(renderInput, appearance: appearance, scale: 2)
        let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        XCTAssertEqual(Double(cgImage?.width ?? 0), measurement.totalWidth * 2, accuracy: 0.001)
        XCTAssertEqual(Double(cgImage?.height ?? 0), measurement.totalHeight * 2, accuracy: 0.001)
        // The nominal point size stays the measured item size, so the layer
        // presenting this bitmap maps it 1:1 instead of resampling it.
        XCTAssertEqual(Double(image?.size.width ?? 0), measurement.totalWidth, accuracy: 0.001)
        XCTAssertEqual(Double(image?.size.height ?? 0), measurement.totalHeight, accuracy: 0.001)
    }

    /// The system ink used to resolve to `labelColor`, whose 0.847 alpha made
    /// every menu-bar glyph 15% translucent against the system's own items.
    func testDefaultInkIsFullyOpaque() throws {
        let layers = MenuBarInstanceRenderer.renderLayers(
            input(top: MenuBarLine(segments: [.text("CPU")])),
            appearance: appearance,
            scale: 2
        )
        let image = try XCTUnwrap(layers.system)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rep = try XCTUnwrap(NSBitmapImageRep(cgImage: cgImage))
        var peakAlpha: CGFloat = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                peakAlpha = max(peakAlpha, rep.colorAt(x: x, y: y)?.alphaComponent ?? 0)
            }
        }
        XCTAssertEqual(peakAlpha, 1, accuracy: 0.01)
    }

    func testMinimumWidthWidensMeasurement() {
        var instance = MenuBarInstance(top: MenuBarLine(segments: [.text("CPU")]))
        if case .lines(var lines) = instance.content {
            lines.minimumWidth = 220
            instance.content = .lines(lines)
        }
        let measurement = MenuBarInstanceRenderer.measure(
            MenuBarRenderInput(instance: instance, readings: [:]),
            appearance: appearance
        )
        XCTAssertGreaterThanOrEqual(measurement.totalWidth, 220)
    }

    func testMinimumWidthIsALowerBoundNotAClip() {
        var instance = MenuBarInstance(
            top: MenuBarLine(segments: [.text(String(repeating: "8", count: 80))])
        )
        if case .lines(var lines) = instance.content {
            lines.minimumWidth = 220
            instance.content = .lines(lines)
        }
        let measurement = MenuBarInstanceRenderer.measure(
            MenuBarRenderInput(instance: instance, readings: [:]),
            appearance: appearance
        )
        XCTAssertGreaterThan(measurement.totalWidth, 220)
        // The item width is rounded up to the next whole device pixel so the
        // raster maps 1:1 onto the display; the natural width is still the
        // lower bound it grows from.
        XCTAssertGreaterThanOrEqual(measurement.totalWidth, measurement.contentWidth)
        XCTAssertLessThan(measurement.totalWidth - measurement.contentWidth, 0.5)
    }

    func testLeadingIconSizeGrowsTheRow() {
        let line = MenuBarLine(
            elements: [MenuBarElement(content: .text("13 KB/s"))],
            leadingIcon: MenuBarIconSpec(source: .sfSymbol("arrow.up")),
            leadingIconSize: 16
        )
        let measurement = MenuBarInstanceRenderer.measure(
            input(top: line),
            appearance: appearance
        )
        XCTAssertEqual(measurement.lineHeights[0], 16, accuracy: 0.001)
        XCTAssertEqual(measurement.totalWidth, measurement.lineWidths[0] + 16 + 3, accuracy: 0.6)
    }

    func testLargeTopLayoutMakesTopRowTaller() {
        let instance = MenuBarInstance(
            layoutMode: .doubleLineLargeTop,
            top: MenuBarLine(segments: [.text("CPU")]),
            bottom: MenuBarLine(segments: [.metric(.cpuUsage)])
        )
        let result = MenuBarInstanceRenderer.measure(
            MenuBarRenderInput(instance: instance, readings: [.cpuUsage: MenuBarMetricReading(text: "45%", value: 45, availability: .measured)]),
            appearance: appearance
        )
        XCTAssertGreaterThan(result.lineHeights[0], result.lineHeights[1])
    }

    func testLargeBottomLayoutMakesBottomRowTaller() {
        let instance = MenuBarInstance(
            layoutMode: .doubleLineLargeBottom,
            top: MenuBarLine(segments: [.text("CPU")]),
            bottom: MenuBarLine(segments: [.metric(.cpuUsage)])
        )
        let result = MenuBarInstanceRenderer.measure(
            MenuBarRenderInput(instance: instance, readings: [.cpuUsage: MenuBarMetricReading(text: "45%", value: 45, availability: .measured)]),
            appearance: appearance
        )
        XCTAssertGreaterThan(result.lineHeights[1], result.lineHeights[0])
    }

    func testRowFontChangesMeasuredWidth() {
        let text = MenuBarElement(content: .text("CPU"))
        let system = MenuBarLine(elements: [text], fontSize: 12)
        let monospaced = MenuBarLine(elements: [text], fontSize: 12, fontFamily: "monospaced")
        let systemWidth = MenuBarInstanceRenderer.measure(
            input(top: system), appearance: appearance
        ).lineWidths[0]
        let monoWidth = MenuBarInstanceRenderer.measure(
            input(top: monospaced), appearance: appearance
        ).lineWidths[0]
        XCTAssertNotEqual(systemWidth, monoWidth, accuracy: 0.001)
    }

    func testElementFontWinsOverRowFont() {
        let line = MenuBarLine(
            elements: [MenuBarElement(
                content: .metric(.diskCombinedUsagePercent),
                fontFamily: "monospaced"
            )],
            fontSize: 12,
            fontFamily: "serif"
        )
        let reading = MenuBarMetricReading(text: "45%", value: 45, availability: .measured)
        let input = MenuBarRenderInput(
            instance: MenuBarInstance(top: line),
            readings: [.diskCombinedUsagePercent: reading]
        )
        let measured = MenuBarInstanceRenderer.measure(input, appearance: appearance)
        let font = MenuBarFontCatalog.font(
            family: "monospaced", size: 12, bold: false, monospacedDigits: true
        )
        let expected = ("45%" as NSString).size(withAttributes: [.font: font]).width
        XCTAssertEqual(measured.lineWidths[0], expected, accuracy: 0.01)
    }

    func testElementFontSizeWinsOverRowFontSize() {
        let reading = MenuBarMetricReading(text: "45%", value: 45, availability: .measured)
        let input = MenuBarRenderInput(
            instance: MenuBarInstance(top: MenuBarLine(
                elements: [MenuBarElement(content: .metric(.diskCombinedUsagePercent), fontSize: 14)],
                fontSize: 9
            )),
            readings: [.diskCombinedUsagePercent: reading]
        )
        let measured = MenuBarInstanceRenderer.measure(input, appearance: appearance)
        let font = MenuBarFontCatalog.font(
            family: nil, size: 14, bold: false, monospacedDigits: true
        )
        let expected = ("45%" as NSString).size(withAttributes: [.font: font]).width
        XCTAssertEqual(measured.lineWidths[0], expected, accuracy: 0.01)
    }

    func testElementBoldWinsOverRowAndClearsBackToRow() throws {
        let line = MenuBarLine(
            elements: [
                MenuBarElement(content: .text("CPU"), isBold: true),
                MenuBarElement(content: .text("CPU")),
            ],
            isBold: false,
            fontSize: 12
        )
        let measured = MenuBarInstanceRenderer.measure(input(top: line), appearance: appearance)
        let boldFont = MenuBarFontCatalog.font(family: nil, size: 12, bold: true, monospacedDigits: true)
        let regularFont = MenuBarFontCatalog.font(family: nil, size: 12, bold: false, monospacedDigits: true)
        let expected = ("CPU" as NSString).size(withAttributes: [.font: boldFont]).width
            + ("CPU" as NSString).size(withAttributes: [.font: regularFont]).width
        XCTAssertEqual(measured.lineWidths[0], expected, accuracy: 0.01)

        let cleared = try JSONDecoder().decode(
            MenuBarElement.self,
            from: JSONEncoder().encode(MenuBarElement(content: .text("CPU"), isBold: false, usesMonospacedDigits: false))
        )
        XCTAssertEqual(cleared.isBold, false)
        XCTAssertEqual(cleared.usesMonospacedDigits, false)
    }

    func testElementStyleFieldsRoundTripThroughJSON() throws {
        let element = MenuBarElement(
            content: .text("CPU"),
            fontSize: 13,
            isBold: true,
            usesMonospacedDigits: false
        )
        let decoded = try JSONDecoder().decode(
            MenuBarElement.self,
            from: JSONEncoder().encode(element)
        )
        XCTAssertEqual(decoded.fontSize, 13)
        XCTAssertEqual(decoded.isBold, true)
        XCTAssertEqual(decoded.usesMonospacedDigits, false)
    }

    func testElementFontSizeClampsToTheRowRange() {
        XCTAssertEqual(MenuBarElement(content: .text("x"), fontSize: 99).fontSize, 18)
        XCTAssertEqual(MenuBarElement(content: .text("x"), fontSize: 1).fontSize, 8)
    }

    func testFontFamiliesRoundTripThroughJSON() throws {
        let line = MenuBarLine(
            elements: [MenuBarElement(content: .text("CPU"), fontFamily: "serif")],
            fontFamily: "monospaced"
        )
        let data = try JSONEncoder().encode(line)
        let decoded = try JSONDecoder().decode(MenuBarLine.self, from: data)
        XCTAssertEqual(decoded.fontFamily, "monospaced")
        XCTAssertEqual(decoded.elements.first?.fontFamily, "serif")
    }

    func testCharacterIconMeasures() {
        let line = MenuBarLine(
            elements: [MenuBarElement(content: .icon(MenuBarIconSpec(source: .character("A"))))]
        )
        let result = MenuBarInstanceRenderer.measure(
            input(top: line),
            appearance: appearance
        )
        XCTAssertGreaterThan(result.totalWidth, 0)
        XCTAssertGreaterThan(result.lineHeights[0], 0)
    }

    func testMetricShowsDashWhenMissing() {
        let result = MenuBarInstanceRenderer.measure(
            input(top: MenuBarLine(segments: [.metric(.gpuUsage)])),
            appearance: appearance
        )
        XCTAssertGreaterThan(result.lineWidths[0], 0)
    }

    func testRenderProducesImageAtMeasuredSize() {
        let renderInput = input(top: MenuBarLine(segments: [.text("CPU "), .metric(.cpuUsage)]),
                                readings: [.cpuUsage: MenuBarMetricReading(text: "45%", value: 45, availability: .measured)])
        let measurement = MenuBarInstanceRenderer.measure(renderInput, appearance: appearance)
        let image = MenuBarInstanceRenderer.render(renderInput, appearance: appearance, scale: 2)
        XCTAssertNotNil(image)
        XCTAssertEqual(Double(image?.size.width ?? 0), measurement.totalWidth, accuracy: 1.0)
        XCTAssertEqual(Double(image?.size.height ?? 0), measurement.totalHeight, accuracy: 1.0)
    }

    func testDarkAppearanceDoesNotCrash() {
        let dark = NSAppearance(named: .darkAqua)!
        let renderInput = input(top: MenuBarLine(segments: [.text("CPU")]), bottom: MenuBarLine(segments: [.metric(.cpuUsage)]))
        XCTAssertNotNil(MenuBarInstanceRenderer.render(renderInput, appearance: dark, scale: 2))
    }
}
