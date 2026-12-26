import AppKit
import SwiftUI
import Testing
@testable import StatusTrioCore

/// Default card metrics (network speed is opt-in, so not part of the default 6).
private enum HardwareMonitorCardTestMetrics {
    static let defaults: [HardwareMonitorMetric] = [
        .cpuUsage, .gpuUsage, .memoryUsage, .cpuTemperature, .batteryTemperature, .fan
    ]
}


@MainActor
struct HardwareMonitorPresentationTests {
    @Test func unavailableMetricsKeepAllFourSlotsWithoutOldValuesOrProgress() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        for availability in [HardwareMetricAvailability.collecting, .unsupported, .temporarilyUnavailable] {
            let snapshot = fixture.snapshot(availability: availability)
            let tiles = HardwareMetricTilePresentation.tiles(snapshot: snapshot, localization: fixture.localization)
            #expect(tiles.map(\.metric) == [.cpu, .gpu, .memory, .temperature, .batteryTemperature, .fan])
            #expect(tiles.allSatisfy { $0.valueText == "—" && $0.progress == nil })
            #expect(tiles[0].availability == availability)
            #expect(!tiles[0].accessibilityValue.isEmpty)
            #expect(!tiles[0].accessibilityValue.contains("99"))
        }
    }

    @Test func staleReadingShowsCachedValueDimmedAndMarkedExpired() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        let stale = fixture.sample(value: 62, unit: .celsius, availability: .stale)
        let tile = HardwareMetricTilePresentation.make(metric: .temperature, sample: stale,
                                                       localization: fixture.localization)
        #expect(tile.isStale)
        #expect(tile.valueText != "—")
        #expect(tile.progress != nil)
        #expect(tile.accessibilityValue.contains(fixture.localization.string(.hardwareMonitorStale)))
    }

    @Test func expiredBeyondCacheShowsDashNotOldNumber() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        let old = HardwareMetricSample(value: 62, unit: .celsius,
                                       sampledAt: Date(timeIntervalSince1970: 0),
                                       source: .smc, availability: .measured)
        let expired = old.expiring(at: Date(timeIntervalSince1970: 0).addingTimeInterval(400))
        #expect(expired.availability == .stale)
        #expect(expired.value == nil)
        let tile = HardwareMetricTilePresentation.make(metric: .temperature, sample: expired,
                                                       localization: fixture.localization)
        #expect(tile.valueText == "—")
    }

    @Test func loadingFanIsDistinctFromConfirmedFanlessMac() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        let loading = HardwareMetricTilePresentation.tiles(snapshot: .empty, localization: fixture.localization)[5]
        #expect(loading.accessibilityValue == fixture.localization.string(.hardwareMonitorCollecting))
        let fanless = HardwareMetricTilePresentation.tiles(
            snapshot: .init(fanCount: 0), localization: fixture.localization
        )[5]
        #expect(fanless.valueText == "—")
        #expect(fanless.progress == nil)
        #expect(fanless.accessibilityValue == fixture.localization.string(.hardwareMonitorFanless))
    }

    @Test func memoryAndBatteryTemperatureRenderWithTheirOwnSemantics() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        let snapshot = fixture.snapshot()
        let tiles = HardwareMetricTilePresentation.tiles(snapshot: snapshot, localization: fixture.localization)
        let memory = tiles[2]
        #expect(memory.metric == .memory)
        #expect(memory.valueText == "45%")
        #expect(memory.progress == 0.45)
        #expect(memory.label == fixture.localization.string(.hardwareMonitorMemory))

        let battery = tiles[4]
        #expect(battery.metric == .batteryTemperature)
        #expect(battery.valueText == "32°C")
        #expect(battery.progress != nil)
        #expect(battery.help.contains("20–60°C"))
        // The tile shows a temperature, so its title must name the temperature
        // rather than the bare "Battery" it used to reuse (#426).
        #expect(battery.label == fixture.localization.string(.hardwareMonitorBatteryTemperature))
        #expect(battery.label != fixture.localization.string(.settingsHardwareRingTopBatteryPercentage))
    }

    @Test func fanShowsHighestCurrentRPMAndUsesThatFansOwnMaximum() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        var snapshot = fixture.snapshot()
        snapshot.samples[.fanRPM(index: 0)] = fixture.sample(value: 2_000, unit: .rpm, maximum: 9_000)
        snapshot.samples[.fanRPM(index: 1)] = fixture.sample(value: 4_200, unit: .rpm, maximum: 5_000)
        let fan = HardwareMetricTilePresentation.tiles(snapshot: snapshot, localization: fixture.localization)[5]
        #expect(fan.valueText == "4,200")
        #expect(fan.accessibilityValue == "4,200 RPM")
        #expect(fan.progress == 0.84)

        snapshot.samples[.fanRPM(index: 1)]?.metadata.maximum = nil
        let unknownMaximum = HardwareMetricTilePresentation.tiles(snapshot: snapshot, localization: fixture.localization)[5]
        #expect(unknownMaximum.valueText == "4,200")
        #expect(unknownMaximum.progress == nil)
    }

    @Test func actualZeroAndAboveScaleValuesRemainHonest() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        var snapshot = fixture.snapshot()
        snapshot.samples[.cpuTemperature] = fixture.sample(value: 125, unit: .celsius)
        snapshot.samples[.fanRPM(index: 0)] = fixture.sample(value: 0, unit: .rpm, maximum: 5_000)
        snapshot.samples.removeValue(forKey: .fanRPM(index: 1))
        let tiles = HardwareMetricTilePresentation.tiles(snapshot: snapshot, localization: fixture.localization)
        #expect(tiles[3].valueText == "125°C")
        #expect(tiles[3].progress == 1)
        #expect(tiles[3].help.contains("30–100°C"))
        #expect(tiles[3].help.contains("Average"))
        #expect(tiles[5].valueText == "0")
        #expect(tiles[5].progress == 0)
        #expect(tiles[5].accessibilityValue == "0 RPM")
    }

    @Test func invalidMeasuredValuesRemainUnavailable() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        for invalid in [Double.nan, Double.infinity, -Double.infinity] {
            let tile = HardwareMetricTilePresentation.make(
                metric: .cpu, sample: fixture.sample(value: invalid, unit: .percent), localization: fixture.localization
            )
            #expect(tile.valueText == "—")
            #expect(tile.progress == nil)
            #expect(tile.availability == .temporarilyUnavailable)
        }
    }

    @Test func onlyContinuousMeasuredProgressAnimates() {
        // SwiftUI's accessibilityReduceMotion / accessibilityReduceTransparency
        // environment values are read-only on this SDK, so the animation policy
        // is tested through the pure decision function the track calls.
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        func tile(_ value: Double, _ availability: HardwareMetricAvailability = .measured) -> HardwareMetricTilePresentation {
            HardwareMetricTilePresentation.make(
                metric: .cpu, sample: fixture.sample(value: value, unit: .percent, availability: availability),
                localization: fixture.localization
            )
        }
        let first = tile(20)
        let next = tile(70)
        #expect(!HardwareMetricTilePresentation.shouldAnimateProgress(from: nil, to: first, reduceMotion: false))
        #expect(HardwareMetricTilePresentation.shouldAnimateProgress(from: first, to: next, reduceMotion: false))
        #expect(!HardwareMetricTilePresentation.shouldAnimateProgress(from: first, to: next, reduceMotion: true))
        #expect(!HardwareMetricTilePresentation.shouldAnimateProgress(from: first, to: first, reduceMotion: false))
        for availability in [HardwareMetricAvailability.collecting, .unsupported, .temporarilyUnavailable, .stale] {
            let unavailable = tile(99, availability)
            #expect(!HardwareMetricTilePresentation.shouldAnimateProgress(from: first, to: unavailable, reduceMotion: false))
            #expect(!HardwareMetricTilePresentation.shouldAnimateProgress(from: unavailable, to: next, reduceMotion: false))
        }
    }

    @Test func reduceTransparencyRaisesTheCardFill() {
        #expect(HardwareMonitorCardView.backgroundOpacity(reduceTransparency: false) == 0.045)
        #expect(HardwareMonitorCardView.backgroundOpacity(reduceTransparency: true) == 0.10)
    }

    @Test func cardHeightFollowsVisibleTileCount() {
        #expect(HardwareMonitorCardView.height(for: 1) == 48)
        #expect(HardwareMonitorCardView.height(for: 2) == 48)
        #expect(HardwareMonitorCardView.height(for: 3) == 84)
        #expect(HardwareMonitorCardView.height(for: 4) == 84)
        #expect(HardwareMonitorCardView.height(for: 5) == 120)
        #expect(HardwareMonitorCardView.height(for: 6) == 120)
    }

    @Test func subsetAndOrderChangeTileCountAndOrder() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        let metrics: [HardwareMonitorMetric] = [.fan, .memoryUsage]
        let tiles = HardwareMetricTilePresentation.tiles(metrics: metrics,
                                                         snapshot: fixture.snapshot(),
                                                         localization: fixture.localization)
        #expect(tiles.map(\.metric) == [.fan, .memory])
    }

    @Test func hardwareCopyExistsInEveryShippedLanguageWithoutFallback() throws {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        let keys = LocalizationKey.allCases.filter { $0.rawValue.hasPrefix("hardware.monitor.") }
        // Volume and Wi-Fi signal strength add two top-marker keys (64 → 66);
        // the RAM/SSD ring display-mode rows add five more (66 → 71); the
        // temperature-monitoring switch and ring-center rows add six (71 → 77);
        // the four-ring split-gap option adds two more (77 → 79); the
        // Sampling & Trends group title adds one (79 → 80); the SSD external
        // drive group adds five (80 → 85); the six per-group refresh rows plus
        // the high-usage app refresh row and its note add eight (85 → 93); the
        // group footnote adds one more (93 → 94); the speed-unit group
        // title, picker, description and three option keys add six more; the
        // temperature-unit group title, picker, description and two option
        // keys add five more, for a shipped total of 106. The hottest-CPU/GPU
        // labels add two more (106 -> 108). The battery-temperature tile now
        // reuses hardware.monitor.batteryTemperature instead of a second
        // "battery" key, so the redundant one is gone (108 -> 107). The
        // purgeable-in-memory-used switch adds two (107 -> 109). The ANE
        // title, memory activity label and help add three (109 -> 112).
        #expect(keys.count == 112)
        for language in AppLanguage.allCases {
            let bundle = try #require(Localization.resourceBundle(for: language))
            for key in keys {
                let translated = bundle.localizedString(forKey: key.rawValue, value: nil, table: nil)
                #expect(!translated.isEmpty && translated != key.rawValue,
                        "Missing \(key.rawValue) in \(language.rawValue)")
            }
        }
    }
}

