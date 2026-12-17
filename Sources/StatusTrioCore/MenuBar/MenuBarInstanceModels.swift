import Foundation
import OSLog

private let menuBarInstanceBlobLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "menubar-instances"
)

// Menu-bar custom instances: persisted, display-only configuration models (v3).
// An instance now carries either text lines (schema v2's shape, nested under
// `MenuBarInstanceContent.lines`) or a ring icon's three-layer fields
// (`MenuBarInstanceContent.ring`). A line is an ordered list of independent
// elements (metric / text / icon), each with a stable id so the editor can drag
// and reorder them. Legacy v1 (`segments` + line `icon`) still decodes into
// elements.

struct ColorValue: Codable, Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

enum LineColor: Codable, Equatable, Sendable {
    /// Paints with the system label colour, which follows the menu bar's
    /// light/dark appearance.
    case systemDefault
    /// Paints with the data source colour of each metric.
    case inheritSource
    case fixed(ColorValue)
}

enum LineAlignment: String, Codable, CaseIterable, Sendable {
    case leading
    case center
    case trailing
}

enum MenuBarIconSource: Codable, Equatable, Hashable, Sendable {
    case sfSymbol(String)
    case character(String)
    case emoji(String)
    case asset(String)
}

struct MenuBarIconSpec: Codable, Equatable, Hashable, Sendable {
    var source: MenuBarIconSource
    /// Only meaningful for SF Symbols, characters and template assets; emoji
    /// ignore it.
    var tint: Bool
    /// Font family for `.character` icons. `nil` uses the system font; the
    /// design names `rounded`, `serif` and `monospaced` map to system designs,
    /// any other value is resolved as an installed family name.
    var fontFamily: String?
    /// Bold face for `.character` icons; optional so older files decode.
    var isBold: Bool?

    init(
        source: MenuBarIconSource,
        tint: Bool = true,
        fontFamily: String? = nil,
        isBold: Bool? = nil
    ) {
        self.source = source
        self.tint = tint
        self.fontFamily = fontFamily
        self.isBold = isBold
    }
}

enum MenuBarMetricID: String, Codable, CaseIterable, Identifiable, Sendable {
    case cpuUsage
    case cpuFrequency
    case cpuTemperature
    case gpuUsage
    case gpuTemperature
    case batteryTemperature
    case memoryUsage
    case memoryUsed
    case memoryFree
    case memoryPressurePercent
    case diskReadSpeed
    case diskWriteSpeed
    case diskTotalSpeed
    case diskUsed
    case diskFree
    case diskExternalTotal
    case diskExternalFree
    case diskUsagePercent
    case diskExternalUsagePercent
    case diskCombinedUsagePercent
    case diskCombinedFree
    case networkDownload
    case networkUpload
    case fanRPM
    case batteryLevel
    case systemPower
    case inputPower
    case batteryPower
    case wifiConnectionStatus
    case outputVolume
    case screenBrightness

    var id: String { rawValue }
}

/// Explicit single/double line choice. Switching to single line keeps the other
/// line's elements so the user does not lose work.
enum MenuBarLayoutMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case singleLine
    case doubleLine
    /// Two rows with a larger, heavier top row and a smaller bottom row.
    case doubleLineLargeTop
    /// Two rows with a smaller top row and a larger, heavier bottom row.
    case doubleLineLargeBottom

    var id: String { rawValue }

    var isDoubleLine: Bool { self != .singleLine }

    /// Base point size when a line has no explicit `fontSize`.
    func defaultFontSize(isTopRow: Bool) -> Double {
        switch self {
        case .singleLine: return 12
        case .doubleLine: return 9
        case .doubleLineLargeTop: return isTopRow ? 11 : 8
        case .doubleLineLargeBottom: return isTopRow ? 8 : 11
        }
    }
}

enum MenuBarElementContent: Equatable, Sendable {
    case metric(MenuBarMetricID)
    case text(String)
    case icon(MenuBarIconSpec)
}

struct MenuBarElement: Equatable, Identifiable, Sendable {
    /// Explicit point-size range shared with the row style slider.
    static let fontSizeRange: ClosedRange<Double> = 8...18

    /// Clamps one point size into `fontSizeRange`; a non-finite stored value
    /// falls back to the minimum instead of poisoning the layout maths.
    static func clampedFontSize(_ value: Double) -> Double {
        guard value.isFinite else { return fontSizeRange.lowerBound }
        return min(fontSizeRange.upperBound, max(fontSizeRange.lowerBound, value))
    }

