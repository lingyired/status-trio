import Combine
import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class CustomCenterIconTests: XCTestCase {
    private func configuration(
        source: ConnectionCenterSource = .customIcon,
        icon: MenuBarIconSpec?
    ) -> IconPresentationConfiguration {
        IconPresentationConfiguration(
            battery: .standard,
            connection: ConnectionIconOptions(
                centerSource: source,
                centerCustomIcon: icon
            ),
            volume: .standard,
            bluetooth: .standard
        )
    }

    private func scene(_ configuration: IconPresentationConfiguration) -> IconSceneState {
        IconPresentationMapper.scene(
            inputs: IconPresentationInputs(
                snapshot: PresentationFixtures.snapshot(rssi: -55, scalar: 0.5),
                audioIcon: nil
            ),
            configuration: configuration
        )
    }

    func testPickedSymbolUsesTheSharedCentreScale() {
        let scene = scene(configuration(icon: MenuBarIconSpec(source: .sfSymbol("leaf.fill"))))
        guard case let .symbol(symbol)? = scene.center,
              case let .symbol(name, _, _) = symbol.source else {
            return XCTFail("expected an SF Symbol centre, got \(String(describing: scene.center))")
        }
        XCTAssertEqual(name, "leaf.fill")
        XCTAssertEqual(symbol.color, .primary)
        XCTAssertEqual(symbol.scale, 1.0)
    }

    func testPickedCharacterKeepsItsFaceAndWeight() {
        let scene = scene(configuration(icon: MenuBarIconSpec(
            source: .character("A"),
            fontFamily: "rounded",
            isBold: true
        )))
        guard case let .text(text)? = scene.center else {
            return XCTFail("expected a text centre, got \(String(describing: scene.center))")
        }
        XCTAssertEqual(text.text, "A")
        XCTAssertEqual(text.fontFamily, "rounded")
        XCTAssertEqual(text.isBold, true)
    }

    func testEmptyOrAssetIconDrawsThePlusPlaceholder() {
        for icon in [nil, MenuBarIconSpec(source: .asset("Logo"))] {
            let scene = scene(configuration(icon: icon))
            guard case let .symbol(symbol)? = scene.center,
                  case let .symbol(name, _, _) = symbol.source else {
                return XCTFail("expected a plus placeholder, got \(String(describing: scene.center))")
            }
            XCTAssertEqual(name, "plus")
        }
    }

    func testStorePersistsAndReloadsThePickedIcon() throws {
        let suite = "CustomCenterIconTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }

        let store = SettingsStore(defaults: defaults)
        store.connectionCenterSource = .customIcon
        store.connectionCenterCustomIcon = MenuBarIconSpec(
            source: .character("自"),
            fontFamily: "serif",
            isBold: true
        )

        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.connectionCenterSource, .customIcon)
        XCTAssertEqual(
            reloaded.connectionCenterCustomIcon,
            MenuBarIconSpec(source: .character("自"), fontFamily: "serif", isBold: true)
        )

        reloaded.connectionCenterCustomIcon = nil
        XCTAssertNil(defaults.object(forKey: SettingsStore.connectionCenterCustomIconDefaultsKey))
        XCTAssertNil(SettingsStore(defaults: defaults).connectionCenterCustomIcon)
    }

    /// The menu bar and Dock render from `iconPresentationPublisher`, not from
    /// `iconRuntimePresentationOptions` read at render time. The published
    /// snapshot must carry the glyph or the live icon stays on the plus.
    func testLivePresentationSnapshotCarriesTheCustomIcon() throws {
        let suite = "CustomCenterIconLive.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }
        let store = SettingsStore(defaults: defaults)
        var latest: IconPresentationSettings?
        let cancellable = store.iconPresentationPublisher.sink { latest = $0 }
        defer { cancellable.cancel() }

        let icon = MenuBarIconSpec(source: .sfSymbol("cpu"))
        store.connectionCenterCustomIcon = icon
        store.connectionCenterSource = .customIcon

        XCTAssertEqual(latest?.runtimeOptions?.connectionCenterCustomIcon, icon)
        XCTAssertEqual(latest?.runtimeOptions?.connectionCenterSource, .customIcon)
    }

    /// The live menu bar resolves the centre through the V1 plugin pipeline,
    /// where the icon spec arrives as a runtime option on top of the persisted
    /// binding. Keep that path covered so the custom glyph is not mapper-only.
    func testV1ResolutionCarriesTheCustomGlyph() throws {
        let suite = "CustomCenterIconV1.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }
        let store = SettingsStore(defaults: defaults)
        store.connectionCenterCustomIcon = MenuBarIconSpec(source: .sfSymbol("leaf.fill"))
        store.connectionCenterSource = .customIcon

        let snapshot = PresentationFixtures.snapshot(rssi: -55, scalar: 0.5)
        let resolution = IconCompositionResolver.resolve(
            inputs: IconResolutionInputs(
                system: IconPresentationResourceResolver.inputs(
                    snapshot: snapshot,
                    runtimeOptions: store.iconRuntimePresentationOptions
                ),
                sources: IconPresentationResourceResolver.sourceSnapshot(snapshot: snapshot)
            ),
            configuration: store.derivedIconConfigurationFromSettings()
        )
        guard case let .symbol(symbol)? = resolution.scene.center,
              case let .symbol(name, _, _) = symbol.source else {
            return XCTFail("expected the custom symbol in the V1 scene")
        }
        XCTAssertEqual(name, "leaf.fill")
    }

    func testTransferDocumentCarriesTheCustomIconAndSource() throws {
        let suite = "CustomCenterIconTransfer.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { TestUserDefaults.removeSuite(named: suite) }
        let source = SettingsStore(defaults: defaults)
        source.connectionCenterSource = .customIcon
        let icon = MenuBarIconSpec(source: .sfSymbol("heart.fill"), tint: false)
        source.connectionCenterCustomIcon = icon

        let snapshot = SettingsPreferenceCatalog.snapshot(source)
        XCTAssertEqual(snapshot["connectionCenterSource"], .string("customIcon"))
        XCTAssertTrue(snapshot["connectionCenterCustomIcon"] != .null)

        let targetSuite = "CustomCenterIconTransferTarget.\(UUID().uuidString)"
        let targetDefaults = try XCTUnwrap(UserDefaults(suiteName: targetSuite))
        addTeardownBlock { TestUserDefaults.removeSuite(named: targetSuite) }
        let target = SettingsStore(defaults: targetDefaults)
        SettingsPreferenceCatalog.apply(snapshot, to: target)

        XCTAssertEqual(target.connectionCenterSource, .customIcon)
        XCTAssertEqual(target.connectionCenterCustomIcon, icon)
    }
}
