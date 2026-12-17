import Foundation

/// The full menu-bar instance state plus the text-only snapshot `v1.12.0` can
/// read. The full configuration lives under `menuBarInstances.v3`; the old key
/// keeps a readable projection so a downgrade can still edit text rows.
struct MenuBarInstancesPersistenceState: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 3

    var schemaVersion: Int
    var configuration: MenuBarInstancesConfiguration
    /// The last projection committed to the old key; the only state confirmed
    /// to have been visible to the old build.
    var previousLegacyProjection: MenuBarInstancesConfiguration
    /// Set only while the two-key write is in flight.
    var pendingLegacyProjection: MenuBarInstancesConfiguration?
    /// The reserved `schemaVersion` written with `previousLegacyProjection`.
    /// `v1.12.0` preserves `schemaVersion` on every row edit, so it survives a
    /// downgrade and identifies which projection the old build actually saw.
    var previousLegacyStamp: Int?
    /// The reserved `schemaVersion` written with `pendingLegacyProjection`.
    var pendingLegacyStamp: Int?

    init(
        configuration: MenuBarInstancesConfiguration,
        previousLegacyProjection: MenuBarInstancesConfiguration,
        pendingLegacyProjection: MenuBarInstancesConfiguration? = nil,
        previousLegacyStamp: Int? = nil,
        pendingLegacyStamp: Int? = nil
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.configuration = configuration
        self.previousLegacyProjection = previousLegacyProjection
        self.pendingLegacyProjection = pendingLegacyProjection
        self.previousLegacyStamp = previousLegacyStamp
        self.pendingLegacyStamp = pendingLegacyStamp
    }
}

enum MenuBarInstancesPersistence {
    static let legacyDefaultsKey = "menuBarInstances.v1"
    static let fullDefaultsKey = "menuBarInstances.v3"

    /// Reserved `schemaVersion` range written only to the old key. `v1.12.0`
    /// reads it as an unknown-but-valid version (`max(2, schemaVersion)`),
    /// preserves it on row edits, and never uses it as a schema decision.
    private static let legacyStampBase = 1_000_000
    private static let legacyStampUpperBound = Int(Int32.max)

    /// Loads the complete configuration and repairs both keys when a downgrade
    /// or an interrupted save left them out of sync.
    static func load(from defaults: UserDefaults) -> MenuBarInstancesConfiguration {
        if let state = decodeState(defaults.data(forKey: fullDefaultsKey)) {
            return reconcile(state, defaults: defaults)
        }

        guard let legacy = decodeConfiguration(defaults.data(forKey: legacyDefaultsKey)) else {
            return .empty
        }
        // A stamped key left behind without its v3 state must not leak the
        // write stamp into the real schema of the configuration or transfer.
        let configuration = withoutLegacyStamp(legacy).validated().config
        save(configuration, to: defaults)
        return configuration
    }

    /// Writes the full state first, then the legacy projection. The intermediate
    /// full state records both projections so a crash between the two writes can
    /// be completed on the next load.
    static func save(
        _ configuration: MenuBarInstancesConfiguration,
        to defaults: UserDefaults
    ) {
        let storedState = decodeState(defaults.data(forKey: fullDefaultsKey))
        let currentLegacy = decodeConfiguration(defaults.data(forKey: legacyDefaultsKey))
        let baseline: MenuBarInstancesConfiguration
        let baselineStamp: Int?
        if let storedState {
            // Only the previous projection is known to have been visible to the
            // old build. A pending projection may be from a save that was
            // interrupted before the old key was written.
            baseline = withoutLegacyStamp(storedState.previousLegacyProjection)
            baselineStamp = normalizedStamp(storedState.previousLegacyStamp)
                ?? legacyStamp(of: storedState.previousLegacyProjection)
        } else if let currentLegacy {
            baseline = withoutLegacyStamp(
                currentLegacy.validated().config.legacyProjection
            )
            baselineStamp = legacyStamp(of: currentLegacy)
        } else {
            baseline = .empty
            baselineStamp = nil
        }

        let pendingStamp = nextLegacyStamp(after: [
            baselineStamp,
            storedState?.pendingLegacyStamp,
        ])
        save(
            configuration,
            baseline: baseline,
            baselineStamp: baselineStamp,
            pendingStamp: pendingStamp,
            to: defaults
        )
    }