    var id: UUID
    var content: MenuBarElementContent
    /// Per-element colour. `nil` falls back to the legacy line colour so old
    /// instances keep their appearance; the editor writes this field.
    var color: LineColor?
    /// Per-element font family, used by text and metric elements. It wins over
    /// the data-source and row font; nil follows those fallbacks.
    var fontFamily: String?
    /// Per-element point size. When set it overrides the row's `fontSize` (and
    /// the layout default); nil follows the row.
    var fontSize: Double?
    /// Per-element bold face. When set it overrides the row's `isBold`; nil
    /// follows the row.
    var isBold: Bool?
    /// Per-element monospaced-digit choice. When set it overrides the row's
    /// `usesMonospacedDigits`; nil follows the row.
    var usesMonospacedDigits: Bool?

    init(
        id: UUID = UUID(),
        content: MenuBarElementContent,
        color: LineColor? = nil,
        fontFamily: String? = nil,
        fontSize: Double? = nil,
        isBold: Bool? = nil,
        usesMonospacedDigits: Bool? = nil
    ) {
        self.id = id
        self.content = content
        self.color = color
        self.fontFamily = fontFamily
        self.fontSize = fontSize.map { Self.clampedFontSize($0) }
        self.isBold = isBold
        self.usesMonospacedDigits = usesMonospacedDigits
    }
}

extension MenuBarElementContent: Codable {
    private enum CodingKeys: String, CodingKey { case type, metric, text, icon }
    private enum Kind: String, Codable { case metric, text, icon }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .type)
        switch kind {
        case .metric:
            let raw = try container.decode(String.self, forKey: .metric)
            guard let metric = MenuBarMetricID(rawValue: raw) else {
                throw DecodingError.dataCorruptedError(forKey: .metric, in: container,
                                                       debugDescription: "Unknown menu-bar metric: \(raw)")
            }
            self = .metric(metric)
        case .text:
            self = .text(try container.decode(String.self, forKey: .text))
        case .icon:
            self = .icon(try container.decode(MenuBarIconSpec.self, forKey: .icon))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .metric(let metric):
            try container.encode(Kind.metric, forKey: .type)
            try container.encode(metric.rawValue, forKey: .metric)
        case .text(let text):
            try container.encode(Kind.text, forKey: .type)
            try container.encode(text, forKey: .text)
        case .icon(let icon):
            try container.encode(Kind.icon, forKey: .type)
            try container.encode(icon, forKey: .icon)
        }
    }
}

extension MenuBarElement: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, content, color, fontFamily, fontSize, isBold, usesMonospacedDigits
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        content = try container.decode(MenuBarElementContent.self, forKey: .content)
        color = try container.decodeIfPresent(LineColor.self, forKey: .color)
        fontFamily = try container.decodeIfPresent(String.self, forKey: .fontFamily)
        fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize)
            .map { Self.clampedFontSize($0) }
        isBold = try container.decodeIfPresent(Bool.self, forKey: .isBold)
        usesMonospacedDigits = try container.decodeIfPresent(Bool.self, forKey: .usesMonospacedDigits)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(content, forKey: .content)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(fontFamily, forKey: .fontFamily)
        try container.encodeIfPresent(fontSize, forKey: .fontSize)
        try container.encodeIfPresent(isBold, forKey: .isBold)
        try container.encodeIfPresent(usesMonospacedDigits, forKey: .usesMonospacedDigits)
    }
}

/// A single line: an ordered list of elements plus line-level styling.
struct MenuBarLine: Equatable, Sendable {
    var elements: [MenuBarElement]
    /// Optional icon pinned to the row's leading edge. The row's elements stay
    /// in the trailing alignment slot, so a two-line item can show e.g. an up
    /// arrow with a right-aligned value on the first row and a down arrow with
    /// a right-aligned value on the second.
    var leadingIcon: MenuBarIconSpec?
    /// Point size of `leadingIcon`; the row grows vertically when the icon is
    /// taller than its text.
    var leadingIconSize: Double
    /// Fixed colour for the leading icon. `nil` means it follows the line's
    /// text colour.
    var leadingIconColor: ColorValue?
    var color: LineColor
    var isBold: Bool
    var fontSize: Double?
    /// Font family fallback for text in this row. A data-source font override
    /// wins over this value; nil means the system font.
    var fontFamily: String?
    var usesMonospacedDigits: Bool
    var alignment: LineAlignment

