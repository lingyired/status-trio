import AppKit
import Testing
@testable import StatusTrioCore

@MainActor
struct PanelOpenAnimationTests {
    private func withStore(_ body: (SettingsStore, UserDefaults) -> Void) {
        let name = "PanelOpenAnimationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        body(store, defaults)
        store.flushPendingPersists()
    }

    @Test func defaultsToFade() {
        withStore { store, _ in
            #expect(store.panelOpenAnimation == .fade)
        }
    }

    @Test func persistsTheChosenAnimation() {
        withStore { store, defaults in
            store.panelOpenAnimation = .none
            #expect(defaults.string(forKey: SettingsStore.panelOpenAnimationDefaultsKey) == "none")
            store.panelOpenAnimation = .drop
            #expect(defaults.string(forKey: SettingsStore.panelOpenAnimationDefaultsKey) == "drop")
        }
    }

    @Test func unknownStoredValueFallsBackToFade() {
        let name = "PanelOpenAnimationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("zoom", forKey: SettingsStore.panelOpenAnimationDefaultsKey)
        let store = SettingsStore(defaults: defaults, systemChargeLimit: { nil })
        #expect(store.panelOpenAnimation == .fade)
    }

    @Test func noneAnimationRemovesTheReveal() {
        #expect(
            StatusBarController.resolvedRevealStyle(.fade, sideDetailsEnabled: false, animation: .none)
                == .none
        )
        #expect(
            StatusBarController.resolvedRevealStyle(.hoverDrop, sideDetailsEnabled: true, animation: .none)
                == .none
        )
    }

    @Test func dropAnimationUsesTheDropStyleForClicks() {
        #expect(
            StatusBarController.resolvedRevealStyle(.fade, sideDetailsEnabled: false, animation: .drop)
                == .drop
        )
        #expect(
            StatusBarController.resolvedRevealStyle(.hoverDrop, sideDetailsEnabled: true, animation: .drop)
                == .hoverDrop
        )
    }

    @Test func slideAndQuickUseTheirOwnStyles() {
        #expect(
            StatusBarController.resolvedRevealStyle(.fade, sideDetailsEnabled: false, animation: .slide)
                == .slide
        )
        #expect(
            StatusBarController.resolvedRevealStyle(.hoverDrop, sideDetailsEnabled: true, animation: .slide)
                == .slide
        )
        #expect(
            StatusBarController.resolvedRevealStyle(.fade, sideDetailsEnabled: false, animation: .quick)
                == .quick
        )
    }

    @Test func fadeKeepsTheExistingStyles() {
        #expect(
            StatusBarController.resolvedRevealStyle(.fade, sideDetailsEnabled: false, animation: .fade)
                == .fade
        )
        #expect(
            StatusBarController.resolvedRevealStyle(.hoverDrop, sideDetailsEnabled: true, animation: .fade)
                == .hoverFade
        )
        #expect(
            StatusBarController.resolvedRevealStyle(.hoverDrop, sideDetailsEnabled: false, animation: .fade)
                == .hoverDrop
        )
    }
}