    /// Writes one new revision. `baseline` must be the projection the old build
    /// is known to have seen; it becomes the intermediate `previous` so an
    /// interruption during this write can still be resolved by content.
    private static func save(
        _ configuration: MenuBarInstancesConfiguration,
        baseline: MenuBarInstancesConfiguration,
        baselineStamp: Int?,
        pendingStamp: Int,
        to defaults: UserDefaults
    ) {
        // An old settings export can carry the in-memory stamp; never persist
        // it as the real schema of the full or transfer state.
        let configuration = withoutLegacyStamp(configuration)
        let desired = configuration.legacyProjection
        let intermediate = MenuBarInstancesPersistenceState(
            configuration: configuration,
            previousLegacyProjection: baseline,
            pendingLegacyProjection: desired,
            previousLegacyStamp: baselineStamp,
            pendingLegacyStamp: pendingStamp
        )
        guard writeState(intermediate, to: defaults),
              writeProjection(
                  stamped(desired, with: pendingStamp),
                  to: defaults
              ) else {
            return
        }

        let completed = MenuBarInstancesPersistenceState(
            configuration: configuration,
            previousLegacyProjection: desired,
            previousLegacyStamp: pendingStamp
        )
        _ = writeState(completed, to: defaults)
    }

    /// Merges a legacy-only edit onto the complete configuration. For each
    /// shared field, only a value the old build changed relative to `baseline`
    /// overrides the full value; unchanged old rows cannot revert newer edits.
    /// When both sides changed the same field, the old value wins.
    static func merge(
        configuration: MenuBarInstancesConfiguration,
        baseline: MenuBarInstancesConfiguration,
        legacy: MenuBarInstancesConfiguration
    ) -> MenuBarInstancesConfiguration {
        let fullByID = indexedByID(configuration.instances)
        let baselineByID = indexedByID(baseline.instances)
        let legacyByID = indexedByID(legacy.instances)
        let oldReorderedInstances = relativeOrderChanged(
            baseline: baseline.instances.map(\.id),
            legacy: legacy.instances.map(\.id)
        )

        var orderedIDs: [UUID] = []
        var seen = Set<UUID>()
        if oldReorderedInstances {
            for legacyInstance in legacy.instances {
                guard seen.insert(legacyInstance.id).inserted else { continue }
                if fullByID[legacyInstance.id] != nil {
                    orderedIDs.append(legacyInstance.id)
                } else if baselineByID[legacyInstance.id] == nil {
                    // The old build added this text instance.
                    orderedIDs.append(legacyInstance.id)
                }
                // A row present in both the baseline and the full state but
                // absent now was deleted by the old build.
            }
            for fullInstance in configuration.instances
            where baselineByID[fullInstance.id] == nil
                && !seen.contains(fullInstance.id) {
                // A newer-only instance the old build never had a chance to
                // delete. Keep it after the old build's explicit order.
                orderedIDs.append(fullInstance.id)
                seen.insert(fullInstance.id)
            }
        } else {
            var baseOrder: [UUID] = []
            for fullInstance in configuration.instances {
                guard seen.insert(fullInstance.id).inserted else { continue }
                if baselineByID[fullInstance.id] != nil
                    && legacyByID[fullInstance.id] == nil {
                    // The old build deleted an instance it could see.
                    continue
                }
                baseOrder.append(fullInstance.id)
            }

            // The old build can add rows while leaving the shared rows in
            // their original order. Insert each contiguous run of added rows
            // before the next surviving shared row, or after the previous one
            // when that was the only anchor. A run with no anchor at all is
            // appended in the old build's order.
            let baseOrderSet = Set(baseOrder)
            var legacyIDs: [UUID] = []
            var legacySeen = Set<UUID>()
            for instance in legacy.instances
            where legacySeen.insert(instance.id).inserted {
                legacyIDs.append(instance.id)
            }
            var insertedBefore: [UUID: [UUID]] = [:]
            var insertedAfter: [UUID: [UUID]] = [:]
            var unanchored: [UUID] = []
            var previousAnchor: UUID?
            var index = 0
            while index < legacyIDs.count {
                let id = legacyIDs[index]
                let isLegacyAddition = fullByID[id] == nil
                    && baselineByID[id] == nil
                if !isLegacyAddition {
                    if baseOrderSet.contains(id) { previousAnchor = id }
                    index += 1
                    continue
                }
                var segment: [UUID] = []
                while index < legacyIDs.count {
                    let candidate = legacyIDs[index]
                    guard fullByID[candidate] == nil,
                          baselineByID[candidate] == nil else { break }
                    segment.append(candidate)
                    index += 1
                }
                var nextAnchor: UUID?
                var lookahead = index
                while lookahead < legacyIDs.count {
                    let candidate = legacyIDs[lookahead]
                    if baseOrderSet.contains(candidate) {
                        nextAnchor = candidate
                        break
                    }
                    lookahead += 1
                }
                if let nextAnchor {
                    insertedBefore[nextAnchor, default: []].append(
                        contentsOf: segment
                    )
                } else if let previousAnchor {
                    insertedAfter[previousAnchor, default: []].append(
                        contentsOf: segment
                    )
                } else {
                    unanchored.append(contentsOf: segment)
                }
            }
            for id in baseOrder {
                if let before = insertedBefore[id] {
                    orderedIDs.append(contentsOf: before)
                }
                orderedIDs.append(id)
                if let after = insertedAfter[id] {
                    orderedIDs.append(contentsOf: after)
                }
            }
            orderedIDs.append(contentsOf: unanchored)
        }

        var mergedInstances: [MenuBarInstance] = []
        for id in orderedIDs {
            if let fullInstance = fullByID[id] {
                if let legacyInstance = legacyByID[id] {
                    mergedInstances.append(merge(
                        instance: fullInstance,
                        baseline: baselineByID[id],
                        legacy: legacyInstance
                    ))
                } else {
                    // A complete instance with no legacy row: keep it verbatim.
                    mergedInstances.append(fullInstance)
                }
            } else if let legacyInstance = legacyByID[id] {
                // A text instance added while downgraded.
                mergedInstances.append(legacyInstance)
            }
        }

        let schemaVersion = max(
            configuration.schemaVersion,
            max(baseline.schemaVersion, legacy.schemaVersion)
        )
        return MenuBarInstancesConfiguration(
            schemaVersion: schemaVersion,
            instances: mergedInstances
        ).validated().config
    }

