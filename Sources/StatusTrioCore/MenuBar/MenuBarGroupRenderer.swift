import AppKit

/// One group member's already-rendered ink, ready to be placed inside the
/// merged status item.
///
/// The runtime renders members exactly like standalone instances (same
/// measurement, colour resolution and ring raster), then hands the results
/// here. Keeping this compositor pixel-only means a group never needs a second
/// rendering pipeline that could drift from the standalone one.
struct MenuBarGroupMemberInk {
    var member: MenuBarGroupMember
    /// System ink (default label colour) rendered for the current menu-bar
    /// appearance. A member with no default-coloured content leaves it nil.
    var system: NSImage?
    /// Explicitly coloured ink: per-element colours and whole ring rasters.
    var custom: NSImage?
    var size: NSSize
}

/// A composed group: the two ink layers plus the horizontal ranges that route
/// clicks back to their member.
struct MenuBarGroupComposition {
    var layers: MenuBarRenderedLayers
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
    static func compose(_ inks: [MenuBarGroupMemberInk], gap: CGFloat) -> MenuBarGroupComposition? {
        // A member that measured to nothing (an empty text row, a ring whose
        // raster failed) contributes neither width nor a clickable range, but
        // must not collapse the whole group when it is the only member.
        let visible = inks.filter { $0.size.width > 0 && $0.size.height > 0 }
        guard !visible.isEmpty else { return nil }

        let spacing = max(0, gap)
        var placements: [(ink: MenuBarGroupMemberInk, x: CGFloat)] = []
        var x: CGFloat = 0
        for ink in visible {
            placements.append((ink, x))
            x += ink.size.width + spacing
        }
        let totalWidth = placements.last.map { $0.x + $0.ink.size.width } ?? 0
        let totalHeight = visible.reduce(0) { max($0, $1.size.height) }
        guard totalWidth > 0, totalHeight > 0 else { return nil }
        let size = NSSize(width: totalWidth, height: totalHeight)

        let system = draw(placements, size: size) { $0.system }
        system?.isTemplate = true
        let custom = draw(placements, size: size) { $0.custom }

        let ranges: [(member: MenuBarGroupMember, range: Range<CGFloat>)] = placements.map { placement in
            let start = placement.x
            return (placement.ink.member, start..<(start + placement.ink.size.width))
        }
        return MenuBarGroupComposition(
            layers: MenuBarRenderedLayers(system: system, custom: custom, size: size),
            memberRanges: ranges,
            size: size
        )
    }

    private static func draw(
        _ placements: [(ink: MenuBarGroupMemberInk, x: CGFloat)],
        size: NSSize,
        pick: (MenuBarGroupMemberInk) -> NSImage?
    ) -> NSImage? {
        var didDraw = false
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: size).fill()
        for placement in placements {
            guard let ink = pick(placement.ink) else { continue }
            let y = (size.height - placement.ink.size.height) / 2
            ink.draw(
                in: NSRect(
                    x: placement.x,
                    y: y,
                    width: placement.ink.size.width,
                    height: placement.ink.size.height
                ),
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: false,
                hints: [.interpolation: NSImageInterpolation.high]
            )
            didDraw = true
        }
        image.unlockFocus()
        return didDraw ? image : nil
    }
}
