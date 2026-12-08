import XCTest
@testable import StatusTrioCore

/// Schema v3: a menu-bar instance now carries either the historical text lines
/// or a ring icon's three-layer fields. These tests pin the migration contract
/// (v2 stays readable), the ring round-trip, and the lossy handling of an
/// unreadable instance so one bad entry cannot erase the whole blob.
final class MenuBarInstanceContentTests: XCTestCase {
    // MARK: - Schema v2 -> .lines

    func testDecodesV2AsLines() throws {
        let json = """
        {
          "schemaVersion": 2,
          "instances": [{
            "id": "11111111-1111-1111-1111-111111111111",
            "name": "CPU",
            "isEnabled": true,
            "layoutMode": "doubleLineLargeTop",
            "top": {
              "elements": [
                {"id": "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA",
                 "content": {"type": "text", "text": "CPU "}},
                {"id": "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB",
                 "content": {"type": "metric", "metric": "cpuUsage"}}
              ],
              "leadingIcon": {"source": {"sfSymbol": {"_0": "cpu"}}, "tint": true},
              "leadingIconSize": 14,
              "leadingIconColor": {"red": 0.1, "green": 0.2, "blue": 0.3, "alpha": 1},
              "color": {"systemDefault": {}},
              "isBold": true,
              "fontSize": 8,
              "fontFamily": "Menlo",
              "usesMonospacedDigits": false,
              "alignment": "trailing"
            },
            "bottom": {
              "elements": [
                {"id": "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC",
                 "content": {"type": "metric", "metric": "cpuTemperature"}}
              ],
              "alignment": "leading"
            },
            "leadingIcon": {"source": {"character": {"_0": "\\u2605"}}, "tint": false},
            "innerPadding": 3,
            "outerMargin": 6,
            "minimumWidth": 120,
            "clickAction": {"panel": {"_0": "summary"}},
            "hoverAction": {"none": {}},
            "rightClick": {"sameAsMainIcon": {}}
          }]
        }
        """

        let config = try JSONDecoder().decode(
            MenuBarInstancesConfiguration.self,
            from: Data(json.utf8)
        )

        XCTAssertEqual(config.schemaVersion, 2)
        let instance = try XCTUnwrap(config.instances.first)
        XCTAssertFalse(instance.content.isRing)
        XCTAssertNil(instance.content.ring)
        let lines = try XCTUnwrap(instance.content.lines)

        XCTAssertEqual(lines.layoutMode, .doubleLineLargeTop)
        XCTAssertEqual(lines.innerPadding, 3)
        XCTAssertEqual(lines.outerMargin, 6)
        XCTAssertEqual(lines.minimumWidth, 120)
        XCTAssertEqual(lines.leadingIcon, MenuBarIconSpec(source: .character("★"), tint: false))

        let expectedTop = MenuBarLine(
            elements: [
                MenuBarElement(
                    id: UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!,
                    content: .text("CPU ")
                ),
                MenuBarElement(
                    id: UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!,
                    content: .metric(.cpuUsage)
                ),
            ],
            leadingIcon: MenuBarIconSpec(source: .sfSymbol("cpu"), tint: true),
            leadingIconSize: 14,
            leadingIconColor: ColorValue(red: 0.1, green: 0.2, blue: 0.3),
            color: .systemDefault,
            isBold: true,
            fontSize: 8,
            fontFamily: "Menlo",
            usesMonospacedDigits: false,
            alignment: .trailing
        )
        XCTAssertEqual(lines.top, expectedTop)

        let expectedBottom = MenuBarLine(
            elements: [
                MenuBarElement(
                    id: UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!,
                    content: .metric(.cpuTemperature)
                )
            ],
            alignment: .leading
        )
        XCTAssertEqual(lines.bottom, expectedBottom)
    }