    init(
        elements: [MenuBarElement] = [],
        leadingIcon: MenuBarIconSpec? = nil,
        leadingIconSize: Double = 16,
        leadingIconColor: ColorValue? = nil,
        color: LineColor = .systemDefault,
        isBold: Bool = false,
        fontSize: Double? = nil,
        fontFamily: String? = nil,
        usesMonospacedDigits: Bool = true,
        alignment: LineAlignment = .leading
    ) {
        self.elements = elements
        self.leadingIcon = leadingIcon
        self.leadingIconSize = min(16, max(8, leadingIconSize))
        self.leadingIconColor = leadingIconColor
        self.color = color
        self.isBold = isBold
        self.fontSize = fontSize
        self.fontFamily = fontFamily
        self.usesMonospacedDigits = usesMonospacedDigits
        self.alignment = alignment
    }

    var isEmpty: Bool {
        elements.allSatisfy { element in
            if case .text(let text) = element.content { return text.isEmpty }
            return false
        }
    }

    var metrics: [MenuBarMetricID] {
        elements.compactMap { element in
            if case .metric(let metric) = element.content { return metric }
            return nil
        }
    }
}

extension MenuBarLine: Codable {
    private enum CodingKeys: String, CodingKey {
        case elements, leadingIcon, leadingIconSize, leadingIconColor, color, isBold, fontSize, fontFamily, usesMonospacedDigits, alignment
    }
    // Legacy v1 keys.
    private enum LegacyKeys: String, CodingKey {
        case segments, icon
    }

    private enum LegacySegmentKind: String, Codable { case text, metric }
    private struct LegacySegment: Decodable {
        let kind: LegacySegmentKind
        let text: String?
        let metric: String?
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            kind = try container.decode(LegacySegmentKind.self, forKey: .type)
            text = try container.decodeIfPresent(String.self, forKey: .text)
            metric = try container.decodeIfPresent(String.self, forKey: .metric)
        }
        enum CodingKeys: String, CodingKey { case type, text, metric }
    }
    private struct Failable<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.leadingIcon = try container.decodeIfPresent(MenuBarIconSpec.self, forKey: .leadingIcon)
        let decodedIconSize = try container.decodeIfPresent(Double.self, forKey: .leadingIconSize) ?? 16
        self.leadingIconSize = min(16, max(8, decodedIconSize))
        self.leadingIconColor = try container.decodeIfPresent(ColorValue.self, forKey: .leadingIconColor)
        self.color = try container.decodeIfPresent(LineColor.self, forKey: .color) ?? .systemDefault
        self.isBold = try container.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
        self.fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize)
        self.fontFamily = try container.decodeIfPresent(String.self, forKey: .fontFamily)
        self.usesMonospacedDigits = try container.decodeIfPresent(Bool.self, forKey: .usesMonospacedDigits) ?? true
        self.alignment = try container.decodeIfPresent(LineAlignment.self, forKey: .alignment) ?? .leading

        if container.contains(.elements) {
            let wrapped = (try? container.decodeIfPresent([Failable<MenuBarElement>].self, forKey: .elements)) ?? nil
            self.elements = (wrapped ?? []).compactMap(\.value)
        } else {
            // Legacy v1 migration.
            let legacy = try decoder.container(keyedBy: LegacyKeys.self)
            var migrated: [MenuBarElement] = []
            if let icon = try legacy.decodeIfPresent(MenuBarIconSpec.self, forKey: .icon) {
                migrated.append(MenuBarElement(content: .icon(icon)))
            }
            let wrapped = (try? legacy.decodeIfPresent([Failable<LegacySegment>].self, forKey: .segments)) ?? nil
            for item in wrapped ?? [] {
                guard let segment = item.value else { continue }
                switch segment.kind {
                case .text:
                    migrated.append(MenuBarElement(content: .text(segment.text ?? "")))
                case .metric:
                    if let raw = segment.metric, let metric = MenuBarMetricID(rawValue: raw) {
                        migrated.append(MenuBarElement(content: .metric(metric)))
                    }
                }
            }
            self.elements = migrated
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(elements, forKey: .elements)
        try container.encodeIfPresent(leadingIcon, forKey: .leadingIcon)
        try container.encode(leadingIconSize, forKey: .leadingIconSize)
        try container.encodeIfPresent(leadingIconColor, forKey: .leadingIconColor)
        try container.encode(color, forKey: .color)
        try container.encode(isBold, forKey: .isBold)
        try container.encodeIfPresent(fontSize, forKey: .fontSize)
        try container.encodeIfPresent(fontFamily, forKey: .fontFamily)
        try container.encode(usesMonospacedDigits, forKey: .usesMonospacedDigits)
        try container.encode(alignment, forKey: .alignment)
    }
}