    private static func reconcile(
        _ state: MenuBarInstancesPersistenceState,
        defaults: UserDefaults
    ) -> MenuBarInstancesConfiguration {
        let configuration = withoutLegacyStamp(state.configuration).validated().config
        let previous = withoutLegacyStamp(state.previousLegacyProjection)
        let pending = state.pendingLegacyProjection.map(withoutLegacyStamp)
        let previousStamp = normalizedStamp(state.previousLegacyStamp)
            ?? legacyStamp(of: state.previousLegacyProjection)
        let pendingStamp = state.pendingLegacyProjection.flatMap {
            normalizedStamp(state.pendingLegacyStamp) ?? legacyStamp(of: $0)
        }

        guard let currentConfiguration = decodeTrustedLegacyConfiguration(
            defaults.data(forKey: legacyDefaultsKey)
        ) else {
            // A missing or unreadable old key must not erase the complete
            // snapshot. Rewrite it from the full state.
            save(configuration, to: defaults)
            return configuration
        }
        let currentValidated = currentConfiguration.validated().config
        let currentStamp = legacyStamp(of: currentValidated)
        let current = withoutLegacyStamp(currentValidated).legacyProjection

        // Stamps identify which projection the old build actually saw. Without
        // them, only content can be compared; that pre-existing snapshot shape
        // cannot distinguish "interrupted before the old-key write" from "the
        // old build saw pending and edited it back to previous".
        let sawPending: Bool
        if let pendingStamp, currentStamp == pendingStamp {
            sawPending = true
        } else if let previousStamp, currentStamp == previousStamp {
            sawPending = false
        } else if let pending {
            sawPending = sameInstances(current, pending)
        } else {
            sawPending = false
        }
        let mergeBase = sawPending ? pending ?? previous : previous

        if sameInstances(current, mergeBase) {
            guard let pending else { return configuration }
            if !sawPending {
                // The old-key write was interrupted; finish it before ending
                // the save.
                guard writeProjection(
                    stamped(pending, with: pendingStamp),
                    to: defaults
                ) else {
                    return configuration
                }
            }
            _ = writeState(
                MenuBarInstancesPersistenceState(
                    configuration: configuration,
                    previousLegacyProjection: pending,
                    previousLegacyStamp: pendingStamp
                ),
                to: defaults
            )
            return configuration
        }

        // The old build edited, reordered or deleted rows relative to its
        // baseline. When its key carried the pending stamp, that baseline is
        // pending; otherwise it is previous.
        let merged = merge(
            configuration: configuration,
            baseline: mergeBase,
            legacy: current
        )
        save(
            merged,
            baseline: current,
            baselineStamp: currentStamp,
            pendingStamp: nextLegacyStamp(after: [
                currentStamp,
                previousStamp,
                pendingStamp,
            ]),
            to: defaults
        )
        return merged
    }

