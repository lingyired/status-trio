import AppKit
import SwiftUI
import XCTest
@testable import StatusTrioCore

/// Renders the top-app card offscreen for visual review. Skipped by default.
@MainActor
final class TopAppsSnapshotTests: XCTestCase {
    private func rows(metric: TopAppMetric) -> [TopAppRow] {
        [
            row(metric: metric, name: "Google Chrome", path: "/Applications/Google Chrome.app",
                cpu: 240.5, networkDown: 12_400_000, networkUp: 1_200_000,
                footprint: 12_400_000_000, resident: 30_100_000_000),
            row(metric: metric, name: "Xcode", path: "/Applications/Xcode.app",
                cpu: 86.2, networkDown: 4_100_000, networkUp: 120_000,
                footprint: 4_100_000_000, resident: 9_800_000_000),
            row(metric: metric, name: "Microsoft Edge", path: "/Applications/Microsoft Edge.app",
                cpu: 41.7, networkDown: 900_000, networkUp: 60_000,
                footprint: 900_000_000, resident: 2_300_000_000),
            TopAppRow(id: .process(ProcessIdentity(pid: 321, startedAt: 10)),
                      name: "mysteryd", applicationPath: nil,
                      value: metric == .network ? 20_000 : (metric == .memory ? 20_000_000 : 12.0),
                      upload: metric == .network ? 5_000 : nil,
                      secondaryValue: metric == .memory ? 64_000_000 : nil),
            row(metric: metric, name: "Figma", path: "/Applications/Figma.app",
                cpu: 5.4, networkDown: 10_000, networkUp: 1_000,
                footprint: 10_000_000, resident: 41_000_000)
        ]
    }

    private func row(metric: TopAppMetric, name: String, path: String,
                     cpu: Double, networkDown: Double, networkUp: Double,
                     footprint: Double, resident: Double) -> TopAppRow {
        let value: Double
        switch metric {
        case .network: value = networkDown
        case .memory: value = footprint
        case .cpu, .gpu: value = cpu
        }
        var row = TopAppRow(id: .application(path: path), name: name, applicationPath: path,
                            value: value,
                            upload: metric == .network ? networkUp : nil,
                            secondaryValue: metric == .memory ? resident : nil)
        row.isDrawing = metric == .gpu && name == "Google Chrome"
        return row
    }

    func testRenderTopAppsCard() throws {
        guard ProcessInfo.processInfo.environment["STATUS_TRIO_TOP_APPS_SNAPSHOT"] == "1" else {
            throw XCTSkip("Set STATUS_TRIO_TOP_APPS_SNAPSHOT=1 to render the top-app card")
        }
        let directory = ProcessInfo.processInfo.environment["STATUS_TRIO_TOP_APPS_SNAPSHOT_DIR"] ?? "/tmp/top_apps_snaps"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        for metric in [TopAppMetric.cpu, .gpu, .memory, .network] {
            for dark in [false, true] {
                let observable = TopAppsObservable()
                observable.update(.measured(metric, rows(metric: metric)))
                let view = TopAppsListView(metric: metric, observable: observable)
                    .environmentObject(Localization())
                    .environment(\.panelCardSurfaceStyle, PanelCardSurfaceStyle.material)
                    .environment(\.colorScheme, dark ? .dark : .light)
                    .frame(width: 330)
                    .background(dark ? Color(white: 0.12) : Color(white: 0.96))
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let cgImage = try XCTUnwrap(renderer.cgImage)
                let rep = NSBitmapImageRep(cgImage: cgImage)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                let path = "\(directory)/\(metric.rawValue)_\(dark ? "dark" : "light").png"
                try data.write(to: URL(fileURLWithPath: path))
                print("wrote \(path) (\(cgImage.width)x\(cgImage.height))")
            }
        }
    }
}