/// Convenience shim kept for tests/callers that still describe a line as a
/// simple text/metric run. New code should use `MenuBarElement` directly.
enum MenuBarLineSegment: Equatable, Sendable {
    case text(String)
    case metric(MenuBarMetricID)
}

extension MenuBarLine {
    init(
        segments: [MenuBarLineSegment],
        color: LineColor = .systemDefault,
        isBold: Bool = false,
        fontSize: Double? = nil,
        usesMonospacedDigits: Bool = true,
        alignment: LineAlignment = .leading
    ) {
        self.init(
            elements: segments.map { segment in
                switch segment {
                case .text(let text): return MenuBarElement(content: .text(text))
                case .metric(let metric): return MenuBarElement(content: .metric(metric))
                }
            },
            color: color,
            isBold: isBold,
            fontSize: fontSize,
            usesMonospacedDigits: usesMonospacedDigits,
            alignment: alignment
        )
    }

    /// The shape `v1.12.0` writes. Per-element size/bold/monospaced overrides
    /// did not exist then; omit them so an old edit round-trips without looking
    /// like a changed row merely because new fields disappeared.
    var legacyReadableProjection: MenuBarLine {
        MenuBarLine(
            elements: elements.map { element in
                MenuBarElement(
                    id: element.id,
                    content: element.content,
                    color: element.color,
                    fontFamily: element.fontFamily
                )
            },
            leadingIcon: leadingIcon,
            leadingIconSize: leadingIconSize,
            leadingIconColor: leadingIconColor,
            color: color,
            isBold: isBold,
            fontSize: fontSize,
            fontFamily: fontFamily,
            usesMonospacedDigits: usesMonospacedDigits,
            alignment: alignment
        )
    }
}

enum SystemSettingsPane: String, Codable, CaseIterable, Sendable {
    case wifi, bluetooth, battery, sound, network
}

enum InstanceActivation: Codable, Equatable, Sendable {
    case none
    case sameAsMainIcon
    case panel(String)
    case openAppSettings
    case openActivityMonitor
    case openSystemSettings(SystemSettingsPane)
}

enum InstanceRightClick: Codable, Equatable, Sendable {
    case sameAsMainIcon
    case quickAction(String)
}

/// How a menu-bar instance's click opens a detail route.
///
/// Deliberately a separate `MenuBarInstance` field rather than an
/// `InstanceActivation` case: older builds drop a whole instance when they
/// meet an unknown activation case, but ignore an unknown JSON key, so this
/// shape keeps new data readable (as detail-only) by `v1.12.0`.
enum InstanceDetailPresentation: String, Codable, Equatable, Sendable {
    /// The detail fills the panel; the summary and footer are hidden.
    case detailOnly
    /// The summary stays in the main panel and the detail opens beside it.
    case withSummary
}

/// The text-instance payload: everything schema v2 stored directly on
/// `MenuBarInstance`.
///
/// Schema v3 nests these fields under `MenuBarInstanceContent.lines` so the same
/// instance can also carry a ring icon. The field meanings are unchanged; only
/// their position in the stored JSON moved.
struct MenuBarLineContent: Equatable, Sendable {
    var layoutMode: MenuBarLayoutMode
    var top: MenuBarLine?
    var bottom: MenuBarLine?
    var leadingIcon: MenuBarIconSpec?
    /// Extra space between the two text rows, in points.
    ///
    /// The rows keep their own heights; this value only opens the gap between
    /// them, so a two-line item can be told apart at a glance and the user can
    /// trade menu-bar height for legibility. `0` is the historical tight stack.
    var lineSpacing: Double
    var innerPadding: Double
    var outerMargin: Double
    var minimumWidth: Double?

    init(
        layoutMode: MenuBarLayoutMode = .doubleLine,
        top: MenuBarLine? = nil,
        bottom: MenuBarLine? = nil,
        leadingIcon: MenuBarIconSpec? = nil,
        lineSpacing: Double = 0,
        innerPadding: Double = 0,
        outerMargin: Double = 4,
        minimumWidth: Double? = nil
    ) {
        self.layoutMode = layoutMode
        self.top = top
        self.bottom = bottom
        self.leadingIcon = leadingIcon
        self.lineSpacing = lineSpacing
        self.innerPadding = innerPadding
        self.outerMargin = outerMargin
        self.minimumWidth = minimumWidth
    }
}