    private static func merge(
        instance full: MenuBarInstance,
        baseline: MenuBarInstance?,
        legacy: MenuBarInstance
    ) -> MenuBarInstance {
        var merged = full
        merged.name = mergedValue(full.name, baseline?.name, legacy.name)
        merged.isEnabled = mergedValue(
            full.isEnabled,
            baseline?.isEnabled,
            legacy.isEnabled
        )
        merged.clickAction = mergedValue(
            full.clickAction,
            baseline?.clickAction,
            legacy.clickAction
        )
        merged.hoverAction = mergedValue(
            full.hoverAction,
            baseline?.hoverAction,
            legacy.hoverAction
        )
        merged.rightClick = mergedValue(
            full.rightClick,
            baseline?.rightClick,
            legacy.rightClick
        )
        merged.presetID = mergedOptionalValue(
            full.presetID,
            baseline?.presetID,
            legacy.presetID,
            baselineKnown: baseline != nil
        )
        merged.nameOverride = mergedOptionalValue(
            full.nameOverride,
            baseline?.nameOverride,
            legacy.nameOverride,
            baselineKnown: baseline != nil
        )
        // detailPresentation is a newer-only field: the old build never writes
        // it, so there is nothing to merge and the pending full value always
        // wins. Do not route it through mergedValue, which would let the old
        // projection's default overwrite a pending choice.

        guard case .lines(let fullLines) = full.content else {
            // A ring can only contribute its name, state, order and actions to
            // the old version. Keep the complete three-layer payload.
            return merged
        }

        let legacyLines = legacy.content.lines ?? legacy.legacyReadableContent
        merged.content = .lines(merge(
            lines: fullLines,
            baseline: baseline?.content.lines,
            legacy: legacyLines
        ))
        return merged
    }

    private static func merge(
        lines full: MenuBarLineContent,
        baseline: MenuBarLineContent?,
        legacy: MenuBarLineContent
    ) -> MenuBarLineContent {
        let baselineKnown = baseline != nil
        var merged = MenuBarLineContent(
            layoutMode: mergedValue(
                full.layoutMode,
                baseline?.layoutMode,
                legacy.layoutMode
            ),
            top: mergeLineMetadata(
                full.top,
                baseline: baseline?.top,
                legacy: legacy.top
            ),
            bottom: mergeLineMetadata(
                full.bottom,
                baseline: baseline?.bottom,
                legacy: legacy.bottom
            ),
            leadingIcon: mergedOptionalValue(
                full.leadingIcon,
                baseline?.leadingIcon,
                legacy.leadingIcon,
                baselineKnown: baselineKnown
            ),
            lineSpacing: mergedValue(
                full.lineSpacing,
                baseline?.lineSpacing,
                legacy.lineSpacing
            ),
            innerPadding: mergedValue(
                full.innerPadding,
                baseline?.innerPadding,
                legacy.innerPadding
            ),
            outerMargin: mergedValue(
                full.outerMargin,
                baseline?.outerMargin,
                legacy.outerMargin
            ),
            minimumWidth: mergedOptionalValue(
                full.minimumWidth,
                baseline?.minimumWidth,
                legacy.minimumWidth,
                baselineKnown: baselineKnown
            )
        )
        let placements = mergedElementPlacements(
            full: full,
            baseline: baseline,
            legacy: legacy
        )
        if var top = merged.top {
            top.elements = orderedElements(
                in: .top,
                placements: placements,
                fullLine: full.top,
                baselineLine: baseline?.top,
                legacyLine: legacy.top
            )
            merged.top = top
        }
        if var bottom = merged.bottom {
            bottom.elements = orderedElements(
                in: .bottom,
                placements: placements,
                fullLine: full.bottom,
                baselineLine: baseline?.bottom,
                legacyLine: legacy.bottom
            )
            merged.bottom = bottom
        }
        return merged
    }

