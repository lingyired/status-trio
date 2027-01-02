import AppKit
import Foundation

/// Edits one instance. Every mutation writes back through `SettingsStore` so the
/// live status item updates through the same subscription path the app uses.
@MainActor
final class MenuBarInstanceEditorModel: ObservableObject {
    @Published var instance: MenuBarInstance
    private let store: SettingsStore
    /// The live battery state the "跟随数据源" colour is resolved from. The
    /// inspector shows the same colour the enabled instance paints, including
    /// charging / low-power / critical, so it must not be a frozen sample.
    private var liveBattery: BatteryStatus = .placeholder
    private var liveHighPowerMode = false

    init(instance: MenuBarInstance, store: SettingsStore) {
        self.instance = instance
        self.store = store
    }

    /// The battery state ring and menu bar both use to resolve the battery
    /// status colour.
    var batteryContext: MenuBarBatteryContext {
        MenuBarBatteryContext(
            battery: liveBattery,
            isHighPowerMode: liveHighPowerMode,
            options: store.batteryIconOptions
        )
    }

    /// Adopt a fresh status snapshot. Re-emits only when the battery state or
    /// the power mode actually changed, so ordinary status ticks do not rebuild
    /// the editor page.
    func updateLiveBattery(_ battery: BatteryStatus, isHighPowerMode: Bool) {
        guard liveBattery != battery || liveHighPowerMode != isHighPowerMode else { return }
        liveBattery = battery
        liveHighPowerMode = isHighPowerMode
        objectWillChange.send()
    }

    func persist() {
        // The instance list owns the visibility switch and writes straight to
        // the store. The editor edits its own copy, so adopt that field before
        // every write; otherwise renaming or adding an element would silently
        // turn a hidden instance back on.
        if let stored = store.menuBarInstances.instances.first(where: { $0.id == instance.id }) {
            instance.isEnabled = stored.isEnabled
        }
        store.updateMenuBarInstance(instance)
    }

    // MARK: - Layout

    func setLayoutMode(_ mode: MenuBarLayoutMode) {
        guard let current = instance.content.lines else { return }
        let wasAsymmetric = current.layoutMode == .doubleLineLargeTop
            || current.layoutMode == .doubleLineLargeBottom
        let isAsymmetric = mode == .doubleLineLargeTop
            || mode == .doubleLineLargeBottom
        mutateLineContent { lines in
            lines.layoutMode = mode
            // 上大下小/上小下大 define a font pair for both rows. Clear any
            // explicit per-row sizes when entering or leaving those modes so
            // neither row keeps the previous layout's size; the renderer then
            // uses the new defaults.
            if wasAsymmetric || isAsymmetric {
                lines.top?.fontSize = nil
                lines.bottom?.fontSize = nil
            }
        }
        persist()
    }

    /// Collection cadence for a metric in this instance, when it comes from a
    /// hardware collector. Snapshot metrics return nil.
    func refreshSeconds(for metric: MenuBarMetricID) -> Int? {
        guard let hardware = MenuBarMetricRegistry.hardwareMetricID(for: metric),
              let collector = CollectionCollector.collector(for: hardware) else { return nil }
        return store.hardwareCadenceSeconds(for: collector, context: .background)
    }

    // MARK: - Element editing

    @discardableResult
    func addTextElement(_ text: String = "Text", slot: MenuBarLineSlot) -> UUID? {
        append(MenuBarElement(content: .text(text)), slot: slot)
    }

    @discardableResult
    func addMetricElement(_ metric: MenuBarMetricID, slot: MenuBarLineSlot) -> UUID? {
        append(MenuBarElement(content: .metric(metric)), slot: slot)
    }

    @discardableResult
    func addIconElement(_ icon: MenuBarIconSpec, slot: MenuBarLineSlot) -> UUID? {
        append(MenuBarElement(content: .icon(icon)), slot: slot)
    }

    private func append(_ element: MenuBarElement, slot: MenuBarLineSlot) -> UUID? {
        guard elements(slot: slot).count < 32 else { return nil }
        mutateLine(slot) { $0.elements.append(element) }
        return element.id
    }

    func removeElement(id: UUID, slot: MenuBarLineSlot) {
        mutateLine(slot) { $0.elements.removeAll { $0.id == id } }
    }

    /// Inserts a new element from the library at a drop position.
    @discardableResult
    func insertElement(_ content: MenuBarElementContent, at index: Int, slot: MenuBarLineSlot) -> UUID? {
        guard elements(slot: slot).count < 32 else { return nil }
        let element = MenuBarElement(content: content)
        mutateLine(slot) { line in
            let target = min(max(0, index), line.elements.count)
            line.elements.insert(element, at: target)
        }
        return element.id
    }

