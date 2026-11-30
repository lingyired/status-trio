import AppKit
import XCTest
@testable import StatusTrioCore

@MainActor
final class MenuBarContrastTests: XCTestCase {
    private func writeWallpaper(top: NSColor, bottom: NSColor) throws -> URL {
        let image = NSImage(size: NSSize(width: 100, height: 100))
        image.lockFocus()
        bottom.setFill()
        NSRect(x: 0, y: 0, width: 100, height: 80).fill()
        top.setFill()
        NSRect(x: 0, y: 80, width: 100, height: 20).fill()
        image.unlockFocus()
        let rep = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("menu-bar-contrast-\(UUID().uuidString).png")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testDarkTopStripIsDetected() throws {
        let url = try writeWallpaper(top: .black, bottom: .white)
        XCTAssertEqual(MenuBarContrast.sampleTopStripIsDark(url: url), true)
    }

    func testLightTopStripIsDetected() throws {
        let url = try writeWallpaper(top: .white, bottom: .black)
        XCTAssertEqual(MenuBarContrast.sampleTopStripIsDark(url: url), false)
    }
}