    private static func mergeLineMetadata(
        _ full: MenuBarLine?,
        baseline: MenuBarLine?,
        legacy: MenuBarLine?
    ) -> MenuBarLine? {
        guard let legacy else {
            guard baseline != nil else {
                // The old build did not add this row; keep a newer row.
                return full
            }
            // The old build deleted a row it could see.
            return nil
        }

        guard let baseline else {
            guard let full else { return legacy }
            return mergeLineMetadata(full, baseline: nil, legacy: legacy)
        }

        if legacy == baseline {
            // The old build did not touch this row; keep the newer row
            // verbatim, including a newer deletion or reorder.
            return full
        }

        guard let full else {
            // Both sides changed the row; the old edit wins.
            return legacy
        }
        return mergeLineMetadata(full, baseline: baseline, legacy: legacy)
    }

    private static func mergeLineMetadata(
        _ full: MenuBarLine,
        baseline: MenuBarLine?,
        legacy: MenuBarLine
    ) -> MenuBarLine {
        let baselineKnown = baseline != nil
        var merged = full
        merged.elements = []
        merged.leadingIcon = mergedOptionalValue(
            full.leadingIcon,
            baseline?.leadingIcon,
            legacy.leadingIcon,
            baselineKnown: baselineKnown
        )
        merged.leadingIconSize = mergedValue(
            full.leadingIconSize,
            baseline?.leadingIconSize,
            legacy.leadingIconSize
        )
        merged.leadingIconColor = mergedOptionalValue(
            full.leadingIconColor,
            baseline?.leadingIconColor,
            legacy.leadingIconColor,
            baselineKnown: baselineKnown
        )
        merged.color = mergedValue(full.color, baseline?.color, legacy.color)
        merged.isBold = mergedValue(full.isBold, baseline?.isBold, legacy.isBold)
        merged.fontSize = mergedOptionalValue(
            full.fontSize,
            baseline?.fontSize,
            legacy.fontSize,
            baselineKnown: baselineKnown
        )
        merged.fontFamily = mergedOptionalValue(
            full.fontFamily,
            baseline?.fontFamily,
            legacy.fontFamily,
            baselineKnown: baselineKnown
        )
        merged.usesMonospacedDigits = mergedValue(
            full.usesMonospacedDigits,
            baseline?.usesMonospacedDigits,
            legacy.usesMonospacedDigits
        )
        merged.alignment = mergedValue(
            full.alignment,
            baseline?.alignment,
            legacy.alignment
        )
        return merged
    }

    private struct ElementPlacement {
        var slot: MenuBarLineSlot
        var element: MenuBarElement
        var movedByLegacy: Bool = false
    }

    private static func indexedPlacements(
        top: MenuBarLine?,
        bottom: MenuBarLine?
    ) -> [UUID: ElementPlacement] {
        let lines: [(slot: MenuBarLineSlot, line: MenuBarLine?)] = [
            (.top, top),
            (.bottom, bottom),
        ]
        var result: [UUID: ElementPlacement] = [:]
        for entry in lines {
            for element in entry.line?.elements ?? [] {
                if result[element.id] == nil {
                    result[element.id] = ElementPlacement(
                        slot: entry.slot,
                        element: element
                    )
                }
            }
        }
        return result
    }

