import AppKit
import CoreGraphics

/// One group member's already-rendered ink, ready to be placed inside the
/// merged status item.
///
/// The runtime renders members exactly like standalone instances (same
/// measurement, colour resolution and ring raster), then hands the resulting
/// bitmaps here. Keeping the compositor pixel-only means a group never needs a
/// second rendering pipeline that could drift from the standalone one.
struct MenuBarGroupMemberInk {
    var member: MenuBarGroupMember
    /// Monochrome/default-label ink for the current appearance.
    var system: CGImage?
    /// Explicitly coloured ink: per-element colours and whole ring rasters.
    var custom: CGImage?
    var size: NSSize
}

/// The two composited group layers. Both are device-space bitmaps at the
/// requested backing scale, the same pixel format the status layers accept.
struct MenuBarCompositedLayers {
    var system: CGImage?
    var custom: CGImage?
    var size: NSSize
}

/// Where every visible member sits inside the merged item. Layout is kept
/// separate from rasterization so the runtime can reuse an unchanged layer
/// while the other layer (for example a charging overlay) is repainted.
struct MenuBarGroupLayout {
    struct Placement {
        var ink: MenuBarGroupMemberInk
        var x: CGFloat
    }

    var placements: [Placement]
    var memberRanges: [(member: MenuBarGroupMember, range: Range<CGFloat>)]
    var size: NSSize
}

/// A composed group: the two ink layers plus the horizontal ranges that route
/// clicks back to their member.
struct MenuBarGroupComposition {
    var layers: MenuBarCompositedLayers
    /// Start-inclusive, end-exclusive x ranges in points, measured from the
    /// left edge of the composed image. The gap between two members belongs to
    /// neither; clicks in a gap go to the nearest visible member.
    var memberRanges: [(member: MenuBarGroupMember, range: Range<CGFloat>)]
    var size: NSSize

    /// The member under `x`, or nil when the point lands on a gap or an edge.
    func member(at x: CGFloat) -> MenuBarGroupMember? {
        memberRanges.first { $0.range.contains(x) }?.member
    }

    /// Member ranges start at the image edge, not the status button edge.
    /// Use the layer's live frame after AppKit resizes the button.
    func clickTarget(buttonX: CGFloat, bounds: CGRect, layerFrame: CGRect?) -> MenuBarGroupMember? {
        let frame = layerFrame ?? StatusIconGeometry.contentFrame(in: bounds, contentSize: size)
        guard buttonX.isFinite, frame.width > 0 else { return nil }
        let x = (buttonX - frame.minX) * (size.width / frame.width)
        if let hit = member(at: x) { return hit }
        func distance(_ range: Range<CGFloat>) -> CGFloat {
            min(abs(x - range.lowerBound), abs(x - range.upperBound))
        }
        return memberRanges.min { distance($0.range) < distance($1.range) }?.member
    }
}

/// Composes several rendered menu-bar members into one status-item image.
///
/// Members keep their own heights (a double-line text row is taller than a
/// 24 pt ring) and are centred vertically, so the group looks like one row of
/// items rather than a baseline-aligned text line.
enum MenuBarGroupRenderer {
    /// Resolves member positions and the total size without rasterizing.
    static func layout(_ inks: [MenuBarGroupMemberInk], gap: CGFloat) -> MenuBarGroupLayout? {
        // A member that measured to nothing (an empty text row, a ring whose
        // raster failed) contributes neither width nor a clickable range, but
        // must not collapse the whole group when it is the only member.
        let visible = inks.filter { $0.size.width > 0 && $0.size.height > 0 }
        guard !visible.isEmpty else { return nil }

        let spacing = max(0, gap)
        var placements: [MenuBarGroupLayout.Placement] = []
        var x: CGFloat = 0
        for ink in visible {
            placements.append(MenuBarGroupLayout.Placement(ink: ink, x: x))
            x += ink.size.width + spacing
        }
        let totalWidth = placements.last.map { $0.x + $0.ink.size.width } ?? 0
        let totalHeight = visible.reduce(0) { max($0, $1.size.height) }
        guard totalWidth > 0, totalHeight > 0 else { return nil }
        let ranges: [(member: MenuBarGroupMember, range: Range<CGFloat>)] = placements.map { placement in
            let start = placement.x
            return (placement.ink.member, start..<(start + placement.ink.size.width))
        }
        return MenuBarGroupLayout(
            placements: placements,
            memberRanges: ranges,
            size: NSSize(width: totalWidth, height: totalHeight)
        )
    }

