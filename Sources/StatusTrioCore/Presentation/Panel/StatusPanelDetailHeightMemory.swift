import CoreGraphics

/// Remembers the height each detail route last kept while it was attached to
/// the summary.
///
/// A detail page fills part of its content asynchronously (the energy ranking,
/// a slow reader's rows), so its first measurement on a reopen is short.
/// Starting the side window from the remembered height keeps it from growing
/// beside a summary that has already settled.
struct StatusPanelDetailHeightMemory: Equatable {
    private(set) var heights: [StatusPanelRoute: CGFloat] = [:]

    /// Records a route's presented height. The summary and a non-positive
    /// height are never kept: only a detail that was actually shown has a
    /// height worth restoring.
    mutating func record(route: StatusPanelRoute, height: CGFloat) {
        guard route != .summary, height > 0 else { return }
        heights[route] = height
    }

    func floor(for route: StatusPanelRoute) -> CGFloat? {
        heights[route]
    }
}