    /// Resolves element identity across both rows. `v1.12.0` can drag an
    /// element to the other row without changing its UUID, so field merging
    /// must use the full element from either row, not only the matching row.
    private static func mergedElementPlacements(
        full: MenuBarLineContent,
        baseline: MenuBarLineContent?,
        legacy: MenuBarLineContent
    ) -> [UUID: ElementPlacement] {
        let fullByID = indexedPlacements(top: full.top, bottom: full.bottom)
        let baselineByID = indexedPlacements(
            top: baseline?.top,
            bottom: baseline?.bottom
        )
        let legacyByID = indexedPlacements(top: legacy.top, bottom: legacy.bottom)
        var result: [UUID: ElementPlacement] = [:]
        for id in Set(fullByID.keys).union(legacyByID.keys) {
            let fullPlacement = fullByID[id]
            let baselinePlacement = baselineByID[id]
            let legacyPlacement = legacyByID[id]

            if let fullPlacement, let legacyPlacement {
                let element = merge(
                    element: fullPlacement.element,
                    baseline: baselinePlacement?.element,
                    legacy: legacyPlacement.element
                )
                let slot: MenuBarLineSlot
                if let baselinePlacement {
                    if legacyPlacement.slot != baselinePlacement.slot {
                        // The old build moved it; layout conflicts use the
                        // old placement.
                        slot = legacyPlacement.slot
                    } else {
                        // The old build did not move it; keep a pending move.
                        slot = fullPlacement.slot
                    }
                } else if legacyPlacement.slot != fullPlacement.slot {
                    // Both are new relative to the last projection; the old
                    // layout still wins.
                    slot = legacyPlacement.slot
                } else {
                    slot = fullPlacement.slot
                }
                let movedByLegacy = baselinePlacement.map {
                    $0.slot != legacyPlacement.slot
                } ?? false
                result[id] = ElementPlacement(
                    slot: slot,
                    element: element,
                    movedByLegacy: movedByLegacy
                )
                continue
            }

            if let fullPlacement {
                if baselinePlacement == nil {
                    // New-only pending element; the old build could not delete
                    // something it never saw.
                    result[id] = fullPlacement
                }
                continue
            }

            guard let legacyPlacement else { continue }
            if let baselinePlacement {
                // Keep an old edit or move when the full state deleted the
                // element; otherwise the full deletion wins.
                if legacyPlacement.element != baselinePlacement.element
                    || legacyPlacement.slot != baselinePlacement.slot {
                    result[id] = ElementPlacement(
                        slot: legacyPlacement.slot,
                        element: legacyPlacement.element,
                        movedByLegacy: legacyPlacement.slot
                            != baselinePlacement.slot
                    )
                }
            } else {
                // The old build added this element.
                result[id] = legacyPlacement
            }
        }
        return result
    }

    private static func orderedElements(
        in slot: MenuBarLineSlot,
        placements: [UUID: ElementPlacement],
        fullLine: MenuBarLine?,
        baselineLine: MenuBarLine?,
        legacyLine: MenuBarLine?
    ) -> [MenuBarElement] {
        var slotPlacements: [UUID: ElementPlacement] = [:]
        for (id, placement) in placements where placement.slot == slot {
            slotPlacements[id] = placement
        }
        guard !slotPlacements.isEmpty else { return [] }

        let fullIDs = fullLine?.elements.map(\.id) ?? []
        let baselineIDs = baselineLine?.elements.map(\.id) ?? []
        let legacyIDs = legacyLine?.elements.map(\.id) ?? []
        // An explicit old reorder, or an old cross-row move into this slot,
        // wins the layout conflict. A plain old add/delete does not reorder
        // the newer elements that remain.
        let oldChangedLayout =
            relativeOrderChanged(baseline: baselineIDs, legacy: legacyIDs)
            || slotPlacements.values.contains { $0.movedByLegacy }

        var orderedIDs: [UUID] = []
        var seen = Set<UUID>()
        func append(_ ids: [UUID]) {
            for id in ids {
                guard slotPlacements[id] != nil,
                      seen.insert(id).inserted else {
                    continue
                }
                orderedIDs.append(id)
            }
        }
        if oldChangedLayout {
            append(legacyIDs)
            append(fullIDs)
        } else {
            append(fullIDs)
            append(legacyIDs)
        }
        for id in slotPlacements.keys.sorted(by: { $0.uuidString < $1.uuidString })
        where !seen.contains(id) {
            orderedIDs.append(id)
        }
        return orderedIDs.compactMap { slotPlacements[$0]?.element }
    }

    private static func merge(
        element full: MenuBarElement,
        baseline: MenuBarElement?,
        legacy: MenuBarElement
    ) -> MenuBarElement {
        let baselineKnown = baseline != nil
        var merged = full
        merged.content = mergedValue(
            full.content,
            baseline?.content,
            legacy.content
        )
        merged.color = mergedOptionalValue(
            full.color,
            baseline?.color,
            legacy.color,
            baselineKnown: baselineKnown
        )
        merged.fontFamily = mergedOptionalValue(
            full.fontFamily,
            baseline?.fontFamily,
            legacy.fontFamily,
            baselineKnown: baselineKnown
        )
        // fontSize, isBold and usesMonospacedDigits are newer-only fields; the
        // old key never carries them, so keep the full values.
        return merged
    }

