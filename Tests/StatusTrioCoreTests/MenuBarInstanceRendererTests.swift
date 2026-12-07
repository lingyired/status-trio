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
        readings: [MenuBarMetricID: MenuBarMetricReading] = [:]
    ) -> MenuBarRenderInput {
        MenuBarRenderInput(
            instance: MenuBarInstance(top: top, bottom: bottom, innerPadding: innerPadding, outerMargin: outerMargin),
            readings: readings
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

    func testMinimumWidthWidensMeasurement() {
        var instance = MenuBarInstance(top: MenuBarLine(segments: [.text("CPU")]))
        instance.minimumWidth = 220
        let measurement = MenuBarInstanceRenderer.measure(
            MenuBarRenderInput(instance: instance, readings: [:]),
            appearance: appearance
        )
        XCTAssertGreaterThanOrEqual(measurement.totalWidth, 220)
    }

    func testFixedWidthDoesNotGrowWithContent() {
        var instance = MenuBarInstance(
            top: MenuBarLine(segments: [.text("1234567890123456789012345678901234567890")])
        )
        instance.minimumWidth = 220
        let measurement = MenuBarInstanceRenderer.measure(
            MenuBarRenderInput(instance: instance, readings: [:]),
            appearance: appearance
        )
        XCTAssertEqual(measurement.totalWidth, 220, accuracy: 0.001)
    }

    func testNetworkBadgeKeepsArrowTightAndExpandsPastConfiguredWidth() throws {
        let top = MenuBarLine(
            elements: [MenuBarElement(content: .metric(.networkUpload))],
            leadingIcon: MenuBarIconSpec(source: .character("↑")), leadingIconSize: 8,
            alignment: .trailing
        )
        let bottom = MenuBarLine(
            elements: [MenuBarElement(content: .metric(.networkDownload))],
            leadingIcon: MenuBarIconSpec(source: .character("↓")), leadingIconSize: 8,
            alignment: .trailing
        )
        let instance = MenuBarInstance(top: top, bottom: bottom, innerPadding: 3, minimumWidth: 50)
        var input = MenuBarRenderInput(instance: instance, readings: [
            .networkUpload: MenuBarMetricReading(text: "12 B/s", value: 12, availability: .measured),
            .networkDownload: MenuBarMetricReading(text: "8 B/s", value: 8, availability: .measured),
        ])
        XCTAssertEqual(MenuBarInstanceRenderer.measure(input, appearance: appearance).totalWidth, 50)

        input.readings[.networkDownload] = MenuBarMetricReading(
            text: "99.9 MB/s", value: 99_900_000, availability: .measured
        )
        let measurement = MenuBarInstanceRenderer.measure(input, appearance: appearance)
        let style = MenuBarInstanceRenderer.style(for: bottom, twoLine: true)
        let numberWidth = ("99.9 MB/s" as NSString).size(withAttributes: [.font: style.font]).width
        XCTAssertEqual(measurement.lineWidths[1], numberWidth + 9, accuracy: 0.01)
        XCTAssertEqual(measurement.totalWidth, ceil(numberWidth + 9 + 6))
        XCTAssertGreaterThan(measurement.totalWidth, 50)

        let layers = MenuBarInstanceRenderer.renderLayers(input, appearance: appearance, scale: 2)
        let image = try XCTUnwrap(layers.system)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        XCTAssertGreaterThan(bitmap.colorAt(x: 0, y: bitmap.pixelsHigh / 2)?.alphaComponent ?? 0, 0.1)
        XCTAssertGreaterThan(bitmap.colorAt(x: bitmap.pixelsWide - 1, y: bitmap.pixelsHigh / 2)?.alphaComponent ?? 0, 0.1)

        input.instance.showsNetworkBorder = false
        XCTAssertEqual(MenuBarInstanceRenderer.measure(input, appearance: appearance), measurement)
        let borderless = MenuBarInstanceRenderer.renderLayers(input, appearance: appearance, scale: 2)
        let borderlessImage = try XCTUnwrap(borderless.system)
        let borderlessBitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(borderlessImage.tiffRepresentation)))
        XCTAssertEqual(borderlessBitmap.colorAt(x: 0, y: borderlessBitmap.pixelsHigh / 2)?.alphaComponent ?? 0, 0)
        XCTAssertTrue(hasVisiblePixels(borderlessImage))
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
