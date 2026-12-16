import AppKit
import Combine
import SwiftUI

struct MenuBarTraySectionView: View {
    @ObservedObject var controller: MenuBarTrayController
    var dismissPanel: () -> Void = {}
    @EnvironmentObject private var localization: Localization
    @Environment(\.statusPanelVisibility) private var panelVisibility
    @State private var hoveredItemID: CGWindowID?
    @State private var isExpanded = false

    private static let columns = Array(
        repeating: GridItem(.flexible(minimum: 44, maximum: 60), spacing: 6),
        count: MenuBarTrayGrid.columnCount
    )

    var body: some View {
        let grid = MenuBarTrayGrid(controller.displayedItems) { controller.switchID(for: $0) }
        VStack(alignment: .leading, spacing: 8) {
            headerRow(count: controller.draft?.count ?? grid.items.count)
            if controller.competitorRunning {
                hint(.menuBarTrayConflict)
            }
            if let notice = controller.notice { hint(notice) }
            if controller.draft == nil, controller.canRestore, let selectable = controller.selectableIDs {
                let unavailable = grid.items.filter {
                    guard let id = controller.switchID(for: $0) else { return false }
                    return !selectable.contains(id)
                }.map { displayLabel(for: $0) }
                if !unavailable.isEmpty {
                    Label(localization.string(.menuBarTrayUnavailable) + " · " + unavailable.formatted(),
                          systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if controller.draft == nil, !controller.stillVisible.isEmpty {
                let names = grid.items.filter {
                    controller.stillVisible.contains(controller.switchID(for: $0) ?? "")
                }.map { displayLabel(for: $0) }
                Label(localization.string(.menuBarTrayStillVisible) + " · " + names.formatted(),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let draft = controller.draft {
                arrangement(draft)
            } else {
                trayBox(grid)
            }
            permissionBanners
        }
        .onReceive(panelVisibility) { visible in
            // The panel keeps its SwiftUI tree alive between presentations.
            guard !visible else { return }
            isExpanded = false
            hoveredItemID = nil
        }
    }

    // MARK: - Header

    private func headerRow(count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: SymbolFallback.name("menubar.rectangle", "rectangle.topthird.inset.filled"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)

            Text(headerTitle(count: count))
                .font(.headline)
                .lineLimit(1)

            Spacer()

            if controller.supportsHiding {
                if controller.draft != nil {
                    Button(localization.string(.settingsTransferCancel)) { controller.cancelArrangement() }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .font(.caption)
                } else {
                    if controller.canRestore {
                        Button(localization.string(.menuBarTrayShowAll)) { controller.showAll() }
                            .controlSize(.small)
                    } else if controller.hasSelection && !controller.competitorRunning {
                        Button(localization.string(.menuBarTrayDoneArranging)) { controller.collapseSaved() }
                            .controlSize(.small)
                    }
                    Button(localization.string(.menuBarTrayArrange)) { controller.arrange() }
                        .controlSize(.small)
                }
            }

            Button(action: { controller.refreshFromPanel() }) {
                PanelActionGlyph(systemName: "arrow.clockwise", size: PanelSummaryActionMetrics.actionSlot)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(localization.string(.menuBarTrayRefresh))
            .accessibilityLabel(localization.string(.menuBarTrayRefresh))
        }
    }

    private func headerTitle(count: Int) -> String {
        let base = localization.string(.settingsPopupOrderMenuBarTray)
        return count == 0 ? base : "\(base) (\(count))"
    }

    private func hint(_ key: LocalizationKey) -> some View {
        Text(localization.string(key))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func arrangement(_ draft: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if controller.needsAccess {
                if controller.notice != .menuBarTrayFolder { hint(.menuBarTrayFolder) }
                Button(localization.string(.menuBarTrayGrantPermission)) { controller.authorize(localization) }
                    .controlSize(.small)
            } else {
                hint(.menuBarTrayArrangingHint)
                let ids = controller.arrangementIDs
                if ids.isEmpty { hint(.menuBarTrayEmptyHint) }
                ForEach(ids, id: \.self) { id in
                    let item = controller.items.first { controller.switchID(for: $0) == id }
                    let unavailable = controller.selectableIDs?.contains(id) != true
                    Toggle(isOn: Binding(
                        get: { draft.contains(id) },
                        set: { controller.select(id, hidden: $0) }
                    )) {
                        HStack(spacing: 7) {
                            if let item { itemIconView(for: item) }
                            Text(item?.displayName ?? id)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if unavailable || controller.stillVisible.contains(id) {
                                Spacer(minLength: 0)
                                Text(localization.string(unavailable ? .menuBarTrayUnavailable : .menuBarTrayStillVisible))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .toggleStyle(.checkbox)
                    .disabled(unavailable && !draft.contains(id))
                    .help(id)
                }
                HStack {
                    Spacer()
                    Button(localization.string(draft.isEmpty ? .guideDone : .menuBarTrayDoneArranging)) {
                        controller.applySelection()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!draft.isEmpty && controller.competitorRunning)
                }
            }
        }
        .padding(10)
        .panelCardSurface(.silver(.disconnected), tint: .secondary, cornerRadius: 12)
    }

    // MARK: - Tray Card Box

    @ViewBuilder
    private func trayBox(_ grid: MenuBarTrayGrid) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if grid.items.isEmpty {
                Text(localization.string(controller.canRestore ? .menuBarTrayNoRunning : .menuBarTrayEmptyHint))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                LazyVGrid(columns: Self.columns, spacing: 8) {
                    ForEach(grid.visibleItems(expanded: isExpanded)) { item in
                        trayCell(for: item)
                    }
                }
                if grid.overflowCount > 0 {
                    DeviceListExpansionButton(
                        isExpanded: $isExpanded,
                        expandLabel: "\(localization.string(.commonExpand)) +\(grid.overflowCount.formatted())",
                        collapseLabel: localization.string(.commonCollapse)
                    )
                    .accessibilityValue(localization.string(isExpanded ? .commonExpanded : .commonCollapsed))
                    .onDisappear { isExpanded = false }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelCardSurface(.silver(.disconnected), tint: .secondary, cornerRadius: 12)
    }

    private func trayCell(for item: MenuBarTrayItem) -> some View {
        let isHovered = hoveredItemID == item.windowID
        let label = displayLabel(for: item)
        return VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.12) : Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isHovered ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08),
                                lineWidth: 1
                            )
                    )

                itemIconView(for: item)
            }
            .frame(height: 32)

            if !label.isEmpty {
                Text(label)
                    .font(.system(size: 9.5))
                    .foregroundStyle(isHovered ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity)
            }
        }
        .contentShape(Rectangle())
        .overlay(
            TrayItemClickCatcher(
                onLeftClick: {
                    controller.open(item, click: .left, dismissPanel: dismissPanel)
                },
                onRightClick: {
                    controller.open(item, click: .right, dismissPanel: dismissPanel)
                },
                onHoverChange: { hovering in
                    hoveredItemID = hovering ? item.windowID : (hoveredItemID == item.windowID ? nil : hoveredItemID)
                }
            )
        )
        .help(label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.isEmpty ? localization.string(.settingsPopupOrderMenuBarTray) : label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { controller.open(item, click: .left, dismissPanel: dismissPanel) }
    }

    private func displayLabel(for item: MenuBarTrayItem) -> String {
        if item.isInputMethodAgent {
            return localization.string(.settingsPopupOrderInputSource)
        }
        return item.displayName
    }

    @ViewBuilder
    private func itemIconView(for item: MenuBarTrayItem) -> some View {
        if let appIcon = item.appIcon {
            Image(nsImage: appIcon)
                .interpolation(.high)
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
        } else if let snapshot = item.snapshot {
            Image(nsImage: snapshot.image)
                .renderingMode(snapshot.isMonochrome ? .template : .original)
                .interpolation(.high)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 36, maxHeight: 20)
                .foregroundStyle(.primary)
        } else {
            Image(systemName: item.fallbackSymbolName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
        }
    }

    // MARK: - Permissions

    @ViewBuilder
    private var permissionBanners: some View {
        if !controller.permissions.accessibility {
            permissionRow(
                symbol: "hand.point.up.left",
                text: localization.string(.menuBarTrayAccessibilityPrompt),
                actionTitle: localization.string(.menuBarTrayGrantPermission),
                action: { controller.requestAccessibility() }
            )
        }
    }

    private func permissionRow(
        symbol: String,
        text: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: action) {
                Text(actionTitle)
                    .font(.caption2.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
    }
}

private struct TrayItemClickCatcher: NSViewRepresentable {
    let onLeftClick: () -> Void
    let onRightClick: () -> Void
    let onHoverChange: (Bool) -> Void

    func makeNSView(context: Context) -> TrayClickNSView {
        let view = TrayClickNSView()
        view.onLeftClick = onLeftClick
        view.onRightClick = onRightClick
        view.onHoverChange = onHoverChange
        return view
    }

    func updateNSView(_ nsView: TrayClickNSView, context: Context) {
        nsView.onLeftClick = onLeftClick
        nsView.onRightClick = onRightClick
        nsView.onHoverChange = onHoverChange
    }
}

private final class TrayClickNSView: NSView {
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?
    var onHoverChange: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChange?(false)
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        if event.modifierFlags.contains(.control) {
            onRightClick?()
        } else {
            onLeftClick?()
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        onRightClick?()
    }
}