    private static func mergedValue<T: Equatable>(
        _ full: T,
        _ baseline: T?,
        _ legacy: T
    ) -> T {
        guard let baseline else { return legacy }
        return legacy == baseline ? full : legacy
    }

    private static func mergedOptionalValue<T: Equatable>(
        _ full: T?,
        _ baseline: T?,
        _ legacy: T?,
        baselineKnown: Bool
    ) -> T? {
        guard baselineKnown else { return legacy }
        return legacy == baseline ? full : legacy
    }

    private static func relativeOrderChanged(
        baseline: [UUID],
        legacy: [UUID]
    ) -> Bool {
        let baselineIDs = Set(baseline)
        let legacyIDs = Set(legacy)
        let baselineShared = baseline.filter { legacyIDs.contains($0) }
        let legacyShared = legacy.filter { baselineIDs.contains($0) }
        return baselineShared != legacyShared
    }

    private static func sameInstances(
        _ lhs: MenuBarInstancesConfiguration,
        _ rhs: MenuBarInstancesConfiguration
    ) -> Bool {
        lhs.instances == rhs.instances
    }

    private static func isLegacyStamp(_ version: Int) -> Bool {
        (legacyStampBase...legacyStampUpperBound).contains(version)
    }

    private static func normalizedStamp(_ stamp: Int?) -> Int? {
        guard let stamp, isLegacyStamp(stamp) else { return nil }
        return stamp
    }

    private static func legacyStamp(
        of configuration: MenuBarInstancesConfiguration
    ) -> Int? {
        normalizedStamp(configuration.schemaVersion)
    }

    /// Normalizes a reserved write stamp back to the real schema version.
    /// Also used by settings import before persisting an old export.
    static func withoutLegacyStamp(
        _ configuration: MenuBarInstancesConfiguration
    ) -> MenuBarInstancesConfiguration {
        guard isLegacyStamp(configuration.schemaVersion) else {
            return configuration
        }
        var normalized = configuration
        normalized.schemaVersion = MenuBarInstancesPersistenceState.currentSchemaVersion
        return normalized
    }

    private static func stamped(
        _ projection: MenuBarInstancesConfiguration,
        with stamp: Int?
    ) -> MenuBarInstancesConfiguration {
        guard let stamp else { return projection }
        var stamped = projection
        stamped.schemaVersion = stamp
        return stamped
    }

    private static func nextLegacyStamp(after stamps: [Int?]) -> Int {
        let live = Set(stamps.compactMap { normalizedStamp($0) })
        let highest = live.max()
            ?? (legacyStampBase - 1)
        var candidate = highest < legacyStampUpperBound
            ? highest + 1
            : legacyStampBase
        // At most the handful of in-flight stamps are skipped before a free
        // adjacent revision is found.
        while live.contains(candidate) {
            candidate = candidate < legacyStampUpperBound
                ? candidate + 1
                : legacyStampBase
        }
        return candidate
    }

    private static func indexedByID(
        _ instances: [MenuBarInstance]
    ) -> [UUID: MenuBarInstance] {
        var result: [UUID: MenuBarInstance] = [:]
        for instance in instances {
            result[instance.id] = instance
        }
        return result
    }