    func testDecodesV2WithoutLayoutModeAsBefore() throws {
        let json = """
        {"schemaVersion": 2, "instances": [
          {"name": "one", "top": {"elements": [{"content": {"type": "text", "text": "A"}}]}},
          {"name": "two", "bottom": {"elements": [{"content": {"type": "text", "text": "B"}}]}}
        ]}
        """
        let config = try JSONDecoder().decode(
            MenuBarInstancesConfiguration.self,
            from: Data(json.utf8)
        )
        // v1 had no explicit mode: two non-nil lines meant two rows.
        XCTAssertEqual(config.instances[0].content.lines?.layoutMode, .singleLine)
        XCTAssertEqual(config.instances[1].content.lines?.layoutMode, .doubleLine)
    }

    // MARK: - .lines round-trips in the v3 shape

    func testLinesRoundTripsThroughV3() throws {
        let instance = MenuBarInstance(
            name: "CPU",
            layoutMode: .doubleLineLargeBottom,
            top: MenuBarLine(elements: [MenuBarElement(content: .text("CPU "))]),
            bottom: MenuBarLine(elements: [MenuBarElement(content: .metric(.cpuUsage))]),
            leadingIcon: MenuBarIconSpec(source: .emoji("🔥")),
            innerPadding: 2,
            outerMargin: 5,
            minimumWidth: 100
        )
        let config = MenuBarInstancesConfiguration(instances: [instance])
        let data = try JSONEncoder().encode(config)

        // The v3 shape nests the old flat fields under `content.lines` and no
        // longer writes them at the instance level.
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let instances = try XCTUnwrap(object["instances"] as? [[String: Any]])
        let instanceObject = try XCTUnwrap(instances.first)
        XCTAssertNil(instanceObject["layoutMode"])
        XCTAssertNil(instanceObject["top"])
        XCTAssertNil(instanceObject["bottom"])
        XCTAssertNil(instanceObject["innerPadding"])
        let content = try XCTUnwrap(instanceObject["content"] as? [String: Any])
        XCTAssertEqual(content["type"] as? String, "lines")
        let lines = try XCTUnwrap(content["lines"] as? [String: Any])
        XCTAssertEqual(lines["layoutMode"] as? String, "doubleLineLargeBottom")
        XCTAssertEqual(lines["innerPadding"] as? Int, 2)
        XCTAssertEqual(lines["outerMargin"] as? Int, 5)
        XCTAssertEqual(lines["minimumWidth"] as? Int, 100)
        XCTAssertNotNil(lines["top"])
        XCTAssertNotNil(lines["bottom"])
        XCTAssertNotNil(lines["leadingIcon"])

        let decoded = try JSONDecoder().decode(MenuBarInstancesConfiguration.self, from: data)
        XCTAssertEqual(decoded, config)
    }

    // MARK: - Ring payload

    func testRingRoundTrips() throws {
        var fields = IconLayerFields.classic
        fields.outerRingContent = .hardwareMonitor
        fields.hardwareRingConfiguration.primaryMetric = .gpuUsage
        fields.bottomIndicatorSource = .wifi
        fields.batteryCriticalThreshold = 15
        let instance = MenuBarInstance(name: "Ring", content: .ring(fields))
        let config = MenuBarInstancesConfiguration(instances: [instance])

        XCTAssertEqual(config.schemaVersion, 3)
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(MenuBarInstancesConfiguration.self, from: data)

        XCTAssertEqual(decoded.schemaVersion, 3)
        let decodedInstance = try XCTUnwrap(decoded.instances.first)
        XCTAssertEqual(decodedInstance.content, .ring(fields))
        XCTAssertTrue(decodedInstance.content.isRing)
        XCTAssertNotNil(decodedInstance.content.ring)
        XCTAssertNil(decodedInstance.content.lines)
        XCTAssertEqual(decoded.instances.first?.id, instance.id)
    }