    /// Composes both ink layers into one device-RGB bitmap each.
    static func compose(
        _ inks: [MenuBarGroupMemberInk],
        gap: CGFloat,
        scale: CGFloat = 2
    ) -> MenuBarGroupComposition? {
        guard let layout = layout(inks, gap: gap) else { return nil }
        let system = composeLayer(layout, scale: scale) { $0.system }
        let custom = composeLayer(layout, scale: scale) { $0.custom }
        guard system != nil || custom != nil else { return nil }
        return MenuBarGroupComposition(
            layers: MenuBarCompositedLayers(system: system, custom: custom, size: layout.size),
            memberRanges: layout.memberRanges,
            size: layout.size
        )
    }

    /// Draws one layer's member bitmaps into a single transparent DeviceRGB
    /// bitmap. Member bitmaps already use the same colour space, so CoreGraphics
    /// blits them without per-image colour conversion. Returns nil when no
    /// member contributes ink to the requested layer.
    static func composeLayer(
        _ layout: MenuBarGroupLayout,
        scale: CGFloat,
        pick: (MenuBarGroupMemberInk) -> CGImage?
    ) -> CGImage? {
        var images: [(image: CGImage, rect: CGRect)] = []
        for placement in layout.placements {
            guard let image = pick(placement.ink) else { continue }
            let ink = placement.ink
            images.append((
                image,
                CGRect(
                    x: placement.x,
                    y: (layout.size.height - ink.size.height) / 2,
                    width: ink.size.width,
                    height: ink.size.height
                )
            ))
        }
        guard !images.isEmpty else { return nil }

        let resolvedScale = scale.isFinite && scale > 0 ? scale : 2
        let pixelWidth = Int((layout.size.width * resolvedScale).rounded(.up))
        let pixelHeight = Int((layout.size.height * resolvedScale).rounded(.up))
        guard pixelWidth > 0, pixelHeight > 0,
              pixelWidth <= Int.max / 4, pixelHeight <= Int.max / 4,
              let single = images.first,
              images.count == 1,
              single.rect.origin.x == 0,
              single.rect.origin.y == 0,
              single.rect.width == layout.size.width,
              single.rect.height == layout.size.height,
              single.image.width == pixelWidth,
              single.image.height == pixelHeight
        else {
            return composeBitmap(
                images,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                scale: resolvedScale
            )
        }
        // A single bitmap that already fills the layer is the layer. This is
        // the common main-icon-only group (including its charging frames), so
        // the tick can present the cached frame instead of allocating a
        // context and copying it into an identical bitmap.
        return single.image
    }

    private static func composeBitmap(
        _ images: [(image: CGImage, rect: CGRect)],
        pixelWidth: Int,
        pixelHeight: Int,
        scale: CGFloat
    ) -> CGImage? {
        guard pixelWidth > 0, pixelHeight > 0,
              pixelWidth <= Int.max / 4, pixelHeight <= Int.max / 4,
              let context = CGContext(
                  data: nil,
                  width: pixelWidth,
                  height: pixelHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: pixelWidth * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        context.interpolationQuality = .high
        context.scaleBy(x: scale, y: scale)
        for entry in images {
            context.draw(entry.image, in: entry.rect)
        }
        return context.makeImage()
    }
}
