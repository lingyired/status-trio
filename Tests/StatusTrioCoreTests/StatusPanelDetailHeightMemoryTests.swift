import Testing
@testable import StatusTrioCore

struct StatusPanelDetailHeightMemoryTests {
    @Test func recordsAndReturnsADetailHeight() {
        var memory = StatusPanelDetailHeightMemory()
        memory.record(route: .battery, height: 421)
        #expect(memory.floor(for: .battery) == 421)
    }

    @Test func keepsRoutesIndependent() {
        var memory = StatusPanelDetailHeightMemory()
        memory.record(route: .battery, height: 421)
        memory.record(route: .hardwareDetail(.cpu), height: 727)
        #expect(memory.floor(for: .battery) == 421)
        #expect(memory.floor(for: .hardwareDetail(.cpu)) == 727)
        #expect(memory.floor(for: .wifi) == nil)
    }

    @Test func lastRecordedHeightWins() {
        var memory = StatusPanelDetailHeightMemory()
        memory.record(route: .battery, height: 421)
        memory.record(route: .battery, height: 500)
        #expect(memory.floor(for: .battery) == 500)
    }

    @Test func ignoresTheSummaryAndNonPositiveHeights() {
        var memory = StatusPanelDetailHeightMemory()
        memory.record(route: .summary, height: 500)
        memory.record(route: .battery, height: 0)
        memory.record(route: .battery, height: -12)
        #expect(memory.floor(for: .summary) == nil)
        #expect(memory.floor(for: .battery) == nil)
        #expect(memory.heights.isEmpty)
    }
}
