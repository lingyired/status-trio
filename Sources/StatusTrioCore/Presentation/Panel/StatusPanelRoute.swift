enum StatusPanelRoute: Hashable, Sendable {
    case summary
    case battery
    case wifi
    case ethernet
    case inputSource
    /// A unified system-monitor detail page (CPU/GPU/RAM/Network/Disk).
    case hardwareDetail(HardwareDetailKind)
}

struct WiFiPanelDisclosureState: Equatable, Sendable {
    var showsDetails = false
    var showsMore = false
}

/// Where a selected detail page appears while the status panel is open.
enum StatusPanelDetailPresentation: Equatable, Sendable {
    /// The detail replaces the summary inside the status panel window.
    case inline
    /// The detail opens in an attached panel beside the summary.
    case alongside
}

/// How a menu-bar instance opened the panel. Nil means no instance opened it.
enum InstancePanelMode: Equatable, Sendable {
    /// The detail owns the panel; the summary and footer stay hidden.
    case detailOnly
    /// The summary stays in the main window and the detail is hosted beside it.
    case withSummary
}
