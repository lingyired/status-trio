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
}
