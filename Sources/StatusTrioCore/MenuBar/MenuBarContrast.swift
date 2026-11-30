import AppKit
import ImageIO

/// Resolves whether the menu bar behind a status item is actually dark. On
/// modern macOS the menu bar can be transparent and pick its ink from the
/// wallpaper, while the app remains in light mode. `NSColor.labelColor` then
/// resolves to black and a rasterized custom item disappears against a dark
/// wallpaper. Sampling the top strip of the screen's wallpaper gives the
/// raster renderer the same dark/light signal the system uses for its template
/// images.
@MainActor
enum MenuBarContrast {
    private static var cache: [String: Bool] = [:]

    static func isDarkMenuBar(for screen: NSScreen?) -> Bool? {
        guard let screen,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
              let url = NSWorkspace.shared.desktopImageURL(for: screen) else {
            return nil
        }
        let key = url.path
        if let cached = cache[key] { return cached }
        guard let dark = sampleTopStripIsDark(url: url) else { return nil }
        cache[key] = dark
        return dark
    }

    static func clearCache() {
        cache.removeAll()
    }

    static func sampleTopStripIsDark(url: URL) -> Bool? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 96,
              ] as CFDictionary) else {
            return nil
        }
        let width = image.width
        let height = image.height
        guard width > 0, height > 1 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let stripHeight = max(1, height / 8)
        let startX = width / 2
        var sum = 0.0
        var count = 0
        // CGImageSource thumbnails are stored top row first for our sampling
        // context; the menu bar is the top strip.
        for y in 0..<stripHeight {
            for x in startX..<width {
                let offset = (y * width + x) * 4
                let luminance = (Double(pixels[offset]) * 0.2126
                    + Double(pixels[offset + 1]) * 0.7152
                    + Double(pixels[offset + 2]) * 0.0722) / 255
                sum += luminance
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return sum / Double(count) < 0.5
    }
}