    func moveElement(id: UUID, to destination: Int, slot: MenuBarLineSlot, persistImmediately: Bool = true) {
        mutateLine(slot, persist: persistImmediately) { line in
            guard let current = line.elements.firstIndex(where: { $0.id == id }) else { return }
            let element = line.elements.remove(at: current)
            let target = min(max(0, destination), line.elements.count)
            line.elements.insert(element, at: target)
        }
    }

    func updateIcon(_ icon: MenuBarIconSpec, elementID: UUID, slot: MenuBarLineSlot) {
        mutateLine(slot) { line in
            guard let index = line.elements.firstIndex(where: { $0.id == elementID }) else { return }
            line.elements[index].content = .icon(icon)
        }
    }

    func updateText(_ text: String, elementID: UUID, slot: MenuBarLineSlot) {
        mutateLine(slot) { line in
            guard let index = line.elements.firstIndex(where: { $0.id == elementID }) else { return }
            line.elements[index].content = .text(text)
        }
    }

    func setElementFontFamily(_ family: String?, elementID: UUID, slot: MenuBarLineSlot) {
        let normalized = family?.trimmingCharacters(in: .whitespacesAndNewlines)
        mutateLine(slot) { line in
            guard let index = line.elements.firstIndex(where: { $0.id == elementID }) else { return }
            line.elements[index].fontFamily = (normalized?.isEmpty ?? true) ? nil : normalized
        }
    }

    func setElementColor(_ color: LineColor?, elementID: UUID, slot: MenuBarLineSlot) {
        mutateLine(slot) { line in
            guard let index = line.elements.firstIndex(where: { $0.id == elementID }) else { return }
            line.elements[index].color = color
        }
    }

    /// Per-element point size. `nil` clears the override and follows the row.
    func setElementFontSize(_ size: Double?, elementID: UUID, slot: MenuBarLineSlot) {
        mutateLine(slot) { line in
            guard let index = line.elements.firstIndex(where: { $0.id == elementID }) else { return }
            line.elements[index].fontSize = size.map { MenuBarElement.clampedFontSize($0) }
        }
    }

    /// Per-element bold face. `nil` clears the override and follows the row.
    func setElementBold(_ bold: Bool?, elementID: UUID, slot: MenuBarLineSlot) {
        mutateLine(slot) { line in
            guard let index = line.elements.firstIndex(where: { $0.id == elementID }) else { return }
            line.elements[index].isBold = bold
        }
    }

    /// Per-element monospaced-digit choice. `nil` clears the override.
    func setElementMonospacedDigits(_ on: Bool?, elementID: UUID, slot: MenuBarLineSlot) {
        mutateLine(slot) { line in
            guard let index = line.elements.firstIndex(where: { $0.id == elementID }) else { return }
            line.elements[index].usesMonospacedDigits = on
        }
    }

