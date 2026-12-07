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
            innerPadding: 3,
            minimumWidth: 120
        )
        instance.isEnabled = false
        return instance
    }

    func testRoundTripPreservesInstance() throws {
        let original = makeInstance()
        let data = try MenuBarInstanceTransfer.encode(original)
        let decoded = try MenuBarInstanceTransfer.decode(data)

        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.name, original.name)
        XCTAssertEqual(decoded.layoutMode, original.layoutMode)
        XCTAssertEqual(decoded.isEnabled, original.isEnabled)
        XCTAssertEqual(decoded.innerPadding, original.innerPadding)
        XCTAssertEqual(decoded.minimumWidth, original.minimumWidth)
        XCTAssertTrue(decoded.showsNetworkBorder)
        XCTAssertEqual(decoded.top?.leadingIcon, original.top?.leadingIcon)
        XCTAssertEqual(decoded.top?.leadingIconSize, 14)
        XCTAssertEqual(decoded.top?.leadingIconColor, original.top?.leadingIconColor)
        XCTAssertEqual(decoded.top?.color, original.top?.color)
        XCTAssertEqual(decoded.top?.alignment, .trailing)
    }

    func testHiddenNetworkBorderRoundTrips() throws {
        var original = makeInstance()
        original.showsNetworkBorder = false
        let data = try MenuBarInstanceTransfer.encode(original)
        XCTAssertFalse(try MenuBarInstanceTransfer.decode(data).showsNetworkBorder)
    }

    func testElementColorRoundTrips() throws {
        var instance = MenuBarInstance(name: "Colored")
        instance.top = MenuBarLine(elements: [
            MenuBarElement(content: .metric(.cpuUsage),
                           color: .fixed(ColorValue(red: 0.2, green: 0.4, blue: 0.9)))
        ])
        let decoded = try MenuBarInstanceTransfer.decode(
            MenuBarInstanceTransfer.encode(instance)
        )
        XCTAssertEqual(decoded.top?.elements.first?.color,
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
        XCTAssertEqual(decoded.top?.elements, original.top?.elements)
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
}