    private static func decodeConfiguration(
        _ data: Data?
    ) -> MenuBarInstancesConfiguration? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(MenuBarInstancesConfiguration.self, from: data)
    }

    /// The stored blob decoder is deliberately lenient per instance. That is
    /// safe at the model boundary, but not when deciding that a non-empty old
    /// projection means “the old build deleted everything”. Require a complete
    /// raw-instance array with unique, parseable ids and complete element rows
    /// before trusting edits. A malformed non-empty array must never be read as
    /// a legitimate empty configuration.
    private static func decodeTrustedLegacyConfiguration(
        _ data: Data?
    ) -> MenuBarInstancesConfiguration? {
        guard let data,
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let rawInstances = root["instances"] as? [Any] else {
            return nil
        }
        var rawIDs = Set<UUID>()
        var rawElementCounts: [UUID: (top: Int?, bottom: Int?)] = [:]
        var sanitizedInstances: [Any] = []
        for rawInstance in rawInstances {
            guard var dictionary = rawInstance as? [String: Any],
                  let rawID = dictionary["id"] as? String,
                  let id = UUID(uuidString: rawID),
                  dictionary["name"] is String,
                  dictionary["isEnabled"] is Bool,
                  let rawLayoutMode = dictionary["layoutMode"] as? String,
                  MenuBarLayoutMode(rawValue: rawLayoutMode) != nil,
                  rawIDs.insert(id).inserted else {
                return nil
            }
            let top: Int?
            let bottom: Int?
            do {
                top = try rawLegacyElementCount(dictionary["top"])
                bottom = try rawLegacyElementCount(dictionary["bottom"])
            } catch {
                return nil
            }
            rawElementCounts[id] = (top, bottom)
            // The old key is defined by its flat, v1.12-readable fields.
            // Ignore any nested `content` so an inconsistency cannot override
            // what the old build actually saw.
            dictionary.removeValue(forKey: "content")
            sanitizedInstances.append(dictionary)
        }

        var sanitizedRoot = root
        sanitizedRoot["instances"] = sanitizedInstances
        guard rawInstances.count <= MenuBarInstancesConfiguration.maximumInstances,
              let sanitizedData = try? JSONSerialization.data(
                  withJSONObject: sanitizedRoot
              ),
              let configuration = try? JSONDecoder().decode(
                  MenuBarInstancesConfiguration.self,
                  from: sanitizedData
              ) else {
            return nil
        }
        let decodedIDs = Set(configuration.instances.map(\.id))
        guard rawInstances.count == configuration.instances.count,
              rawIDs == decodedIDs else {
            return nil
        }
        for instance in configuration.instances {
            guard let rawCounts = rawElementCounts[instance.id] else {
                return nil
            }
            let lines = instance.content.lines
            guard rawCounts.top == lines?.top?.elements.count,
                  rawCounts.bottom == lines?.bottom?.elements.count else {
                return nil
            }
        }
        return configuration
    }

    /// Returns `nil` for a missing/null row. Any other shape must contain a
    /// complete `elements` array; v1.12.0 always writes one. An invalid element
    /// would be dropped by the lenient line decoder, so rejecting it here keeps
    /// the complete `v3` snapshot authoritative instead of reading the row as
    /// an explicit clear.
    private static func rawLegacyElementCount(_ raw: Any?) throws -> Int? {
        guard let raw, !(raw is NSNull) else { return nil }
        guard let line = raw as? [String: Any],
              let rawElements = line["elements"] as? [Any],
              rawElements.count <= 32 else {
            throw RawLegacyLineError.invalid
        }
        for rawElement in rawElements {
            guard let element = rawElement as? [String: Any],
                  let rawID = element["id"] as? String,
                  UUID(uuidString: rawID) != nil,
                  let content = element["content"] as? [String: Any],
                  let type = content["type"] as? String else {
                throw RawLegacyLineError.invalid
            }
            switch type {
            case "metric":
                guard let rawMetric = content["metric"] as? String,
                      MenuBarMetricID(rawValue: rawMetric) != nil else {
                    throw RawLegacyLineError.invalid
                }
            case "text":
                guard content["text"] is String else {
                    throw RawLegacyLineError.invalid
                }
            case "icon":
                guard content["icon"] is [String: Any] else {
                    throw RawLegacyLineError.invalid
                }
            default:
                throw RawLegacyLineError.invalid
            }
        }
        return rawElements.count
    }

    private enum RawLegacyLineError: Error {
        case invalid
    }

    private static func decodeState(
        _ data: Data?
    ) -> MenuBarInstancesPersistenceState? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(MenuBarInstancesPersistenceState.self, from: data)
    }

    private static func writeState(
        _ state: MenuBarInstancesPersistenceState,
        to defaults: UserDefaults
    ) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(state) else { return false }
        defaults.set(data, forKey: fullDefaultsKey)
        return true
    }

    private static func writeProjection(
        _ projection: MenuBarInstancesConfiguration,
        to defaults: UserDefaults
    ) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(projection) else { return false }
        defaults.set(data, forKey: legacyDefaultsKey)
        return true
    }
}