extension MenuBarLineContent: Codable {
    /// `lineSpacing` arrived after the first `.lines` payloads were stored, so a
    /// missing key means the historical tight stack rather than a decode
    /// failure. The synthesized decoder would reject every stored instance.
    private enum CodingKeys: String, CodingKey {
        case layoutMode, top, bottom, leadingIcon, lineSpacing, innerPadding, outerMargin, minimumWidth
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            layoutMode: try container.decodeIfPresent(MenuBarLayoutMode.self, forKey: .layoutMode) ?? .doubleLine,
            top: try container.decodeIfPresent(MenuBarLine.self, forKey: .top),
            bottom: try container.decodeIfPresent(MenuBarLine.self, forKey: .bottom),
            leadingIcon: try container.decodeIfPresent(MenuBarIconSpec.self, forKey: .leadingIcon),
            lineSpacing: try container.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? 0,
            innerPadding: try container.decodeIfPresent(Double.self, forKey: .innerPadding) ?? 0,
            outerMargin: try container.decodeIfPresent(Double.self, forKey: .outerMargin) ?? 4,
            minimumWidth: try container.decodeIfPresent(Double.self, forKey: .minimumWidth)
        )
    }
}

extension MenuBarLineContent {
    /// The editable range of `lineSpacing`, shared by the editor, the store's
    /// validation and the renderer's clamps.
    static let lineSpacingRange: ClosedRange<Double> = 0...8

    /// Clamps one spacing value into `lineSpacingRange`; a non-finite stored
    /// value falls back to the tight stack.
    static func clampedLineSpacing(_ value: Double) -> Double {
        guard value.isFinite else { return lineSpacingRange.lowerBound }
        return min(lineSpacingRange.upperBound, max(lineSpacingRange.lowerBound, value))
    }
}

extension MenuBarLineContent {
    var legacyReadableProjection: MenuBarLineContent {
        MenuBarLineContent(
            layoutMode: layoutMode,
            top: top?.legacyReadableProjection,
            bottom: bottom?.legacyReadableProjection,
            leadingIcon: leadingIcon,
            lineSpacing: lineSpacing,
            innerPadding: innerPadding,
            outerMargin: outerMargin,
            minimumWidth: minimumWidth
        )
    }
}

/// What a menu-bar instance shows: the historical text lines or a ring icon's
/// three-layer configuration.
enum MenuBarInstanceContent: Equatable, Sendable {
    case lines(MenuBarLineContent)
    case ring(IconLayerFields)

    var isRing: Bool {
        if case .ring = self { return true }
        return false
    }

    var lines: MenuBarLineContent? {
        if case .lines(let lines) = self { return lines }
        return nil
    }

    var ring: IconLayerFields? {
        if case .ring(let fields) = self { return fields }
        return nil
    }
}

extension MenuBarInstanceContent: Codable {
    private enum CodingKeys: String, CodingKey { case type, lines, ring }
    private enum Kind: String, Codable { case lines, ring }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .lines:
            self = .lines(try container.decode(MenuBarLineContent.self, forKey: .lines))
        case .ring:
            self = .ring(try container.decode(IconLayerFields.self, forKey: .ring))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .lines(let lines):
            try container.encode(Kind.lines, forKey: .type)
            try container.encode(lines, forKey: .lines)
        case .ring(let ring):
            try container.encode(Kind.ring, forKey: .type)
            try container.encode(ring, forKey: .ring)
        }
    }
}