    func testRingValidatedClampsThresholds() {
        var fields = IconLayerFields.classic
        fields.batteryCriticalThreshold = -10
        fields.batteryFullThreshold = 140
        let instance = MenuBarInstance(name: "Ring", content: .ring(fields))
        let result = MenuBarInstancesConfiguration(instances: [instance]).validated()

        XCTAssertEqual(result.config.instances[0].content.ring?.batteryCriticalThreshold, 0)
        XCTAssertEqual(result.config.instances[0].content.ring?.batteryFullThreshold, 100)
    }

    /// Deviation from the brief's `testEmptyRingIsDisabled`: none of the three
    /// layers can be switched off by the `IconLayerFields` values. Every
    /// `OuterRingContent` case paints an arc, every `ConnectionCenterSource`
    /// paints the centre, and only `bottomIndicatorSource` has a `.hidden`
    /// case — so a ring always has something to draw and stays enabled even
    /// with its footer hidden. A text instance with no lines is still disabled,
    /// which is the existing `validated()` behaviour.
    func testRingWithHiddenFooterStaysEnabled() {
        var fields = IconLayerFields.classic
        fields.bottomIndicatorSource = .hidden
        let ring = MenuBarInstance(name: "Ring", content: .ring(fields))
        let emptyText = MenuBarInstance(name: "Empty", top: nil, bottom: nil)

        let result = MenuBarInstancesConfiguration(instances: [ring, emptyText]).validated()

        XCTAssertTrue(result.config.instances[0].hasVisibleContent)
        XCTAssertTrue(result.config.instances[0].isEnabled)
        XCTAssertFalse(result.config.instances[1].hasVisibleContent)
        XCTAssertFalse(result.config.instances[1].isEnabled)
    }

    // MARK: - Existing validation behaviour

    func testDuplicateIDsDropped() {
        let id = UUID()
        let first = MenuBarInstance(
            id: id,
            name: "first",
            top: MenuBarLine(elements: [MenuBarElement(content: .metric(.cpuUsage))])
        )
        let second = MenuBarInstance(
            id: id,
            name: "second",
            top: MenuBarLine(elements: [MenuBarElement(content: .metric(.memoryUsage))])
        )

        let result = MenuBarInstancesConfiguration(instances: [first, second]).validated()

        XCTAssertEqual(result.config.instances.map(\.name), ["first"])
        XCTAssertTrue(result.warnings.contains { $0.contains(id.uuidString) })
    }

    // MARK: - Bad data

    func testUnreadableRingInstanceIsDroppedWithoutLosingTheBatch() throws {
        let good = MenuBarInstance(
            name: "good",
            top: MenuBarLine(elements: [MenuBarElement(content: .metric(.cpuUsage))])
        )
        let goodData = try JSONEncoder().encode(good)
        let goodJSON = try XCTUnwrap(String(data: goodData, encoding: .utf8))

        // A complete ring payload with one unknown enum raw value: strict
        // decoding fails, so that instance must be dropped, but the good one
        // must survive.
        var ring = IconLayerFields.classic
        ring.outerRingContent = .airPodsBattery
        var ringObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(ring)) as? [String: Any]
        )
        ringObject["outerRingContent"] = "notAValidRingSource"
        let ringJSON = try JSONSerialization.data(withJSONObject: ringObject)
        let ringText = try XCTUnwrap(String(data: ringJSON, encoding: .utf8))
        let brokenInstance = """
        {"name": "broken", "content": {"type": "ring", "ring": \(ringText)}}
        """

        let blob = """
        {"schemaVersion": 3, "instances": [\(goodJSON), \(brokenInstance)]}
        """
        let config = try JSONDecoder().decode(
            MenuBarInstancesConfiguration.self,
            from: Data(blob.utf8)
        )

        XCTAssertEqual(config.instances.map(\.name), ["good"])
        XCTAssertEqual(config.instances[0].content.lines?.top?.elements.map(\.content), [.metric(.cpuUsage)])
    }
}