/// Offscreen sizing only: no window is ever created or ordered on screen.
@MainActor
struct HardwareMonitorCardLayoutTests {
    @Test func fixedSizeAcrossLanguagesAppearancesAndAvailabilityStates() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        for language in AppLanguage.allCases {
            fixture.localization.setPreference(.language(language))
            for dark in [false, true] {
                for availability in [HardwareMetricAvailability.collecting, .measured, .unsupported, .temporarilyUnavailable, .stale] {
                    let host = makeHost(snapshot: fixture.snapshot(availability: availability), fixture: fixture, dark: dark)
                    #expect(abs(host.fittingSize.width - 302) < 0.5, "\(language) \(availability)")
                    #expect(abs(host.fittingSize.height - 120) < 0.5, "\(language) \(availability)")
                    #expect(host.window == nil)
                }
            }
        }
    }

    @Test func fanlessSnapshotKeepsTheSameSize() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        let model = HardwareMonitorObservable(snapshot: .init(fanCount: 0))
        let host = NSHostingView(rootView: HardwareMonitorCardView(model: model, metrics: HardwareMonitorCardTestMetrics.defaults)
            .environmentObject(fixture.localization)
            .frame(width: 302))
        host.layoutSubtreeIfNeeded()
        #expect(abs(host.fittingSize.width - 302) < 0.5)
        #expect(abs(host.fittingSize.height - 120) < 0.5)
        #expect(host.window == nil)
    }

    @Test func valueAndAvailabilityChangesNeverResizeTheCard() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        let model = HardwareMonitorObservable()
        let metrics: [HardwareMonitorMetric] = [.cpuUsage, .gpuUsage]
        let host = NSHostingView(rootView: HardwareMonitorCardView(model: model, metrics: metrics)
            .environmentObject(fixture.localization)
            .frame(width: 302))
        let expectedHeight = HardwareMonitorCardView.height(for: metrics.count)
        func assertStable(_ label: String) {
            host.layoutSubtreeIfNeeded()
            #expect(abs(host.fittingSize.width - 302) < 0.5, "\(label) width")
            #expect(abs(host.fittingSize.height - expectedHeight) < 0.5, "\(label) height")
        }
        assertStable("empty")
        var sample = HardwareMetricsSnapshot.empty
        sample.samples[.cpuUsage] = .init(value: 0, unit: .percent, sampledAt: Date(), source: .mach,
                                          availability: .measured)
        sample.samples[.gpuUsage] = .init(value: 0, unit: .percent, sampledAt: Date(), source: .ioAccelerator,
                                          availability: .measured)
        model.update(sample); assertStable("0%")
        sample.samples[.cpuUsage]?.value = 100
        sample.samples[.gpuUsage]?.value = 100
        model.update(sample); assertStable("100%")
        sample.samples[.cpuUsage]?.availability = .unsupported
        sample.samples[.cpuUsage]?.value = nil
        model.update(sample); assertStable("unsupported")
        model.update(.empty); assertStable("cleared")
    }

    @Test func subsetMetricsUseTheirOwnFixedHeight() {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        for count in 1...HardwareMonitorCardTestMetrics.defaults.count {
            let metrics = Array(HardwareMonitorCardTestMetrics.defaults.prefix(count))
            let model = HardwareMonitorObservable()
            let host = NSHostingView(rootView: HardwareMonitorCardView(model: model, metrics: metrics)
                .environmentObject(fixture.localization)
                .frame(width: 302))
            host.layoutSubtreeIfNeeded()
            #expect(abs(host.fittingSize.height - HardwareMonitorCardView.height(for: count)) < 0.5,
                    "count \(count)")
        }
    }

    @Test func snapshotsRenderOffscreen() throws {
        let fixture = HardwareMonitorTestFixture()
        defer { fixture.cleanup() }
        let outputDirectory = ProcessInfo.processInfo.environment["STATUS_TRIO_HARDWARE_SNAPSHOTS"]
        for language in [AppLanguage.english, .simplifiedChinese, .german, .arabic] {
            fixture.localization.setPreference(.language(language))
            for dark in [false, true] {
                for availability in [HardwareMetricAvailability.measured, .collecting, .unsupported,
                                     .temporarilyUnavailable, .stale] {
                    let host = makeHost(snapshot: fixture.snapshot(availability: availability), fixture: fixture, dark: dark)
                    let size = host.fittingSize
                    #expect(abs(size.width - 302) < 0.5)
                    #expect(abs(size.height - 120) < 0.5)
                    #expect(host.window == nil)
                    guard let outputDirectory else { continue }
                    host.frame = NSRect(origin: .zero, size: size)
                    host.layoutSubtreeIfNeeded()
                    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let png = try #require(bitmap.representation(using: .png, properties: [:]))
                    let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let filename = "hardware-\(language.rawValue)-\(dark ? "dark" : "light")-\(availability).png"
                    try png.write(to: directory.appendingPathComponent(filename))
                }
            }
        }
    }

    private func makeHost(
        snapshot: HardwareMetricsSnapshot,
        fixture: HardwareMonitorTestFixture,
        dark: Bool
    ) -> NSHostingView<AnyView> {
        let model = HardwareMonitorObservable(snapshot: snapshot)
        let host = NSHostingView(rootView: AnyView(HardwareMonitorCardView(model: model, metrics: HardwareMonitorCardTestMetrics.defaults)
            .environmentObject(fixture.localization)
            .environment(\.locale, fixture.localization.resolvedLanguage.locale)
            .environment(\.layoutDirection, fixture.localization.resolvedLanguage.layoutDirection)
            .environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: 302)))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: 302, height: 120)
        host.layoutSubtreeIfNeeded()
        return host
    }
}