struct MenuBarInstance: Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var isEnabled: Bool
    /// Text lines (schema v2) or a ring icon (schema v3). Everything that used
    /// to read the line fields directly now goes through this sum type.
    var content: MenuBarInstanceContent
    var clickAction: InstanceActivation
    var hoverAction: InstanceActivation
    var rightClick: InstanceRightClick
    /// Only meaningful while `clickAction` opens a detail route.
    var detailPresentation: InstanceDetailPresentation
    /// Stable catalog id for a built-in preset; nil for ordinary user-created
    /// or imported instances. `MenuBarPreset` owns the text ids and
    /// `IconInstancePreset` owns the `appIcon.*` ring ids.
    var presetID: String?
    /// Set only when the user renames a built-in preset. When nil, the name
    /// follows the current interface language.
    var nameOverride: String?

    var isBuiltInPreset: Bool { presetID != nil }

    /// True when the click action opens a detail page rather than the summary.
    /// `detailPresentation` only means something for these routes.
    var opensDetailRoute: Bool {
        if case let .panel(raw) = clickAction { return raw != "summary" }
        return false
    }

    init(
        id: UUID = UUID(),
        name: String = "",
        isEnabled: Bool = true,
        content: MenuBarInstanceContent,
        clickAction: InstanceActivation = .panel("summary"),
        hoverAction: InstanceActivation = .none,
        rightClick: InstanceRightClick = .sameAsMainIcon,
        detailPresentation: InstanceDetailPresentation = .detailOnly,
        presetID: String? = nil,
        nameOverride: String? = nil
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.content = content
        self.clickAction = clickAction
        self.hoverAction = hoverAction
        self.rightClick = rightClick
        self.detailPresentation = detailPresentation
        self.presetID = presetID
        self.nameOverride = nameOverride
    }

    /// Schema v2 signature: the line fields become a `.lines` payload. Kept so
    /// text-instance callers and decoded v2 data keep their exact shape.
    init(
        id: UUID = UUID(),
        name: String = "",
        isEnabled: Bool = true,
        layoutMode: MenuBarLayoutMode = .doubleLine,
        top: MenuBarLine? = nil,
        bottom: MenuBarLine? = nil,
        leadingIcon: MenuBarIconSpec? = nil,
        lineSpacing: Double = 0,
        innerPadding: Double = 0,
        outerMargin: Double = 4,
        minimumWidth: Double? = nil,
        clickAction: InstanceActivation = .panel("summary"),
        hoverAction: InstanceActivation = .none,
        rightClick: InstanceRightClick = .sameAsMainIcon,
        detailPresentation: InstanceDetailPresentation = .detailOnly,
        presetID: String? = nil,
        nameOverride: String? = nil
    ) {
        self.init(
            id: id,
            name: name,
            isEnabled: isEnabled,
            content: .lines(MenuBarLineContent(
                layoutMode: layoutMode,
                top: top,
                bottom: bottom,
                leadingIcon: leadingIcon,
                lineSpacing: lineSpacing,
                innerPadding: innerPadding,
                outerMargin: outerMargin,
                minimumWidth: minimumWidth
            )),
            clickAction: clickAction,
            hoverAction: hoverAction,
            rightClick: rightClick,
            presetID: presetID,
            nameOverride: nameOverride
        )
    }

    static func `default`() -> MenuBarInstance {
        MenuBarInstance(
            layoutMode: .doubleLine,
            top: MenuBarLine(elements: [
                MenuBarElement(content: .text("CPU ")),
                MenuBarElement(content: .metric(.cpuUsage)),
            ])
        )
    }

    /// Lines actually rendered for the current layout mode. A ring instance has
    /// no line payload, so the text renderer and line-only UI see nothing.
    var renderedLines: [(slot: MenuBarLineSlot, line: MenuBarLine)] {
        guard let lines = content.lines else { return [] }
        switch lines.layoutMode {
        case .singleLine:
            return lines.top.map { [(.top, $0)] } ?? []
        case .doubleLine, .doubleLineLargeTop, .doubleLineLargeBottom:
            return [lines.top, lines.bottom].compactMap { $0 }.enumerated().map { index, line in
                (index == 0 ? .top : .bottom, line)
            }
        }
    }

    var hasVisibleContent: Bool {
        switch content {
        case .lines:
            return renderedLines.contains { !$0.line.isEmpty }
        case .ring:
            // A ring's three layers: the outer arc and the centre always paint
            // something — no `OuterRingContent` or `ConnectionCenterSource`
            // value means "nothing" — and only `bottomIndicatorSource` can be
            // `.hidden`. So a ring is never empty. A future per-layer switch
            // changes this branch.
            return true
        }
    }

    var allMetrics: Set<MenuBarMetricID> {
        Set(renderedLines.flatMap { $0.line.metrics })
    }

    var demandedMetrics: Set<MenuBarMetricID> {
        isEnabled && hasVisibleContent ? allMetrics : []
    }

    /// `v1.12.0` can only show text rows. Ring instances therefore get one
    /// deterministic text row carrying the instance name, while text instances
    /// keep every field that version understood. The stable element id lets the
    /// migration merge an old edit back onto the full instance.
    var legacyReadableContent: MenuBarLineContent {
        switch content {
        case .lines(let lines):
            return lines.legacyReadableProjection
        case .ring:
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = trimmedName.isEmpty ? "Ring" : String(trimmedName.prefix(64))
            return MenuBarLineContent(
                layoutMode: .singleLine,
                top: MenuBarLine(elements: [
                    MenuBarElement(id: id, content: .text(label))
                ])
            )
        }
    }

    var legacyReadableInstance: MenuBarInstance {
        MenuBarInstance(
            id: id,
            name: name,
            isEnabled: isEnabled,
            content: .lines(legacyReadableContent),
            clickAction: clickAction,
            hoverAction: hoverAction,
            rightClick: rightClick,
            presetID: presetID,
            nameOverride: nameOverride
        )
    }
}

