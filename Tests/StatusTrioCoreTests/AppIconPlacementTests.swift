import Testing
@testable import StatusTrioCore

struct AppIconPlacementTests {
    @Test(arguments: AppIconPlacement.allCases)
    func visibility(placement: AppIconPlacement) {
        switch placement {
        case .menuBar:
            #expect(placement.showsMenuBarIcon)
            #expect(placement.showsDockIcon == false)
        case .dock:
            #expect(placement.showsMenuBarIcon == false)
            #expect(placement.showsDockIcon)
        case .dockOnly:
            #expect(placement.showsMenuBarIcon == false)
            #expect(placement.showsDockIcon)
            #expect(placement.showsMenuBarInstances == false)
        case .both:
            #expect(placement.showsMenuBarIcon)
            #expect(placement.showsDockIcon)
        }
        if placement != .dockOnly {
            #expect(placement.showsMenuBarInstances)
        }
    }

    @Test func exposesTheFourPlacements() {
        #expect(AppIconPlacement.allCases == [.menuBar, .dock, .dockOnly, .both])
    }

    @Test func visibilityDefaultsToMenuBarIconsAndTextInstances() {
        #expect(AppIconVisibility.default == AppIconVisibility(
            showsDockIcon: false,
            showsMenuBarIcons: true,
            showsMenuBarTextInstances: true
        ))
    }

    @Test(arguments: AppIconPlacement.allCases)
    func legacyPlacementMapsToIndependentVisibility(placement: AppIconPlacement) {
        let visibility = AppIconVisibility(legacy: placement)
        #expect(visibility.legacyPlacement == placement)
        #expect(visibility.showsDockIcon == placement.showsDockIcon)
        #expect(visibility.showsMenuBarIcons == placement.showsMenuBarIcon)
        #expect(visibility.showsMenuBarTextInstances == placement.showsMenuBarInstances)
    }

    @Test func visibilitySwitchesAreIndependent() {
        let dockOnly = AppIconVisibility(
            showsDockIcon: true,
            showsMenuBarIcons: false,
            showsMenuBarTextInstances: false
        )
        #expect(dockOnly.showsDockIcon)
        #expect(dockOnly.showsMenuBarIcons == false)
        #expect(dockOnly.showsMenuBarTextInstances == false)

        let textOnly = AppIconVisibility(
            showsDockIcon: false,
            showsMenuBarIcons: false,
            showsMenuBarTextInstances: true
        )
        #expect(textOnly.showsDockIcon == false)
        #expect(textOnly.showsMenuBarIcons == false)
        #expect(textOnly.showsMenuBarTextInstances)
    }
}
