import XCTest
@testable import StatusTrioCore

final class MenuBarInstanceTransferTests: XCTestCase {
    private func makeInstance() -> MenuBarInstance {
        var instance = MenuBarInstance(
            name: "Network",
            layoutMode: .doubleLine,
            top: MenuBarLine(
                elements: [MenuBarElement(content: .metric(.networkUpload))],
                leadingIcon: MenuBarIconSpec(source: .sfSymbol("arrow.up")),
                leadingIconSize: 14,
                leadingIconColor: ColorValue(red: 0.2, green: 0.6, blue: 1),
                color: .fixed(ColorValue(red: 0.9, green: 0.2, blue: 0.2)),
                alignment: .trailing
            ),
            bottom: MenuBarLine(elements: [MenuBarElement(content: .metric(.networkDownload))]),
            lineSpacing: 4,
            innerPadding: 3,
            minimumWidth: 120
        )
        instance.isEnabled = false
        return instance
    }

    private func top(_ instance: MenuBarInstance) -> MenuBarLine? { instance.content.lines?.top }

    func testRoundTripPreservesInstance() throws {
        let original = makeInstance()
        let data = try MenuBarInstanceTransfer.encode(original)
        let decoded = try MenuBarInstanceTransfer.decode(data)

        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.name, original.name)
        XCTAssertEqual(decoded.content.lines?.layoutMode, original.content.lines?.layoutMode)
        XCTAssertEqual(decoded.isEnabled, original.isEnabled)
        XCTAssertEqual(decoded.content.lines?.innerPadding, original.content.lines?.innerPadding)
        XCTAssertEqual(decoded.content.lines?.lineSpacing, 4)
        XCTAssertEqual(decoded.content.lines?.minimumWidth, original.content.lines?.minimumWidth)
        XCTAssertEqual(top(decoded)?.leadingIcon, top(original)?.leadingIcon)
        XCTAssertEqual(top(decoded)?.leadingIconSize, 14)
        XCTAssertEqual(top(decoded)?.leadingIconColor, top(original)?.leadingIconColor)
        XCTAssertEqual(top(decoded)?.color, top(original)?.color)
        XCTAssertEqual(top(decoded)?.alignment, .trailing)
    }

    func testElementColorRoundTrips() throws {
        let instance = MenuBarInstance(name: "Colored", top: MenuBarLine(elements: [
            MenuBarElement(content: .metric(.cpuUsage),
                           color: .fixed(ColorValue(red: 0.2, green: 0.4, blue: 0.9)))
        ]))
        let decoded = try MenuBarInstanceTransfer.decode(
            MenuBarInstanceTransfer.encode(instance)
        )
        XCTAssertEqual(top(decoded)?.elements.first?.color,
                       .fixed(ColorValue(red: 0.2, green: 0.4, blue: 0.9)))
    }

    func testBuiltInMetadataRoundTrips() throws {
        var original = MenuBarInstance(name: "Network")
        original.presetID = MenuBarPreset.network.rawValue
        original.nameOverride = "My network"
        let decoded = try MenuBarInstanceTransfer.decode(
            MenuBarInstanceTransfer.encode(original)
        )
        XCTAssertEqual(decoded.presetID, original.presetID)
        XCTAssertEqual(decoded.nameOverride, original.nameOverride)
        XCTAssertTrue(decoded.isBuiltInPreset)
    }

    func testBatchRoundTripPreservesOrderAndCount() throws {
        let a = MenuBarInstance(name: "CPU", top: MenuBarLine(elements: [MenuBarElement(content: .metric(.cpuUsage))]))
        let b = MenuBarInstance(name: "Memory", top: MenuBarLine(elements: [MenuBarElement(content: .metric(.memoryUsage))]))
        let data = try MenuBarInstanceTransfer.encodeAll([a, b])
        let decoded = try MenuBarInstanceTransfer.decodeAll(data)
        XCTAssertEqual(decoded.map(\.name), ["CPU", "Memory"])
        XCTAssertEqual(decoded.map(\.id), [a.id, b.id])
    }

    func testBatchDecodeAcceptsBareInstanceArray() throws {
        let a = MenuBarInstance(name: "CPU")
        let b = MenuBarInstance(name: "GPU")
        let data = try JSONEncoder().encode([a, b])
        let decoded = try MenuBarInstanceTransfer.decodeAll(data)
        XCTAssertEqual(decoded.map(\.name), ["CPU", "GPU"])
    }

    func testBatchDecodeAcceptsSingleInstanceDocument() throws {
        let original = makeInstance()
        let data = try MenuBarInstanceTransfer.encode(original)
        let decoded = try MenuBarInstanceTransfer.decodeAll(data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded.first?.name, original.name)
    }

    func testDecodesBareInstanceJSON() throws {
        let original = MenuBarInstance(name: "CPU", top: MenuBarLine(elements: [MenuBarElement(content: .text("CPU"))]))
        let data = try JSONEncoder().encode(original)
        let decoded = try MenuBarInstanceTransfer.decode(data)
        XCTAssertEqual(decoded.name, "CPU")
        XCTAssertEqual(top(decoded)?.elements, top(original)?.elements)
    }

    func testRejectsMalformedData() {
        XCTAssertThrowsError(try MenuBarInstanceTransfer.decode(Data("not json".utf8)))
    }

    func testLenientBatchSkipsUnreadableInstances() throws {
        let good = MenuBarInstance(name: "CPU", top: MenuBarLine(elements: [MenuBarElement(content: .metric(.cpuUsage))]))
        let badJSON = """
        {"name":"Broken","layoutMode":"tripleLine"}
        """
        let goodData = String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        let raw = """
        {"format":"\(MenuBarInstancesDocument.formatIdentifier)","version":1,
        "instances":[\(goodData),\(badJSON)]}
        """
        let result = try MenuBarInstanceTransfer.decodeAllLenient(Data(raw.utf8))
        XCTAssertEqual(result.instances.count, 1)
        XCTAssertEqual(result.instances.first?.name, "CPU")
        XCTAssertEqual(result.skipped, 1)
    }

    func testLenientBatchKeepsStrictSingleInstanceForm() throws {
        let original = makeInstance()
        let data = try MenuBarInstanceTransfer.encode(original)
        let result = try MenuBarInstanceTransfer.decodeAllLenient(data)
        XCTAssertEqual(result.instances.count, 1)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(result.instances.first?.name, original.name)
    }

    func testLenientBareArraySkipsUnreadableInstances() throws {
        let good = MenuBarInstance(name: "CPU")
        let goodData = String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        let raw = "[\(goodData),{\"name\":\"Broken\",\"layoutMode\":\"tripleLine\"}]"
        let result = try MenuBarInstanceTransfer.decodeAllLenient(Data(raw.utf8))
        XCTAssertEqual(result.instances.map(\.name), ["CPU"])
        XCTAssertEqual(result.skipped, 1)
    }

    /// Payloads stored before `lineSpacing` existed must keep decoding; the
    /// synthesized decoder would have rejected the missing key and dropped
    /// every stored instance.
    func testStoredPayloadWithoutLineSpacingDecodesToTheTightStack() throws {
        let instance = makeInstance()
        let data = try JSONEncoder().encode(instance)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var root = object
        root.removeValue(forKey: "lineSpacing")
        if var content = root["content"] as? [String: Any],
           var lines = content["lines"] as? [String: Any] {
            lines.removeValue(forKey: "lineSpacing")
            content["lines"] = lines
            root["content"] = content
        }
        let stripped = try JSONSerialization.data(withJSONObject: root)
        let decoded = try JSONDecoder().decode(MenuBarInstance.self, from: stripped)
        XCTAssertEqual(decoded.content.lines?.lineSpacing, 0)
    }

    func testLineSpacingIsClampedByValidation() {
        var instance = MenuBarInstance(name: "Spaced", top: MenuBarLine(), bottom: MenuBarLine())
        if case .lines(var lines) = instance.content {
            lines.lineSpacing = 99
            instance.content = .lines(lines)
        }
        let validated = MenuBarInstancesConfiguration(instances: [instance]).validated()
        XCTAssertEqual(validated.config.instances.first?.content.lines?.lineSpacing, 8)
    }
}