    /// Representative data-source colour for an element, used by the colour
    /// well when it is set to 跟随数据源. The battery resolves through the same
    /// status palette as the icon ring; other metrics reuse their ring colour.
    func dataSourceColor(for element: MenuBarElement, darkAppearance: Bool) -> ColorValue? {
        guard case .metric(let metric) = element.content else { return nil }
        guard let color = MenuBarMetricColorResolver.sourceColor(
            for: metric,
            overrides: store.hardwareMonitorMetricColors,
            batteryContext: batteryContext,
            darkAppearance: darkAppearance
        ) else { return nil }
        return ColorValue(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }

    /// Moves an element between lines (also used by cross-row drag/drop).
    func moveElement(
        id: UUID,
        from: MenuBarLineSlot,
        to: MenuBarLineSlot,
        index: Int = Int.max,
        persistImmediately: Bool = true
    ) {
        guard from != to else { return }
        var moved: MenuBarElement?
        mutateLine(from, persist: false) { line in
            guard let current = line.elements.firstIndex(where: { $0.id == id }) else { return }
            moved = line.elements.remove(at: current)
        }
        guard let element = moved else { persist(); return }
        mutateLine(to, persist: persistImmediately) { line in
            let target = min(max(0, index), line.elements.count)
            line.elements.insert(element, at: target)
        }
    }

    func elements(slot: MenuBarLineSlot) -> [MenuBarElement] {
        switch slot {
        case .top: return lineContent.top?.elements ?? []
        case .bottom: return lineContent.bottom?.elements ?? []
        }
    }

    // MARK: - Line / instance styling

    /// Explicit values remain independent even when they match today's row.
    func fontOverrides(slot: MenuBarLineSlot) -> [MenuBarElement] {
        elements(slot: slot).filter { element in
            if case .icon = element.content { return false }
            return element.isBold != nil || element.usesMonospacedDigits != nil
                || element.fontSize != nil || element.fontFamily?.isEmpty == false
        }
    }

    func useRowFont(elementID: UUID, slot: MenuBarLineSlot) {
        mutateLine(slot) { line in
            guard let index = line.elements.firstIndex(where: { $0.id == elementID }) else { return }
            line.elements[index].fontFamily = nil
            line.elements[index].fontSize = nil
            line.elements[index].isBold = nil
            line.elements[index].usesMonospacedDigits = nil
        }
    }

    func setColor(_ color: LineColor, slot: MenuBarLineSlot) { mutateLine(slot) { $0.color = color } }
    func setAlignment(_ alignment: LineAlignment, slot: MenuBarLineSlot) { mutateLine(slot) { $0.alignment = alignment } }
    func setBold(_ bold: Bool, slot: MenuBarLineSlot) { mutateLine(slot) { $0.isBold = bold } }
    func setMonospacedDigits(_ on: Bool, slot: MenuBarLineSlot) { mutateLine(slot) { $0.usesMonospacedDigits = on } }
    func setFontSize(_ size: Double?, slot: MenuBarLineSlot) {
        mutateLine(slot) { line in
            line.fontSize = size.map { MenuBarElement.clampedFontSize($0) }
        }
    }


    func setFontFamily(_ family: String?, slot: MenuBarLineSlot) {
        let normalized = family?.trimmingCharacters(in: .whitespacesAndNewlines)
        mutateLine(slot) { line in
            line.fontFamily = (normalized?.isEmpty ?? true) ? nil : normalized
        }
    }

    func setLeadingIcon(_ icon: MenuBarIconSpec?) {
        mutateLineContent { $0.leadingIcon = icon }
        persist()
    }

    func setLeadingIcon(_ icon: MenuBarIconSpec?, slot: MenuBarLineSlot) {
        mutateLine(slot) { $0.leadingIcon = icon }
    }

    func setLeadingIconSize(_ size: Double, slot: MenuBarLineSlot) {
        mutateLine(slot) { $0.leadingIconSize = min(16, max(8, size)) }
    }

    func setLeadingIconColor(_ color: ColorValue?, slot: MenuBarLineSlot) {
        mutateLine(slot) { $0.leadingIconColor = color }
    }

    /// Adopts an edit produced by `MenuBarInstanceInteractionGroup`.
    ///
    /// The shared group already clamps and rounds its values, so this only takes
    /// the edited copy and writes it back; `persist()` still lets the list's
    /// visibility switch win over the editor's copy.
    func applyInteractionChange(_ updated: MenuBarInstance) {
        guard updated.id == instance.id else { return }
        instance = updated
        persist()
    }

    func setName(_ name: String, defaultPresetName: String? = nil) {
        if instance.isBuiltInPreset {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                // Keep an empty draft in the override so the text field does
                // not snap back to the localized default while the user is
                // clearing it to type a new name.
                instance.nameOverride = ""
            } else if trimmed == defaultPresetName {
                instance.nameOverride = nil
            } else {
                instance.nameOverride = trimmed
            }
        }
        instance.name = name
        persist()
    }

    // MARK: - Preview

    /// Previews always use the sample readings: an instance that is not enabled
    /// (or whose monitor is not running) would otherwise render "--" in every
    /// element and tell the user nothing about the layout they are editing.
    func previewImage(dark: Bool = true) -> NSImage? {
        let readings = MenuBarPreviewReadings.readings(
            for: instance.allMetrics,
            style: store.hardwareSpeedUnitStyle,
            temperatureStyle: store.hardwareRingConfiguration.temperatureUnitStyle
        )
        let input = MenuBarRenderInput(
            instance: instance,
            readings: readings,
            colorOverrides: store.hardwareMonitorMetricColors,
            batteryContext: .preview(options: store.batteryIconOptions)
        )
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance(named: .aqua)!
        return MenuBarInstanceRenderer.render(input, appearance: appearance, scale: 2)
    }

    // MARK: - Helpers

    private var deferredPersistWorkItem: DispatchWorkItem?

    /// Writes a drag/drop reorder after the interaction has settled, so the
    /// chip strip updates immediately instead of waiting on the full settings
    /// publish and status-item rerender.
    func persistSoon(after delay: TimeInterval = 0.08) {
        deferredPersistWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.persist()
        }
        deferredPersistWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The text payload being edited. The line editor only hosts text
    /// instances; a ring instance reads as the empty default so nothing is
    /// fabricated, and `mutateLineContent` leaves it untouched.
    var lineContent: MenuBarLineContent {
        instance.content.lines ?? MenuBarLineContent()
    }

    private func mutateLineContent(_ body: (inout MenuBarLineContent) -> Void) {
        guard var lines = instance.content.lines else { return }
        body(&lines)
        guard lines != instance.content.lines else { return }
        instance.content = .lines(lines)
    }

    private func mutateLine(_ slot: MenuBarLineSlot, persist shouldPersist: Bool = true, _ body: (inout MenuBarLine) -> Void) {
        mutateLineContent { lines in
            switch slot {
            case .top:
                var line = lines.top ?? MenuBarLine()
                body(&line)
                lines.top = line
            case .bottom:
                var line = lines.bottom ?? MenuBarLine()
                body(&line)
                lines.bottom = line
            }
        }
        if shouldPersist { persist() }
    }
}