enum MenuBarLineSlot: String, Codable, Equatable, Sendable {
    case top
    case bottom
}

extension MenuBarInstance: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, isEnabled, content
        // Schema v2 kept the line fields at this level. Decoding still accepts
        // them when `content` is absent; encoding writes both shapes.
        case layoutMode, top, bottom, leadingIcon, lineSpacing, innerPadding, outerMargin, minimumWidth
        case clickAction, hoverAction, rightClick, detailPresentation, presetID, nameOverride
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        if let content = try container.decodeIfPresent(MenuBarInstanceContent.self, forKey: .content) {
            self.content = content
        } else {
            // Schema v2 (and v1) data has no `content`; the old flat fields
            // decode into the `.lines` payload unchanged.
            self.content = .lines(try Self.decodeLegacyLines(from: container))
        }
        self.clickAction = try container.decodeIfPresent(InstanceActivation.self, forKey: .clickAction) ?? .panel("summary")
        self.hoverAction = try container.decodeIfPresent(InstanceActivation.self, forKey: .hoverAction) ?? .none
        self.rightClick = try container.decodeIfPresent(InstanceRightClick.self, forKey: .rightClick) ?? .sameAsMainIcon
        self.detailPresentation = try container.decodeIfPresent(
            InstanceDetailPresentation.self, forKey: .detailPresentation
        ) ?? .detailOnly
        self.presetID = try container.decodeIfPresent(String.self, forKey: .presetID)
        self.nameOverride = try container.decodeIfPresent(String.self, forKey: .nameOverride)
    }

    private static func decodeLegacyLines(
        from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> MenuBarLineContent {
        let top = try container.decodeIfPresent(MenuBarLine.self, forKey: .top)
        let bottom = try container.decodeIfPresent(MenuBarLine.self, forKey: .bottom)
        let layoutMode: MenuBarLayoutMode
        if let mode = try container.decodeIfPresent(MenuBarLayoutMode.self, forKey: .layoutMode) {
            layoutMode = mode
        } else {
            // v1 had no explicit mode; two non-nil lines meant two rows.
            layoutMode = bottom == nil ? .singleLine : .doubleLine
        }
        return MenuBarLineContent(
            layoutMode: layoutMode,
            top: top,
            bottom: bottom,
            leadingIcon: try container.decodeIfPresent(MenuBarIconSpec.self, forKey: .leadingIcon),
            lineSpacing: try container.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? 0,
            innerPadding: try container.decodeIfPresent(Double.self, forKey: .innerPadding) ?? 0,
            outerMargin: try container.decodeIfPresent(Double.self, forKey: .outerMargin) ?? 4,
            minimumWidth: try container.decodeIfPresent(Double.self, forKey: .minimumWidth)
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(isEnabled, forKey: .isEnabled)
        // Keep the top-level text fields readable by `v1.12.0`. That version
        // ignores `content`; the current version still prefers it on decode.
        let legacy = legacyReadableContent
        try container.encode(legacy.layoutMode, forKey: .layoutMode)
        try container.encodeIfPresent(legacy.top, forKey: .top)
        try container.encodeIfPresent(legacy.bottom, forKey: .bottom)
        try container.encodeIfPresent(legacy.leadingIcon, forKey: .leadingIcon)
        try container.encode(legacy.lineSpacing, forKey: .lineSpacing)
        try container.encode(legacy.innerPadding, forKey: .innerPadding)
        try container.encode(legacy.outerMargin, forKey: .outerMargin)
        try container.encodeIfPresent(legacy.minimumWidth, forKey: .minimumWidth)
        try container.encode(content, forKey: .content)
        try container.encode(clickAction, forKey: .clickAction)
        try container.encode(hoverAction, forKey: .hoverAction)
        try container.encode(rightClick, forKey: .rightClick)
        try container.encode(detailPresentation, forKey: .detailPresentation)
        try container.encodeIfPresent(presetID, forKey: .presetID)
        try container.encodeIfPresent(nameOverride, forKey: .nameOverride)
    }
}

/// A stored menu-bar instance blob.
///
/// Instances are decoded one at a time: a single unreadable entry (for example
/// an unknown enum raw value written by a newer build) is dropped and logged
/// instead of failing the whole blob and losing every instance. `validated()`
/// still owns the duplicate-id, clamp and limit rules.
struct MenuBarInstancesConfiguration: Codable, Equatable, Sendable {
    static let maximumInstances = 20
    var schemaVersion: Int
    var instances: [MenuBarInstance]

    init(schemaVersion: Int = 3, instances: [MenuBarInstance] = []) {
        self.schemaVersion = schemaVersion
        self.instances = instances
    }

    static let empty = MenuBarInstancesConfiguration()

    /// A text-only view of this configuration in the shape `v1.12.0` can read.
    var legacyProjection: MenuBarInstancesConfiguration {
        MenuBarInstancesConfiguration(
            schemaVersion: schemaVersion,
            instances: instances.map(\.legacyReadableInstance)
        )
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, instances }

    private struct FailableInstance: Decodable {
        let instance: MenuBarInstance?

        init(from decoder: Decoder) throws {
            instance = try? MenuBarInstance(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
        let decoded = try container.decodeIfPresent([FailableInstance].self, forKey: .instances) ?? []
        let dropped = decoded.filter { $0.instance == nil }.count
        if dropped > 0 {
            menuBarInstanceBlobLogger.warning(
                "Dropped \(dropped, privacy: .public) unreadable menu-bar instance(s) while decoding the stored blob."
            )
        }
        self.instances = decoded.compactMap(\.instance)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(instances, forKey: .instances)
    }

    func validated(limit: Int = MenuBarInstancesConfiguration.maximumInstances) -> (config: MenuBarInstancesConfiguration, warnings: [String]) {
        var warnings: [String] = []
        var seen = Set<UUID>()
        var kept: [MenuBarInstance] = []
        for var instance in instances {
            guard seen.insert(instance.id).inserted else {
                warnings.append("Dropped duplicate instance id \(instance.id.uuidString).")
                continue
            }
            switch instance.content {
            case .lines(var lines):
                lines.innerPadding = lines.innerPadding.clamped(to: 0...24)
                lines.outerMargin = lines.outerMargin.clamped(to: 0...24)
                lines.lineSpacing = MenuBarLineContent.clampedLineSpacing(lines.lineSpacing)
                if let width = lines.minimumWidth {
                    lines.minimumWidth = width.clamped(to: 20...400)
                }
                lines.top = lines.top.map { Self.normalize(line: $0, warnings: &warnings) }
                lines.bottom = lines.bottom.map { Self.normalize(line: $0, warnings: &warnings) }
                if lines.layoutMode == .singleLine && lines.top == nil {
                    lines.top = lines.bottom
                }
                instance.content = .lines(lines)
            case .ring(let fields):
                instance.content = .ring(fields.validated())
            }
            if !instance.hasVisibleContent { instance.isEnabled = false }
            // The presentation is a detail-page property; a summary or an
            // external-app click must not carry a stale "with summary" value.
            if !instance.opensDetailRoute { instance.detailPresentation = .detailOnly }
            kept.append(instance)
        }
        if kept.count > limit {
            warnings.append("Too many menu-bar instances (\(kept.count)); kept the first \(limit).")
            kept = Array(kept.prefix(limit))
        }
        return (MenuBarInstancesConfiguration(schemaVersion: max(2, schemaVersion), instances: kept), warnings)
    }

    private static func normalize(line: MenuBarLine, warnings: inout [String]) -> MenuBarLine {
        var line = line
        var elements: [MenuBarElement] = []
        for element in line.elements.prefix(32) {
            switch element.content {
            case .text(var text):
                if text.count > 64 { text = String(text.prefix(64)) }
                elements.append(MenuBarElement(
                    id: element.id,
                    content: .text(text),
                    color: element.color,
                    fontFamily: element.fontFamily,
                    fontSize: element.fontSize,
                    isBold: element.isBold,
                    usesMonospacedDigits: element.usesMonospacedDigits
                ))
            case .metric(let metric):
                if MenuBarMetricID.allCases.contains(metric) {
                    elements.append(element)
                } else {
                    warnings.append("Dropped unsupported metric \(metric.rawValue).")
                }
            case .icon:
                elements.append(element)
            }
        }
        if line.elements.count > 32 { warnings.append("Line truncated to 32 elements.") }
        line.elements = elements
        return line
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        isFinite ? min(range.upperBound, max(range.lowerBound, self)) : range.lowerBound
    }
}