@MainActor
private struct HardwareMonitorTestFixture {
    let suiteName = "StatusTrioCoreTests.HardwareMonitor.\(UUID().uuidString)"
    let defaults: UserDefaults
    let localization: Localization

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
        localization = Localization(defaults: defaults, preferredLanguages: ["en"])
    }

    func cleanup() { defaults.removeTestSuite(named: suiteName) }

    func sample(value: Double, unit: HardwareMetricUnit, maximum: Double? = nil,
                availability: HardwareMetricAvailability = .measured) -> HardwareMetricSample {
        .init(value: value, unit: unit, sampledAt: Date(), source: unit == .percent ? .mach : .smc,
              availability: availability, metadata: .init(maximum: maximum))
    }

    func snapshot(availability: HardwareMetricAvailability = .measured) -> HardwareMetricsSnapshot {
        .init(samples: [
            .cpuUsage: sample(value: 99, unit: .percent, availability: availability),
            .gpuUsage: sample(value: 8, unit: .percent, availability: availability),
            .memoryUsage: sample(value: 45, unit: .percent, availability: availability),
            .cpuTemperature: sample(value: 62, unit: .celsius, availability: availability),
            .batteryTemperature: sample(value: 32, unit: .celsius, availability: availability),
            .fanRPM(index: 0): sample(value: 2_450, unit: .rpm, maximum: 5_000, availability: availability),
            .fanRPM(index: 1): sample(value: 2_400, unit: .rpm, maximum: 6_000, availability: availability)
        ], fanCount: 2)
    }
}
