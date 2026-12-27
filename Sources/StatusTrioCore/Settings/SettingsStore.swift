import AppKit
import Combine
import Foundation

@MainActor
final class SettingsStore: ObservableObject {
    /// Authoritative V1 icon configuration. Persisted under
    /// `iconConfigurationDefaultsKey` only by explicit compatibility updates;
    /// the runtime renders from the projection derived from the individual
    /// settings, while legacy tests read and write this value.
    @Published var iconConfiguration: IconConfigurationV1 = .classic {
        didSet {
            guard canPersistIconConfiguration,
                  !isSyncingIconConfiguration,
                  let data = try? IconConfigurationCodec.encode(iconConfiguration) else { return }
            defaults.set(data, forKey: Self.iconConfigurationDefaultsKey)
        }
    }
    @Published var _airPodsIconDeviceAddress: String? {
        didSet { defaults.set(_airPodsIconDeviceAddress, forKey: "airPodsIconDeviceAddress") }
    }
    @Published var _connectedBluetoothIconDeviceAddress: String? {
        didSet { defaults.set(_connectedBluetoothIconDeviceAddress, forKey: "connectedBluetoothIconDeviceAddress") }
    }
    @Published var _refreshesAirPodsBatteryForIcon: Bool = false {
        didSet { defaults.set(_refreshesAirPodsBatteryForIcon, forKey: "refreshesAirPodsBatteryForIcon") }
    }

    @Published var iconConfigurationLoadError: IconConfigurationCodecError?
    var canPersistIconConfiguration = false
    var isSyncingIconConfiguration = false

    /// Versioned primary/fallback plugin bindings for the three icon slots.
    /// This is the runtime source of truth for what each slot draws; the
    /// individual `@Published` source settings below remain the settings-surface
    /// projection used by previews, legacy imports and migration.
    @Published var iconSlotBindings: IconSlotBindingsV1 = .classic {
        didSet {
            guard canPersistIconSlotBindings, !isSyncingIconSlotBindings,
                  let data = try? IconSlotBindingsCodec.encode(iconSlotBindings) else { return }
            defaults.set(data, forKey: Self.iconSlotBindingsDefaultsKey)
        }
    }
    @Published var iconSlotBindingsLoadError: IconSlotBindingsCodecError?
    var canPersistIconSlotBindings = false
    var isSyncingIconSlotBindings = false

    /// Explicitly enabled local icon package directories. Paths are not
    /// transferable settings; a package only becomes visible after the user
    /// enables its directory.
    static let localIconPluginDirectoriesDefaultsKey = "localIconPluginDirectories.v1"
    @Published var localIconPluginDirectories: [String] = [] {
        didSet {
            defaults.set(localIconPluginDirectories, forKey: Self.localIconPluginDirectoriesDefaultsKey)
        }
    }

    /// User-defined menu-bar instances (menu-bar only; never affects the Dock).
    /// `v1` stays a `v1.12.0`-readable text projection; `v3` owns the complete
    /// configuration, including ring instances and newer style fields.
    static let menuBarInstancesDefaultsKey = MenuBarInstancesPersistence.legacyDefaultsKey
    static let menuBarInstancesV3DefaultsKey = MenuBarInstancesPersistence.fullDefaultsKey
    @Published var menuBarInstances: MenuBarInstancesConfiguration = .empty {
        didSet {
            MenuBarInstancesPersistence.save(menuBarInstances, to: defaults)
            pruneMenuBarGroups(against: menuBarInstances.instances)
        }
    }

    func updateMenuBarInstance(_ instance: MenuBarInstance) {
        let previous = menuBarInstances.instances.first { $0.id == instance.id }
        var config = menuBarInstances
        if let index = config.instances.firstIndex(where: { $0.id == instance.id }) {
            config.instances[index] = instance
        } else {
            config.instances.append(instance)
        }
        let next = config.validated().config
        guard next != menuBarInstances else { return }
        menuBarInstances = next

        let isNewOrdinaryInstance = previous == nil && instance.presetID == nil
        let isFirstBuiltInEnable = instance.presetID != nil
            && instance.isEnabled
            && !(previous?.isEnabled ?? false)
        guard isNewOrdinaryInstance || isFirstBuiltInEnable,
              menuBarInstances.instances.contains(where: { $0.id == instance.id }),
              menuBarGroups.group(containingInstance: instance.id) == nil,
              !menuBarGroups.explicitlyIndependentInstanceIDs.contains(instance.id)
        else { return }
        if menuBarGroups.autoJoinDefaultGroup {
            _ = setMenuBarInstanceGroup(instance.id, groupID: MenuBarGroup.defaultID)
        } else {
            _ = setMenuBarInstanceGroup(instance.id, groupID: nil)
        }
    }

    func deleteMenuBarInstance(id: UUID) {
        guard !menuBarInstances.instances.contains(where: { $0.id == id && $0.isBuiltInPreset }) else {
            return
        }
        var config = menuBarInstances
        config.instances.removeAll { $0.id == id }
        menuBarInstances = config.validated().config
    }

    func moveMenuBarInstance(from source: Int, to destination: Int) {
        var config = menuBarInstances
        guard config.instances.indices.contains(source) else { return }
        let item = config.instances.remove(at: source)
        let index = min(max(0, destination), config.instances.count)
        config.instances.insert(item, at: index)
        menuBarInstances = config.validated().config
    }

    /// Merged menu-bar items (issue #454). Groups reference instances by id and
    /// never own their configuration. Store mutations and imports normalize
    /// against the live instance list so stale members cannot survive an
    /// import or a replaced instance configuration.
    @Published var menuBarGroups: MenuBarGroupsConfiguration = .empty {
        didSet {
            let normalized = normalizedMenuBarGroups(menuBarGroups)
            guard normalized == menuBarGroups else {
                menuBarGroups = normalized
                return
            }
            MenuBarGroupsPersistence.save(menuBarGroups, to: defaults)
        }
    }

    private var liveMenuBarInstanceIDs: Set<UUID> {
        Set(menuBarInstances.instances.map(\.id))
    }

    private func normalizedMenuBarGroups(
        _ config: MenuBarGroupsConfiguration
    ) -> MenuBarGroupsConfiguration {
        config.validated(liveInstanceIDs: liveMenuBarInstanceIDs).config
    }

    /// Appends an empty group and returns it. An empty group claims no status
    /// item, so this never puts an invisible slot in the menu bar.
    @discardableResult
    func addMenuBarGroup(name: String? = nil) -> MenuBarGroup? {
        var config = normalizedMenuBarGroups(menuBarGroups)
        let customCount = config.groups.filter { $0.id != MenuBarGroup.defaultID }.count
        guard customCount < MenuBarGroupsConfiguration.maximumGroups else { return nil }
        let group = MenuBarGroup(name: name ?? "", members: [])
        config.groups.append(group)
        menuBarGroups = normalizedMenuBarGroups(config)
        return menuBarGroups.group(id: group.id)
    }

    func updateMenuBarGroup(_ group: MenuBarGroup) {
        var config = normalizedMenuBarGroups(menuBarGroups)
        var updated = group
        if updated.id == MenuBarGroup.defaultID {
            updated.isEnabled = true
        }
        if let index = config.groups.firstIndex(where: { $0.id == updated.id }) {
            config.groups[index] = updated
        } else {
            let customCount = config.groups.filter { $0.id != MenuBarGroup.defaultID }.count
            guard customCount < MenuBarGroupsConfiguration.maximumGroups else { return }
            config.groups.append(updated)
        }
        let next = normalizedMenuBarGroups(config)
        guard next != menuBarGroups else { return }
        menuBarGroups = next
    }

    /// Dissolving a group never touches its members: they simply become their
    /// own explicitly independent status items again. The default group cannot
    /// be deleted.
    func deleteMenuBarGroup(id: UUID) {
        guard id != MenuBarGroup.defaultID else { return }
        var config = normalizedMenuBarGroups(menuBarGroups)
        guard let index = config.groups.firstIndex(where: { $0.id == id }) else { return }
        let removedInstanceIDs = config.groups[index].members.compactMap(\.instanceID)
        config.groups.remove(at: index)
        let liveIDs = liveMenuBarInstanceIDs
        config.explicitlyIndependentInstanceIDs.formUnion(
            removedInstanceIDs.filter { liveIDs.contains($0) }
        )
        let next = normalizedMenuBarGroups(config)
        guard next != menuBarGroups else { return }
        menuBarGroups = next
    }

    /// Assigns an instance to a group, or `nil` to make the standalone choice
    /// explicit. Moving into any group clears an earlier standalone choice.
    @discardableResult
    func setMenuBarInstanceGroup(_ instanceID: UUID, groupID: UUID?) -> Bool {
        var config = normalizedMenuBarGroups(menuBarGroups)
        let result = applyMenuBarInstanceAssignment(
            instanceID,
            to: groupID,
            in: &config
        )
        guard result.success else { return false }
        let next = normalizedMenuBarGroups(config)
        if next != menuBarGroups {
            menuBarGroups = next
        }
        return true
    }

    /// Toggles automatic membership for newly created ordinary instances.
    /// Choosing to add existing instances overrides earlier standalone marks
    /// for ungrouped instances while leaving custom-group members untouched.
    func setAutoJoinDefaultGroup(_ enabled: Bool, applyToExisting: Bool) {
        var config = normalizedMenuBarGroups(menuBarGroups)
        config.autoJoinDefaultGroup = enabled
        config.hasPromptedForAutoJoin = true

        if enabled, applyToExisting {
            var grouped = config.groupedInstanceIDs
            if let defaultIndex = config.groups.firstIndex(
                where: { $0.id == MenuBarGroup.defaultID }
            ) {
                for instance in menuBarInstances.instances {
                    guard !grouped.contains(instance.id) else { continue }
                    guard config.groups[defaultIndex].members.count
                        < MenuBarGroupsConfiguration.maximumDefaultMembers else {
                        break
                    }
                    config.groups[defaultIndex].members.append(.instance(instance.id))
                    config.explicitlyIndependentInstanceIDs.remove(instance.id)
                    grouped.insert(instance.id)
                }
            }
        } else if !enabled, applyToExisting,
                  let defaultIndex = config.groups.firstIndex(
                    where: { $0.id == MenuBarGroup.defaultID }
                  ) {
            let removedIDs = config.groups[defaultIndex].members.compactMap(\.instanceID)
            config.groups[defaultIndex].members.removeAll { $0.instanceID != nil }
            let liveIDs = liveMenuBarInstanceIDs
            config.explicitlyIndependentInstanceIDs.formUnion(
                removedIDs.filter { liveIDs.contains($0) }
            )
        }

        let next = normalizedMenuBarGroups(config)
        guard next != menuBarGroups else { return }
        menuBarGroups = next
    }

    /// Reconciles instances that were added by a preset seeder after the
    /// first-enable prompt. Ring icon presets and menu-bar presets share the
    /// same instance store, so both kinds must be considered here.
    func applyAutoJoinToUnassignedInstances() {
        applyAutoJoinToUnassignedInstances(
            instanceIDs: Set(menuBarInstances.instances.map(\.id))
        )
    }

    /// Applies auto-join only to instances created or adopted by the current
    /// seeding operation. Existing unassigned instances must stay untouched
    /// when the user chose "new instances only".
    func applyAutoJoinToUnassignedInstances(instanceIDs: Set<UUID>) {
        guard menuBarGroups.autoJoinDefaultGroup else { return }
        var config = normalizedMenuBarGroups(menuBarGroups)
        guard let defaultIndex = config.groups.firstIndex(where: { $0.id == MenuBarGroup.defaultID }) else { return }
        var grouped = config.groupedInstanceIDs
        var changed = false
        for instance in menuBarInstances.instances {
            guard instanceIDs.contains(instance.id),
                  !grouped.contains(instance.id),
                  !config.explicitlyIndependentInstanceIDs.contains(instance.id),
                  config.groups[defaultIndex].members.count < MenuBarGroupsConfiguration.maximumDefaultMembers else { break }
            config.groups[defaultIndex].members.append(.instance(instance.id))
            grouped.insert(instance.id)
            changed = true
        }
        guard changed else { return }
        menuBarGroups = normalizedMenuBarGroups(config)
    }

    /// Moves a member into `groupID` (at the end), taking it out of whatever
    /// group it belonged to. A member can only ever be in one group. A full
    /// target rejects the move without removing the member from its old group.
    @discardableResult
    func addMenuBarGroupMember(_ member: MenuBarGroupMember, to groupID: UUID) -> Bool {
        if member == .mainIcon {
            guard groupID == MenuBarGroup.defaultID else { return false }
            var config = normalizedMenuBarGroups(menuBarGroups)
            guard let index = config.groups.firstIndex(where: { $0.id == groupID }),
                  !config.groups[index].members.contains(.mainIcon) else {
                return false
            }
            config.groups[index].members.insert(.mainIcon, at: 0)
            let next = normalizedMenuBarGroups(config)
            guard next != menuBarGroups else { return false }
            menuBarGroups = next
            return true
        }

        guard let id = member.instanceID else { return false }
        var config = normalizedMenuBarGroups(menuBarGroups)
        let result = applyMenuBarInstanceAssignment(id, to: groupID, in: &config)
        guard result.success, result.changed else { return false }
        let next = normalizedMenuBarGroups(config)
        guard next != menuBarGroups else { return false }
        menuBarGroups = next
        return true
    }

    /// Pulls an instance out of its group and records the standalone choice.
    /// The main icon cannot leave the default group.
    @discardableResult
    func removeMenuBarGroupMember(_ member: MenuBarGroupMember) -> Bool {
        guard let id = member.instanceID else { return false }
        var config = normalizedMenuBarGroups(menuBarGroups)
        let result = applyMenuBarInstanceAssignment(id, to: nil, in: &config)
        guard result.success else { return false }
        let next = normalizedMenuBarGroups(config)
        if next != menuBarGroups {
            menuBarGroups = next
        }
        return true
    }

    /// Drag-and-drop ordering: move `member` to `position` inside its group.
    ///
    /// `position` is the index of the row it was dropped on, counted before the
    /// move; removing the source first shifts every later index down by one, so
    /// a forward move subtracts one to land where the user dropped it.
    func moveMenuBarGroupMember(
        _ member: MenuBarGroupMember,
        toPosition position: Int,
        in groupID: UUID
    ) {
        var config = normalizedMenuBarGroups(menuBarGroups)
        guard let index = config.groups.firstIndex(where: { $0.id == groupID }) else { return }
        var members = config.groups[index].members
        guard let source = members.firstIndex(of: member) else { return }
        members.remove(at: source)
        let target = source < position ? position - 1 : position
        members.insert(member, at: min(max(0, target), members.count))
        config.groups[index].members = members
        let next = normalizedMenuBarGroups(config)
        guard next != menuBarGroups else { return }
        menuBarGroups = next
    }

    func moveMenuBarGroupMember(in groupID: UUID, from source: Int, to destination: Int) {
        var config = normalizedMenuBarGroups(menuBarGroups)
        guard let index = config.groups.firstIndex(where: { $0.id == groupID }),
              config.groups[index].members.indices.contains(source) else { return }
        let member = config.groups[index].members.remove(at: source)
        let target = min(max(0, destination), config.groups[index].members.count)
        config.groups[index].members.insert(member, at: target)
        menuBarGroups = normalizedMenuBarGroups(config)
    }

    /// Removes members whose instance no longer exists. Called after an
    /// instance is deleted or replaced so a group never holds a dangling id.
    func pruneMenuBarGroups(against instances: [MenuBarInstance]) {
        let liveIDs = Set(instances.map(\.id))
        let next = menuBarGroups.validated(liveInstanceIDs: liveIDs).config
        guard next != menuBarGroups else { return }
        menuBarGroups = next
    }

    private func applyMenuBarInstanceAssignment(
        _ instanceID: UUID,
        to groupID: UUID?,
        in config: inout MenuBarGroupsConfiguration
    ) -> (success: Bool, changed: Bool) {
        guard liveMenuBarInstanceIDs.contains(instanceID) else {
            return (false, false)
        }
        let currentGroupID = config.groups.first {
            $0.members.contains(.instance(instanceID))
        }?.id

        if let groupID {
            guard let targetIndex = config.groups.firstIndex(where: { $0.id == groupID }) else {
                return (false, false)
            }
            if currentGroupID == groupID {
                let changed = config.explicitlyIndependentInstanceIDs.remove(instanceID) != nil
                return (true, changed)
            }
            let target = config.groups[targetIndex]
            let capacity = target.id == MenuBarGroup.defaultID
                ? MenuBarGroupsConfiguration.maximumDefaultMembers
                : MenuBarGroupsConfiguration.maximumMembersPerGroup
            guard target.members.count < capacity else {
                return (false, false)
            }
            for index in config.groups.indices {
                config.groups[index].members.removeAll { $0 == .instance(instanceID) }
            }
            config.groups[targetIndex].members.append(.instance(instanceID))
            config.explicitlyIndependentInstanceIDs.remove(instanceID)
            return (true, true)
        }

        var changed = false
        for index in config.groups.indices {
            let before = config.groups[index].members.count
            config.groups[index].members.removeAll { $0 == .instance(instanceID) }
            if config.groups[index].members.count != before {
                changed = true
            }
        }
        if config.explicitlyIndependentInstanceIDs.insert(instanceID).inserted {
            changed = true
        }
        return (true, changed)
    }

    static let hasCompletedIconGuideOnboardingDefaultsKey = "hasCompletedIconGuideOnboarding.v1"
    static let hasSeenIconGuideDefaultsKey = "hasSeenIconGuide"
    static let sharesAnonymousAnalyticsDefaultsKey = "sharesAnonymousAnalytics"
    static let telemetryConsentVersionDefaultsKey = "telemetryConsentVersion"
    static let statusPanelShortcutDefaultsKey = "statusPanelShortcut.v1"
    private static let sparkleHasLaunchedBeforeDefaultsKey = "SUHasLaunchedBefore"

    static let iconSizeRange: ClosedRange<Double> = 16...36
    static let defaultIconSize: Double = 24
    static let iconSizeDefaultsKey = "menuBarIconSize"
    static let defaultRingShape: IconRingShape = .circle
    static let ringShapeDefaultsKey = "ringShape"

    static let batteryCriticalThresholdRange: ClosedRange<Double> = 0...100
    /// The battery level at which the automation (#246) switches Low Power Mode
    /// on. Kept separate from the critical colour threshold: the colour marks a
    /// genuinely low battery, while the automation threshold may be much higher
    /// (for example 90%) without turning the icon red at 90%.
    static let autoLowPowerThresholdRange: ClosedRange<Double> = 0...100
    static let defaultAutoLowPowerThreshold: Double = 20
    /// The level at which the automation (#423) switches Low Power Mode back
    /// off. Independent of the auto-enable threshold above: charging to 80%
    /// and dropping to 20% are two different intents, and reusing one number
    /// would let either automation undo the other the moment they crossed.
    static let lowPowerAutoDisableThresholdRange: ClosedRange<Double> = 0...100
    static let defaultLowPowerAutoDisableThreshold: Double = 50
    static let defaultBatteryCriticalThreshold: Double = 20
    /// The ring closes at the level the user picks. The floor keeps the arc a
    /// usable fraction of the circle instead of a hairline at 1%.
    static let batteryFullThresholdRange: ClosedRange<Double> = 50...100
    static let defaultBatteryFullThreshold: Double = Double(BatteryIconOptions.defaultFullThreshold)
    /// The charge limit the user cancels Charge to Full Now back to.
    /// macOS does not report the pre-override limit while its temporary
    /// override runs, so cancelling writes this explicit value back.
    static let chargeToFullRestoreLimitRange: ClosedRange<Double> = 80...95
    static let defaultChargeToFullRestoreLimit: Double = 95
    static let chargeToFullRestoreLimitDefaultsKey = "chargeToFullRestoreLimit"
    static let batterySymbolScaleRange: ClosedRange<Double> = 0.9...1.2
    static let defaultBatterySymbolScale: Double = 1
    static let showsBatteryPercentageDefaultsKey = "showsBatteryPercentage"
    static let showsBatteryPowerFlowDefaultsKey = "showsBatteryPowerFlow"
    static let showsBatteryPowerInfoBarDefaultsKey = "showsBatteryPowerInfoBar"
    // Per-button visibility inside the panel's keep-awake section. Display-only
    // preferences (intentionally not part of the settings transfer document).
    static let showsKeepScreenButtonDefaultsKey = "showsKeepScreenButton"
    static let showsLidSleepButtonDefaultsKey = "showsLidSleepButton"
    /// The single ordered list of every quick action, shown and hidden alike
    /// (#395). Settings draws this one list: a checkbox decides whether the
    /// action is in the status panel, dragging rearranges the list. Keeping the
    /// hidden actions in the same order is what lets unchecking and rechecking
    /// restore an action where the user left it. Intentionally not part of the
    /// settings transfer document (it is layout, like the panel section order).
    static let quickActionOrderDefaultsKey = "quickActionOrder"
    /// The enabled subset of `quickActionOrder`, in list order. This is what the
    /// status panel draws. The two legacy keep-awake switches above are read
    /// once as a migration input and kept as computed bridges for the
    /// dev-profile/semantic paths.
    static let quickActionIDsDefaultsKey = "quickActionIDs"
    /// Raw value of `QuickActionColumns`: four (shipped) or five tiles per row.
    /// Missing or unknown values fall back to four, so a downgrade or a
    /// corrupted default keeps the established grid.
    static let quickActionColumnsDefaultsKey = "quickActionColumns"
    static let quickActionTileHeightDefaultsKey = "quickActionTileHeight"
    /// Whether the dark-mode quick action keeps the system's Automatic
    /// appearance policy and only overrides the rendered theme temporarily
    /// (#439), like Control Center.
    static let appearanceToggleKeepsAutomaticDefaultsKey = "appearanceToggleKeepsAutomatic"
    /// Whether cleaning the keyboard also swallows pointer input, so wiping the
    /// trackpad cannot click or scroll anything (#449).
    static let cleanKeyboardBlocksPointerDefaultsKey = "cleanKeyboardBlocksPointer"
    /// Records which quick-action migration ran. Version 2 introduces the full
    /// ordered list; a stored list is authoritative whatever the value is.
    static let quickActionConfigurationVersionDefaultsKey = "quickActionConfigurationVersion"
    static let quickActionConfigurationVersion = 2
    static let allowLidSleepOnBatteryDefaultsKey = "allowLidSleepOnBattery"
    static let autoDisableLidSleepOnLowBatteryDefaultsKey = "autoDisableLidSleepOnLowBattery"
    static let turnsOffBuiltinDisplayOnLidCloseDefaultsKey = "turnsOffBuiltinDisplayOnLidClose"
    static let showsHighEnergyAppsDefaultsKey = "showsHighEnergyApps"
    static let highEnergyAppsRefreshIntervalDefaultsKey = "highEnergyAppsRefreshIntervalSeconds"
    static let highEnergyAppsRefreshIntervalRange: ClosedRange<Double> = 5...60
    static let defaultHighEnergyAppsRefreshIntervalSeconds: Double = 10
    static let showsChargeToFullNowButtonDefaultsKey = "showsChargeToFullNowButton"
    static let enablesChargeToFullCancelDefaultsKey = "enablesChargeToFullCancel"
    static let showsLegacyChargeToFullButtonDefaultsKey = "showsLegacyChargeToFullButton"
    static let legacySleepPolicyDefaultsKey = "legacySleepPolicy"
    static let showsBatteryPowerModeButtonsDefaultsKey = "showsBatteryPowerModeButtons"
    static let showsChargingIndicatorDefaultsKey = "showsChargingIndicator"
    /// Legacy single-surface preference retained only for migration.
    static let showsChargingEffectDefaultsKey = "showsChargingEffect"
    static let showsMenuBarChargingEffectDefaultsKey = "showsMenuBarChargingEffect"
    static let showsDockChargingEffectDefaultsKey = "showsDockChargingEffect"
    static let showsChargingBoltHeartbeatDefaultsKey = "showsChargingBoltHeartbeat"
    static let batterySplitGapProgressDefaultsKey = "batterySplitGapProgress"
    static let batteryConnectedIndicatorDefaultsKey = "batteryConnectedIndicator"
    /// Legacy boolean replaced by `batteryConnectedIndicator`; read once for
    /// migration and never written again (#195).
    static let showsPercentageWhenConnectedDefaultsKey = "showsPercentageWhenConnected"
    // #315: per-power-state top markers.
    static let batteryOnBatteryMarkerDefaultsKey = "batteryOnBatteryMarker"
    static let batteryChargingMarkerDefaultsKey = "batteryChargingMarker"
    static let batteryConnectedMarkerDefaultsKey = "batteryConnectedMarker"
    static let batteryNoBatteryMarkerDefaultsKey = "batteryNoBatteryMarker"
    static let usesBatteryStatusColorsDefaultsKey = "usesBatteryStatusColors"
    static let simulatesNoBatteryDefaultsKey = "simulatesNoBattery"
    static let monochromeChargingRingDefaultsKey = "monochromeChargingRing"
    static let batteryStatusColorsDischargingDefaultsKey = "batteryStatusColors.discharging"
    static let batteryStatusColorsChargingDefaultsKey = "batteryStatusColors.charging"
    static let batteryStatusColorsConnectedDefaultsKey = "batteryStatusColors.connected"
    static let batteryStatusColorsLowPowerDefaultsKey = "batteryStatusColors.lowPower"
    static let batteryStatusColorsHighPowerDefaultsKey = "batteryStatusColors.highPower"
    static let batteryStatusColorsCriticalDefaultsKey = "batteryStatusColors.critical"
    static let batteryCriticalThresholdDefaultsKey = "batteryCriticalThreshold"
    static let autoLowPowerThresholdDefaultsKey = "autoLowPowerThreshold"
    static let lowPowerAutoDisableThresholdDefaultsKey = "lowPowerAutoDisableThreshold"
    static let batteryFullThresholdDefaultsKey = "batteryFullThreshold"
    static let batterySymbolScaleDefaultsKey = "batterySymbolScale"
    static let showsWiFiIconForEthernetDefaultsKey = "showsWiFiIconForEthernet"
    static let showsWiFiIconForHotspotDefaultsKey = "showsWiFiIconForHotspot"
    static let showsWiFiIconForTemporaryConnectionDefaultsKey = "showsWiFiIconForTemporaryConnection"
    static let showsWiFiIconForInternetSharingDefaultsKey = "showsWiFiIconForInternetSharing"
    /// Draws the private LAN address on the network row's second line. Off by
    /// default: the address is a diagnostic, not something every panel needs.
    static let showsLocalIPAddressDefaultsKey = "showsLocalIPAddress"
    /// Whether the Spatial Audio group is shown on the volume panel's AirPods
    /// output row. On by default; AirPods-only.
    static let showsSpatialAudioControlsDefaultsKey = "showsSpatialAudioControls"
    /// Whether the Conversation Awareness group is shown on the volume panel's
    /// AirPods output row. On by default; AirPods-only.
    static let showsConversationAwarenessControlsDefaultsKey = "showsConversationAwarenessControls"
    /// Migration-only: the old single switch, now split into the two above.
    static let showsInlineAirPodsControlsDefaultsKey = "showsInlineAirPodsControls"
    /// Migration-only: superseded by `connectionCenterSource`. Read once at
    /// launch, then removed so it can never override a later selection.
    static let showsBatteryPercentageInConnectionSlotDefaultsKey = "showsBatteryPercentageInConnectionSlot"
    /// Keeps stored/imported custom centre icons limited to the kinds the icon
    /// renderer can draw in the centre slot. Assets have no file URL there, so
    /// they stay menu-bar-only and a stale value falls back to the network.
    static func drawableCenterCustomIcon(_ icon: MenuBarIconSpec) -> MenuBarIconSpec? {
        switch icon.source {
        case .sfSymbol, .character, .emoji: icon
        case .asset: nil
        }
    }

    /// Raw value of `ConnectionCenterSource`. Missing or unknown values decode
    /// to `.network`, so a downgrade or corrupted default never changes the
    /// shipped icon behaviour.
    static let connectionCenterSourceDefaultsKey = "connectionCenterSource"
    /// Which hardware-monitor metric the `.hardwareMetric` centre source draws.
    /// Kept beside `connectionCenterSource` so the concrete metric can change
    /// without touching the source enum, mirroring `bottomIndicatorMetric`.
    static let defaultConnectionCenterMetric: HardwareMonitorMetric = .cpuUsage
    static let connectionCenterMetricDefaultsKey = "connectionCenterMetric"
    /// JSON-encoded `MenuBarIconSpec` drawn when the centre source is
    /// `.customIcon`. Missing or undecodable values fall back to the network
    /// glyph, so a downgrade or corruption never leaves the slot blank.
    static let connectionCenterCustomIconDefaultsKey = "connectionCenterCustomIcon"
    /// Raw value of `InputSourceMarkerStyle`. Missing or unknown values decode
    /// to `.systemIcon`, so the Apple Pinyin 简/繁 marker stays opt-in and a
    /// downgrade never changes the shipped icon behaviour.
    static let inputSourceMarkerStyleDefaultsKey = "inputSourceMarkerStyle"
    /// Raw value of `InputSourceCaseDisplay`. Missing or unknown values decode
    /// to `.follow`, keeping the #279 Caps Lock / Shift behaviour by default.
    static let inputSourceCaseDisplayDefaultsKey = "inputSourceCaseDisplay"
    /// Raw value of `PanelBackgroundStyle`. Missing or unknown values derive
    /// from the running OS, and a stored `.liquidGlass` on macOS < 26 resolves
    /// to `.classicMaterial` so a downgrade never selects an unavailable
    /// background (issue #233).
    static let panelBackgroundStyleDefaultsKey = "panelBackgroundStyle"
    static let panelLiquidGlassTranslucencyDefaultsKey = "panelLiquidGlassTranslucency"
    static let panelLiquidGlassUsesSystemTranslucencyDefaultsKey = "panelLiquidGlassUsesSystemTranslucency"
    static let panelLiquidGlassUsesAccentTintDefaultsKey = "panelLiquidGlassUsesAccentTint"
    static let panelLiquidGlassLayoutDefaultsKey = "panelLiquidGlassLayout"

    /// Raw value of `PanelOpenAnimation`. Missing or unknown values fall back
    /// to the historical short fade.
    static let panelOpenAnimationDefaultsKey = "panelOpenAnimation"
    /// Colour selection for the status panel's level sliders (volume,
    /// brightness, microphone). Defaults to `.automatic` (label colour: white on
    /// a dark panel, black on a light one); stored as a hand-parseable string (#359).
    static let panelLevelSliderColorDefaultsKey = "panelLevelSliderColor"
    /// When true, the volume and microphone rows draw their capsules with the
    /// taller brightness-style geometry instead of the slim compact track (#368).
    static let panelLevelSliderMatchesBrightnessThicknessDefaultsKey =
        "panelLevelSliderMatchesBrightnessThickness"
    static let prioritizesNetworkErrorsDefaultsKey = "prioritizesNetworkErrors"
    /// Migration-only keys from the split middle-slot settings.
    static let prioritizesNetworkErrorsOverInputSourceDefaultsKey = "prioritizesNetworkErrorsOverInputSource"
    static let replacesNetworkIconWithBluetoothAudioDefaultsKey = "replacesNetworkIconWithBluetoothAudio"
    static let bluetoothIconColorDefaultsKey = "bluetoothIconColor"
    static let usesBluetoothAudioVolumeColorDefaultsKey = "usesBluetoothAudioVolumeColor"
    static let bluetoothVolumeColorDefaultsKey = "bluetoothVolumeColor"
    static let prioritizesNetworkErrorsOverBluetoothAudioDefaultsKey = "prioritizesNetworkErrorsOverBluetoothAudio"
    static let showsBluetoothBatteryLevelsDefaultsKey = "showsBluetoothBatteryLevels"
    static let showsWiFiPowerControlDefaultsKey = "showsWiFiPowerControl"
    static let confirmsWiFiPowerOffDefaultsKey = "confirmsWiFiPowerOff"
    static let showsBluetoothPowerControlDefaultsKey = "showsBluetoothPowerControl"
    static let controlsLowPowerModeDefaultsKey = "controlsLowPowerMode"
    static let autoEnablesLowPowerModeDefaultsKey = "autoEnablesLowPowerMode"
    static let autoDisablesLowPowerModeAtThresholdDefaultsKey = "autoDisablesLowPowerModeAtThreshold"
    static let showsNearbyBluetoothBatteryDevicesDefaultsKey = "showsNearbyBluetoothBatteryDevices"
    static let showsMobileDeviceBatteryLevelsDefaultsKey = "showsMobileDeviceBatteryLevels"
    static let showsAppleDevicesAndBatteryDefaultsKey = "showsAppleDevicesAndBattery"
    static let refreshesAppleBatteriesInBackgroundDefaultsKey = "refreshesAppleBatteriesInBackground"
    static let appleBatteryRefreshIntervalMinutesDefaultsKey = "appleBatteryRefreshIntervalMinutes"
    static let appleBatteryRefreshIntervalMinutesRange = 1...10
    static let defaultAppleBatteryRefreshIntervalMinutes = 1
    static let appleDeviceSelectionsDefaultsKey = "appleDeviceSelections"
    static let appleDeviceSettingsMigrationVersionDefaultsKey = "appleDeviceSettingsMigrationVersion"
    static let archivedLegacyNearbyBLESelectionsDefaultsKey = "archivedLegacyNearbyBLESelections"
    static let trustedAppleDeviceMetadataDefaultsKey = "trustedAppleDeviceMetadata.v1"
    static let showsBluetoothListeningModeDefaultsKey = "showsBluetoothListeningMode"
    static let previewsBluetoothListeningModeDefaultsKey = "previewsBluetoothListeningMode"
    static let bluetoothListeningModePreviewDeviceNameDefaultsKey = "bluetoothListeningModePreviewDeviceName"
    static let bluetoothListeningModePreviewDeviceCountDefaultsKey = "bluetoothListeningModePreviewDeviceCount"
    static let bluetoothListeningModePreviewLanguageDefaultsKey = "bluetoothListeningModePreviewLanguage"
    static let bluetoothListeningModePreviewDeviceCountRange: ClosedRange<Int> = 0...3
    static let defaultBluetoothListeningModePreviewDeviceCount = 2
    static let statusCenterSymbolScaleRange: ClosedRange<Double> = 1.0...1.8
    static let defaultStatusCenterSymbolScale: Double = 1.6
    static let bluetoothSymbolScaleRange = statusCenterSymbolScaleRange
    static let defaultBluetoothSymbolScale = defaultStatusCenterSymbolScale
    static let bluetoothSymbolScaleDefaultsKey = "bluetoothSymbolScale"
    static let bluetoothAudioIconChoiceDefaultsKey = "bluetoothAudioIconChoice"
    static let wifiSymbolScaleRange = statusCenterSymbolScaleRange
    static let defaultWifiSymbolScale = defaultStatusCenterSymbolScale
    static let wifiSymbolScaleDefaultsKey = "wifiSymbolScale"
    static let outerRingContentDefaultsKey = "outerRingContent"
    static let airPodsRingUsesDualRingDefaultsKey = "airPodsRingUsesDualRing"
    static let showsAirPodsTopSymbolInRingDefaultsKey = "showsAirPodsTopSymbolInRing"
    static let airPodsRingFallbackDefaultsKey = "airPodsRingFallback"
    static let airPodsLeftArcColorDefaultsKey = "airPodsLeftArcColor"
    static let airPodsRightArcColorDefaultsKey = "airPodsRightArcColor"
    static let airPodsSingleArcColorDefaultsKey = "airPodsSingleArcColor"
    static let hardwareRingConfigurationDefaultsKey = "hardwareRingConfigurationV1"
    static let hardwareMonitorMetricColorsDefaultsKey = "hardwareMonitorMetricColorsV1"
    static let hardwareDiskRingColorDefaultsKey = "hardwareDiskRingColorV1"
    static let hardwareDownloadCapMbpsDefaultsKey = "hardwareDownloadCapMbps"
    static let hardwareUploadCapMbpsDefaultsKey = "hardwareUploadCapMbps"
    static let hardwareSpeedUnitStyleDefaultsKey = "hardwareSpeedUnitStyleV1"
    static let hardwareBackgroundHistoryEnabledDefaultsKey = "hardwareBackgroundHistoryEnabled"
    /// Clamps slider input instead of rejecting values that are not on an
    /// old discrete option list.
    static func clamped(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    static let hardwarePanelRefreshSecondsDefaultsKey = "hardwarePanelRefreshSeconds"
    static let hardwareCPUUsageRefreshSecondsDefaultsKey = "hardwareCPUUsageRefreshSeconds"
    static let hardwareGPUUsageRefreshSecondsDefaultsKey = "hardwareGPUUsageRefreshSeconds"
    static let hardwareMemoryRefreshSecondsDefaultsKey = "hardwareMemoryRefreshSeconds"
    static let hardwareNetworkRefreshSecondsDefaultsKey = "hardwareNetworkRefreshSeconds"
    static let hardwareTemperatureRefreshSecondsDefaultsKey = "hardwareTemperatureRefreshSeconds"
    static let hardwareDiskRefreshSecondsDefaultsKey = "hardwareDiskRefreshSeconds"
    static let hardwareCPUFrequencyRefreshSecondsDefaultsKey = "hardwareCPUFrequencyRefreshSeconds"
    static let hardwareDiskCapacityRefreshSecondsDefaultsKey = "hardwareDiskCapacityRefreshSeconds"
    static let hardwareCPUUsageForegroundRefreshSecondsDefaultsKey = "hardwareCPUUsageForegroundRefreshSeconds"
    static let hardwareCPUUsageBackgroundRefreshSecondsDefaultsKey = "hardwareCPUUsageBackgroundRefreshSeconds"
    static let hardwareCPUFrequencyForegroundRefreshSecondsDefaultsKey = "hardwareCPUFrequencyForegroundRefreshSeconds"
    static let hardwareCPUFrequencyBackgroundRefreshSecondsDefaultsKey = "hardwareCPUFrequencyBackgroundRefreshSeconds"
    static let hardwareGPUUsageForegroundRefreshSecondsDefaultsKey = "hardwareGPUUsageForegroundRefreshSeconds"
    static let hardwareGPUUsageBackgroundRefreshSecondsDefaultsKey = "hardwareGPUUsageBackgroundRefreshSeconds"
    static let hardwareMemoryForegroundRefreshSecondsDefaultsKey = "hardwareMemoryForegroundRefreshSeconds"
    static let hardwareMemoryBackgroundRefreshSecondsDefaultsKey = "hardwareMemoryBackgroundRefreshSeconds"
    static let hardwareNetworkForegroundRefreshSecondsDefaultsKey = "hardwareNetworkForegroundRefreshSeconds"
    static let hardwareNetworkBackgroundRefreshSecondsDefaultsKey = "hardwareNetworkBackgroundRefreshSeconds"
    static let hardwareDiskForegroundRefreshSecondsDefaultsKey = "hardwareDiskForegroundRefreshSeconds"
    static let hardwareDiskBackgroundRefreshSecondsDefaultsKey = "hardwareDiskBackgroundRefreshSeconds"
    static let hardwareDiskCapacityForegroundRefreshSecondsDefaultsKey = "hardwareDiskCapacityForegroundRefreshSeconds"
    static let hardwareDiskCapacityBackgroundRefreshSecondsDefaultsKey = "hardwareDiskCapacityBackgroundRefreshSeconds"
    static let hardwareTemperatureForegroundRefreshSecondsDefaultsKey = "hardwareTemperatureForegroundRefreshSeconds"
    static let hardwareTemperatureBackgroundRefreshSecondsDefaultsKey = "hardwareTemperatureBackgroundRefreshSeconds"
    static let hardwareFanRefreshSecondsDefaultsKey = "hardwareFanRefreshSeconds"
    static let hardwareFanForegroundRefreshSecondsDefaultsKey = "hardwareFanForegroundRefreshSeconds"
    static let hardwareFanBackgroundRefreshSecondsDefaultsKey = "hardwareFanBackgroundRefreshSeconds"
    static let hardwareTopAppsRefreshSecondsDefaultsKey = "hardwareTopAppsRefreshSeconds"
    static let hardwareHistoryWindowMinutesDefaultsKey = "hardwareHistoryWindowMinutes"
    static let showsHardwareTopAppsDefaultsKey = "showsHardwareTopApps"
    static let hardwareNetworkChartFixedScaleDefaultsKey = "hardwareNetworkChartFixedScale"
    static let showsHardwareRingsDefaultsKey = "showsHardwareRings"
    static let showsHardwareSummaryRowDefaultsKey = "showsHardwareSummaryRow"
    static let enabledHardwareRingSlotsDefaultsKey = "enabledHardwareRingSlotsV1"
    static let enabledHardwareSummaryMetricsDefaultsKey = "enabledHardwareSummaryMetricsV1"
    static let memoryRingDisplayModeDefaultsKey = "memoryRingDisplayModeV1"
    static let includesPurgeableInMemoryUsedDefaultsKey = "includesPurgeableInMemoryUsed"
    static let ssdRingDisplayModeDefaultsKey = "ssdRingDisplayModeV1"
    static let hardwareRingSplitGapProgressDefaultsKey = "hardwareRingSplitGapProgress"
    static let hardwareSSDIncludeExternalInPercentDefaultsKey = "hardwareSSDIncludeExternalInPercentV1"
    static let hardwareSSDExternalVolumePathsDefaultsKey = "hardwareSSDExternalVolumePathsV1"
    static let hardwareTemperatureMonitoringEnabledDefaultsKey = "hardwareTemperatureMonitoringEnabledV1"
    static let cpuRingCenterContentDefaultsKey = "cpuRingCenterContentV1"
    static let gpuRingCenterContentDefaultsKey = "gpuRingCenterContentV1"
    static let hardwareSpeedCapRange: ClosedRange<Double> = 1...100000
    static let defaultHardwareDownloadCapMbps: Double = 1000
    static let defaultHardwareUploadCapMbps: Double = 100
    /// Keeps hardware history recording while the panel is closed, at the panel
    /// refresh cadence, so opening a detail page immediately shows a trend.
    /// Default on; turning it off leaves only what the menu-bar or Dock icon
    /// already samples.
    static let defaultHardwareBackgroundHistoryEnabled: Bool = false
    /// Legacy single panel refresh cadence key, read only to migrate old installs
    /// onto the per-group settings; no longer has a UI or export entry.
    /// (defaults-key constant lives with the other keys above.)
    /// Cadence for the high-usage app list; one value drives every list and is
    /// independent of the per-group panel card cadence. 1–30 s, default 4 s.
    static let hardwareTopAppsRefreshOptions: [Int] = Array(1...30)
    static let defaultHardwareTopAppsRefreshSeconds: Int = 4
    /// Minimum spacing between hardware UI redraws in whole seconds. Only the
    /// presentation layers are throttled; collection keeps its own cadence.
    static let hardwareUIRefreshIntervalRange: ClosedRange<Int> = 1...5
    static let defaultHardwareUIRefreshIntervalSeconds: Int = 1
    static let hardwareUIRefreshIntervalSecondsDefaultsKey = "hardwareUIRefreshIntervalSeconds"
    /// Detail-chart history window in whole minutes. Bounded to 1–5 minutes so
    /// the in-memory buffer stays small; three minutes matches the previous
    /// fixed default.
    static let hardwareHistoryWindowOptions: [Int] = Array(1...5)
    static let defaultHardwareHistoryWindowMinutes: Int = 3

    static func clampedHardwareSpeedCap(_ value: Double, fallback: Double) -> Double {
        value.isFinite ? min(hardwareSpeedCapRange.upperBound, max(hardwareSpeedCapRange.lowerBound, value)) : fallback
    }
    static let defaultVolumeDisplayStyle: VolumeDisplayStyle = .dots
    static let volumeDisplayStyleDefaultsKey = "volumeDisplayStyle"
    static let defaultBottomIndicatorSource: BottomIndicatorSource = .volume
    static let bottomIndicatorSourceDefaultsKey = "bottomIndicatorSource"
    /// Which hardware-monitor metric the `.metric` bottom source draws. Kept
    /// beside `bottomIndicatorSource` so the concrete metric can change without
    /// touching the source enum.
    static let defaultBottomIndicatorMetric: BottomIndicatorMetric = .cpuUsage
    static let bottomIndicatorMetricDefaultsKey = "bottomIndicatorMetric"
    /// The dot/arc style used by the `.metric` bottom source. It defaults to the
    /// arc because a continuous fill reads the hardware metrics better than four
    /// dots, and it is kept separate from `volumeDisplayStyle` so switching the
    /// bottom source to a metric does not restyle the volume indicator.
    static let defaultMetricBottomIndicatorStyle: VolumeDisplayStyle = .arc
    static let metricBottomIndicatorStyleDefaultsKey = "metricBottomIndicatorStyle"
    /// Per-source dot/arc styles for the Wi-Fi and battery bottom sources. Each
    /// source keeps its own style so changing one no longer restyles the others.
    static let defaultWifiBottomIndicatorStyle: VolumeDisplayStyle = .dots
    static let wifiBottomIndicatorStyleDefaultsKey = "wifiBottomIndicatorStyle"
    static let defaultBatteryBottomIndicatorStyle: VolumeDisplayStyle = .dots
    static let batteryBottomIndicatorStyleDefaultsKey = "batteryBottomIndicatorStyle"
    static let defaultRingStrokeStyle: RingStrokeStyle = .regular
    static let ringStrokeStyleDefaultsKey = "ringStrokeStyle"

    static let refreshIntervalRange: ClosedRange<Double> = 5...60
    /// The fallback poll sits behind push channels, so its steady-state cadence
    /// is a watchdog rather than the primary update path. 15 seconds keeps the
    /// icon honest without waking the CPU every 5; 5 stays available in
    /// `refreshIntervalRange` for anyone who wants the old cadence.
    static let defaultRefreshIntervalSeconds: Double = 15
    static let refreshIntervalDefaultsKey = "statusRefreshIntervalSeconds"
    /// #255: two independent refresh cadences, one for battery power and one
    /// for wall power. Both use the same 5...60 range and a 1-second step; the
    /// legacy single key above stays only as the migration source so an
    /// existing install does not lose its choice.
    static let refreshIntervalOnBatteryDefaultsKey = "statusRefreshIntervalOnBatterySeconds"
    static let refreshIntervalOnPowerDefaultsKey = "statusRefreshIntervalOnPowerSeconds"

    static let outputDeviceLimitRange: ClosedRange<Int> = 1...20
    static let defaultMaxVisibleOutputDevices = 5
    static let maxVisibleOutputDevicesDefaultsKey = "maxVisibleOutputDevices"
    static let inputDeviceLimitRange: ClosedRange<Int> = 1...20
    static let defaultMaxVisibleInputDevices = 5
    static let maxVisibleInputDevicesDefaultsKey = "maxVisibleInputDevices"
    static let alwaysShowsAllInputDevicesDefaultsKey = "alwaysShowsAllInputDevices"
    static let defaultMaxVisibleBluetoothDevices = 5
    static let maxVisibleBluetoothDevicesDefaultsKey = "maxVisibleBluetoothDevices"
    static let showsBluetoothDeviceListDefaultsKey = "showsBluetoothDeviceList"
    static let bluetoothDeviceOrderDefaultsKey = "bluetoothDeviceOrder"
    static let hidesGhostBluetoothDevicesDefaultsKey = "hidesGhostBluetoothDevices"
    static let hiddenBluetoothDeviceAddressesDefaultsKey = "hiddenBluetoothDeviceAddresses"
    static let revealedGhostBluetoothDeviceAddressesDefaultsKey = "revealedGhostBluetoothDeviceAddresses"
    static let nearbyBLESelectionsDefaultsKey = "nearbyBLESelections"
    /// Named BLE UUID metadata is retained independently of temporary discovery.
    static let nearbyBLEConsentDefaultsKey = "nearbyBLEConsent.v1"
    static let bluetoothNetworkIconDeviceAddressDefaultsKey = "bluetoothNetworkIconDeviceAddress"
    static let bluetoothNetworkIconSymbolNameDefaultsKey = "bluetoothNetworkIconSymbolName"
    static let bluetoothDeviceLimitRange: ClosedRange<Int> = 1...20
    static let alwaysShowsAllOutputDevicesDefaultsKey = "alwaysShowsAllOutputDevices"
    static let outputDeviceOrderDefaultsKey = "outputDeviceOrder"
    static let hiddenOutputDeviceUIDsDefaultsKey = "hiddenOutputDeviceUIDs"
    static let inputDeviceOrderDefaultsKey = "inputDeviceOrder"
    static let hiddenInputDeviceUIDsDefaultsKey = "hiddenInputDeviceUIDs"
    static let externalVolumeConfigurationsDefaultsKey = "externalVolumeConfigurations.v1"
    static let externalBrightnessConfigurationsDefaultsKey = "externalBrightnessConfigurations.v1"
    /// Display IDs the user unchecked in the new Brightness settings tab. The
    /// status panel's brightness section leaves those displays out.
    static let hiddenBrightnessDisplayIDsDefaultsKey = "hiddenBrightnessDisplayIDs"
    /// When true, displays driven through BetterDisplay read and write its
    /// "combined brightness" scale (hardware + software dimming + XDR) instead
    /// of the hardware scale, so the panel matches BetterDisplay's own numbers
    /// (issue #344). Requires BetterDisplay; off by default.
    static let useBetterDisplayCombinedBrightnessDefaultsKey = "useBetterDisplayCombinedBrightness"
    static let popupSectionOrderDefaultsKey = "popupSectionOrder"
    static let enabledPopupSectionsDefaultsKey = "enabledPopupSections"
    static let hardwareMonitorMetricOrderDefaultsKey = "hardwareMonitorMetricOrder"
    static let enabledHardwareMonitorMetricsDefaultsKey = "enabledHardwareMonitorMetrics"
    /// Default order of the status-panel sections. Display brightness sits below
    /// the audio-input row so the two device-level controls stay together.
    static let defaultPopupSectionOrder: [PopupSection] = [
        .hardwareMonitor, .battery, .quickActions, .network, .vpn, .bluetooth, .volume, .audioInput,
        .brightness, .inputSource
    ]
    /// Sections enabled for a fresh install. The VPN row is opt-in now: it is a
    /// regular section but is not part of this default set, so a new install
    /// starts with it switched off. An existing stored selection is honoured
    /// as-is, so a user who already has the row keeps it.
    static let defaultEnabledPopupSections: Set<PopupSection> = [.battery, .quickActions, .network, .volume]
    /// Metrics shown by the hardware-monitor card, in display order.
    static let defaultHardwareMonitorMetricOrder: [HardwareMonitorMetric] = HardwareMonitorMetric.allCases
    static let defaultEnabledHardwareMonitorMetrics: Set<HardwareMonitorMetric> =
        HardwareMonitorMetric.defaultEnabledMetrics
    /// Status-panel summary: every ring card and every bottom info-bar item is
    /// shown until the user switches one off.
    static let defaultEnabledHardwareRingSlots: Set<HardwareRingSlot> = Set(HardwareRingSlot.allCases)
    static let defaultEnabledHardwareSummaryMetrics: Set<HardwareSummaryMetric> =
        Set(HardwareSummaryMetric.allCases)
    /// Legacy keys kept only as migration sources for the single panel-scroll
    /// option this change introduces. They are never written again.
    static let legacyPopupScrollAdjustsVolumeDefaultsKey = "popupScrollAdjustsVolume"
    static let legacyPopupVolumeScrollScopeDefaultsKey = "popupVolumeScrollScope"
    static let popupPanelScrollAdjustsVolumeDefaultsKey = "popupPanelScrollAdjustsVolume"
    static let defaultPopupPanelScrollAdjustsVolume = false
    static let popupPanelScrollWheelAdjustsSlidersDefaultsKey = "popupPanelScrollWheelAdjustsSliders"
    static let defaultPopupPanelScrollWheelAdjustsSliders = true
    static let popupPanelSliderScrollTriggerDefaultsKey = "popupPanelSliderScrollTrigger"
    static let defaultPopupPanelSliderScrollTrigger: PopupSliderScrollTrigger = .hover
    static let popupVolumeScrollDirectionDefaultsKey = "popupVolumeScrollDirection"
    static let defaultPopupVolumeScrollDirection: PopupVolumeScrollDirection = .up
    static let popupVolumeNaturalScrollingDefaultsKey = "popupVolumeNaturalScrolling"
    static let defaultPopupVolumeNaturalScrolling = false
    static let popupScrollWheelStepPercentDefaultsKey = "popupScrollWheelStepPercent"
    static let defaultPopupScrollWheelStepPercent = 10.0
    static let popupScrollWheelStepPercentRange = 1.0...20.0

    static func validatedPopupScrollWheelStepPercent(_ value: Double) -> Double {
        guard value.isFinite, popupScrollWheelStepPercentRange.contains(value),
              abs(value * 2 - (value * 2).rounded()) < 0.000_001 else {
            return defaultPopupScrollWheelStepPercent
        }
        return value
    }
    /// App-level switch for the scroll-to-change-volume tick (#194). Absent
    /// means "follow the macOS system switch"; present is an explicit choice.
    static let popupVolumeScrollFeedbackDefaultsKey = VolumeScrollFeedbackPreference.key

    /// Retired four-way placement. Read once to seed the three visibility
    /// switches and kept updated as a downgrade projection.
    static let appIconPlacementDefaultsKey = "appIconPlacement"
    static let showsDockIconDefaultsKey = "showsDockIcon"
    static let showsMenuBarIconsDefaultsKey = "showsMenuBarIcons"
    static let showsMenuBarTextInstancesDefaultsKey = "showsMenuBarTextInstances"
    static let dockIconBackgroundPreferenceDefaultsKey = "dockIconBackgroundPreference"
    static let menuBarRightClickActionDefaultsKey = "menuBarRightClickAction.v1"
    /// Raw value of `StatusTrioAppearance` (#406). Missing or unknown values
    /// fall back to `.system`, so upgrading never changes the shipped look.
    static let statusTrioAppearanceDefaultsKey = "statusTrioAppearance"

    /// Issue #262: when on, reopening the status panel starts on the summary
    /// page instead of the last-opened detail page.
    static let returnsToSummaryOnOpenDefaultsKey = "returnsToSummaryOnOpen"

    /// When on, detail pages open in an attached panel beside the status panel
    /// instead of replacing the summary page inside it.
    static let showsPanelDetailsAlongsideDefaultsKey = "showsPanelDetailsAlongside"

    /// Issue #355: show the status panel when the pointer rests on the menu-bar
    /// icon, and hide it when the pointer leaves the icon and panel. Off by
    /// default; click-to-toggle is unchanged.
    static let showsPanelOnHoverDefaultsKey = "showsPanelOnHover"

    /// When false, the status panel renders every title/value in regular weight so
    /// the no-bold look can be compared. Local appearance preference, not exported.
    static let statusPanelBoldTextDefaultsKey = "statusPanelBoldTextEnabled.v2"
    /// When false, medium-weight panel text also renders regular.
    static let statusPanelMediumTextDefaultsKey = "statusPanelMediumTextEnabled.v2"
    static let statusPanelBoldAllTextDefaultsKey = "statusPanelBoldAllTextEnabled"
    static let statusPanelAllTextWeightDefaultsKey = "statusPanelAllTextWeight"
    /// When true, opening Settings from the panel leaves the panel on screen so
    /// the two can be compared side by side.
    static let keepsPanelOpenWhenOpeningSettingsDefaultsKey = "keepsStatusPanelOpenWhenOpeningSettings"

    @Published private(set) var sharesAnonymousAnalytics: Bool
    @Published private(set) var telemetryConsentVersion: Int
    @Published var statusPanelShortcut: StatusPanelShortcut? {
        didSet {
            guard let statusPanelShortcut,
                  let data = try? JSONEncoder().encode(statusPanelShortcut) else {
                defaults.removeObject(forKey: Self.statusPanelShortcutDefaultsKey)
                return
            }
            defaults.set(data, forKey: Self.statusPanelShortcutDefaultsKey)
        }
    }
    private let telemetryConsentSubject = PassthroughSubject<TelemetryConsent, Never>()

    var canShareAnonymousAnalytics: Bool {
        telemetryConsentSnapshot.canShareAnonymousAnalytics
    }

    var telemetryConsentSnapshot: TelemetryConsent {
        TelemetryConsent(
            version: telemetryConsentVersion,
            sharesAnonymousAnalytics: sharesAnonymousAnalytics
        )
    }

    var telemetryConsentUpdates: AnyPublisher<TelemetryConsent, Never> {
        telemetryConsentSubject.eraseToAnyPublisher()
    }

    func completeTelemetryConsent(sharesAnalytics: Bool) {
        guard let recordedVersion = consentVersionToRecord(grants: sharesAnalytics) else { return }

        // Persist both values before emitting one coherent snapshot. @Published
        // emits before didSet, so observers must use this explicit publisher.
        defaults.set(sharesAnalytics, forKey: Self.sharesAnonymousAnalyticsDefaultsKey)
        defaults.set(recordedVersion, forKey: Self.telemetryConsentVersionDefaultsKey)
        sharesAnonymousAnalytics = sharesAnalytics
        telemetryConsentVersion = recordedVersion
        telemetryConsentSubject.send(telemetryConsentSnapshot)
    }

    /// The version to store alongside a new analytics answer, or `nil` when the
    /// answer must be dropped.
    ///
    /// A stored version newer than this build means the user answered a newer
    /// prompt and then went back to an older build. Granting is refused then —
    /// this build cannot speak for a prompt it never showed — but withdrawing
    /// is not: consent has to stay revocable, otherwise the analytics toggle
    /// silently refuses to move. A withdrawal keeps the stored version, so the
    /// newer build still sees the answer it recorded together with `false`.
    private func consentVersionToRecord(grants: Bool) -> Int? {
        if telemetryConsentVersion > TelemetryConsent.currentVersion {
            return grants ? nil : telemetryConsentVersion
        }
        return TelemetryConsent.currentVersion
    }

    func setSharesAnonymousAnalytics(_ enabled: Bool) {
        completeTelemetryConsent(sharesAnalytics: enabled)
    }

    @Published var hasCompletedIconGuideOnboarding: Bool {
        didSet {
            defaults.set(
                hasCompletedIconGuideOnboarding,
                forKey: Self.hasCompletedIconGuideOnboardingDefaultsKey
            )
        }
    }

    /// The three independent visibility switches. This is the source of truth
    /// for the Dock and menu-bar icon surfaces.
    @Published var appIconVisibility: AppIconVisibility {
        didSet {
            defaults.set(
                appIconVisibility.showsDockIcon,
                forKey: Self.showsDockIconDefaultsKey
            )
            defaults.set(
                appIconVisibility.showsMenuBarIcons,
                forKey: Self.showsMenuBarIconsDefaultsKey
            )
            defaults.set(
                appIconVisibility.showsMenuBarTextInstances,
                forKey: Self.showsMenuBarTextInstancesDefaultsKey
            )
            // Keep a readable projection for a downgrade to the four-way build.
            defaults.set(
                appIconVisibility.legacyPlacement.rawValue,
                forKey: Self.appIconPlacementDefaultsKey
            )
        }
    }

    var showsDockIcon: Bool {
        get { appIconVisibility.showsDockIcon }
        set { appIconVisibility.showsDockIcon = newValue }
    }

    var showsMenuBarIcons: Bool {
        get { appIconVisibility.showsMenuBarIcons }
        set { appIconVisibility.showsMenuBarIcons = newValue }
    }

    var showsMenuBarTextInstances: Bool {
        get { appIconVisibility.showsMenuBarTextInstances }
        set { appIconVisibility.showsMenuBarTextInstances = newValue }
    }

    /// Legacy four-way projection used by telemetry, logs and older tests.
    /// New code reads `appIconVisibility` directly.
    var appIconPlacement: AppIconPlacement {
        get { appIconVisibility.legacyPlacement }
        set { appIconVisibility = AppIconVisibility(legacy: newValue) }
    }

    @Published var dockIconBackgroundPreference: DockIconBackgroundPreference {
        didSet {
            defaults.set(
                dockIconBackgroundPreference.rawValue,
                forKey: Self.dockIconBackgroundPreferenceDefaultsKey
            )
        }
    }

    /// Appearance of the app's own windows: status panel, Settings, onboarding
    /// and the app's alerts (#406). `.system` keeps the historical behaviour.
    /// The menu bar status item and the Dock icon are deliberately not affected;
    /// they keep following the real system appearance.
    @Published var statusTrioAppearance: StatusTrioAppearance = .system {
        didSet {
            guard statusTrioAppearance != oldValue else { return }
            defaults.set(
                statusTrioAppearance.rawValue,
                forKey: Self.statusTrioAppearanceDefaultsKey
            )
        }
    }

    /// Background drawn behind the status panel. Defaults to Liquid Glass on
    /// macOS 26+ and to the classic popover material on older systems. Reduce
    /// Transparency overrides this at render time (issue #233).
    @Published var panelBackgroundStyle: PanelBackgroundStyle {
        didSet {
            defaults.set(
                panelBackgroundStyle.rawValue,
                forKey: Self.panelBackgroundStyleDefaultsKey
            )
        }
    }

    @Published var panelLiquidGlassTranslucency: Double {
        didSet {
            let clamped = LiquidGlassAppearance.clampedTranslucency(panelLiquidGlassTranslucency)
            if panelLiquidGlassTranslucency != clamped {
                panelLiquidGlassTranslucency = clamped
                return
            }
            if LiquidGlassPreset.matching(translucency: clamped) == .custom {
                lastCustomLiquidGlassTranslucency = clamped
            }
            defaults.set(
                clamped,
                forKey: Self.panelLiquidGlassTranslucencyDefaultsKey
            )
        }
    }

    @Published var panelLiquidGlassUsesAccentTint: Bool {
        didSet {
            defaults.set(
                panelLiquidGlassUsesAccentTint,
                forKey: Self.panelLiquidGlassUsesAccentTintDefaultsKey
            )
        }
    }

    @Published var panelLiquidGlassUsesSystemTranslucency: Bool {
        didSet {
            defaults.set(
                panelLiquidGlassUsesSystemTranslucency,
                forKey: Self.panelLiquidGlassUsesSystemTranslucencyDefaultsKey
            )
        }
    }

    @Published private(set) var systemLiquidGlassTranslucency: Double
    private let systemLiquidGlassTranslucencyReader: () -> Double
    private var systemLiquidGlassObservationCancellables = Set<AnyCancellable>()

    @Published var panelLiquidGlassLayout: LiquidGlassLayout {
        didSet {
            defaults.set(
                panelLiquidGlassLayout.rawValue,
                forKey: Self.panelLiquidGlassLayoutDefaultsKey
            )
        }
    }

    private var lastCustomLiquidGlassTranslucency: Double = LiquidGlassAppearance.defaultCustomTranslucency

    var panelLiquidGlassAppearance: LiquidGlassAppearance {
        Self.makeLiquidGlassAppearance(
            customTranslucency: panelLiquidGlassTranslucency,
            usesSystemTranslucency: panelLiquidGlassUsesSystemTranslucency,
            systemTranslucency: systemLiquidGlassTranslucency,
            usesAccentTint: panelLiquidGlassUsesAccentTint,
            layout: panelLiquidGlassLayout
        )
    }

    var panelLiquidGlassAppearancePublisher: AnyPublisher<LiquidGlassAppearance, Never> {
        Publishers.CombineLatest(
            Publishers.CombineLatest3(
                $panelLiquidGlassTranslucency,
                $panelLiquidGlassUsesSystemTranslucency,
                $systemLiquidGlassTranslucency
            ),
            Publishers.CombineLatest(
                $panelLiquidGlassUsesAccentTint,
                $panelLiquidGlassLayout
            )
        )
        .map { values, style in
            Self.makeLiquidGlassAppearance(
                customTranslucency: values.0,
                usesSystemTranslucency: values.1,
                systemTranslucency: values.2,
                usesAccentTint: style.0,
                layout: style.1
            )
        }
        .removeDuplicates()
        .eraseToAnyPublisher()
    }

    private static func makeLiquidGlassAppearance(
        customTranslucency: Double,
        usesSystemTranslucency: Bool,
        systemTranslucency: Double,
        usesAccentTint: Bool,
        layout: LiquidGlassLayout
    ) -> LiquidGlassAppearance {
        LiquidGlassAppearance(
            translucency: usesSystemTranslucency ? systemTranslucency : customTranslucency,
            usesAccentTint: usesAccentTint,
            layout: layout
        )
    }

    func refreshSystemLiquidGlassTranslucency() {
        let next = LiquidGlassAppearance.clampedTranslucency(systemLiquidGlassTranslucencyReader())
        guard systemLiquidGlassTranslucency != next else { return }
        systemLiquidGlassTranslucency = next
    }

    var panelLiquidGlassPreset: LiquidGlassPreset {
        if panelLiquidGlassUsesSystemTranslucency { return .system }
        return LiquidGlassPreset.matching(translucency: panelLiquidGlassTranslucency)
    }

    func applyLiquidGlassPreset(_ preset: LiquidGlassPreset) {
        if preset == .system {
            panelLiquidGlassUsesSystemTranslucency = true
            refreshSystemLiquidGlassTranslucency()
            return
        }
        panelLiquidGlassUsesSystemTranslucency = false
        if let target = preset.translucencyValue {
            panelLiquidGlassTranslucency = target
        } else if panelLiquidGlassPreset != .custom {
            panelLiquidGlassTranslucency = lastCustomLiquidGlassTranslucency
        }
    }

    func setLiquidGlassTranslucencyFromSlider(_ value: Double) {
        panelLiquidGlassUsesSystemTranslucency = false
        panelLiquidGlassTranslucency = LiquidGlassAppearance.clampedTranslucency(value)
    }

    /// How the status panel appears when it is opened.
    @Published var panelOpenAnimation: PanelOpenAnimation {
        didSet {
            defaults.set(
                panelOpenAnimation.rawValue,
                forKey: Self.panelOpenAnimationDefaultsKey
            )
        }
    }

    /// The action performed when the user right-clicks the menu-bar icon.
    /// Defaults to the historical context menu; an unknown stored raw value
    /// falls back to it as well.
    @Published var menuBarRightClickAction: MenuBarRightClickAction {
        didSet {
            defaults.set(
                menuBarRightClickAction.rawValue,
                forKey: Self.menuBarRightClickActionDefaultsKey
            )
        }
    }

    /// Colour of the status panel's level sliders (volume, brightness,
    /// microphone). Defaults to `.automatic` (label colour). Persisted as a
    /// hand-parseable string so a corrupted value falls back to automatic.
    @Published var panelLevelSliderColor: PanelLevelSliderColorSelection = .default {
        didSet {
            guard panelLevelSliderColor != oldValue else { return }
            defaults.set(
                panelLevelSliderColor.storageValue,
                forKey: Self.panelLevelSliderColorDefaultsKey
            )
        }
    }

    /// Whether the volume and microphone rows use the same capsule thickness as
    /// the brightness rows. Defaults to off, keeping the compact rows as the
    /// out-of-the-box look (#368).
    @Published var panelLevelSliderMatchesBrightnessThickness: Bool = false {
        didSet {
            guard panelLevelSliderMatchesBrightnessThickness != oldValue else { return }
            defaults.set(
                panelLevelSliderMatchesBrightnessThickness,
                forKey: Self.panelLevelSliderMatchesBrightnessThicknessDefaultsKey
            )
        }
    }

    @Published var iconSize: Double {
        didSet {
            let clamped = Self.clampedIconSize(iconSize)
            guard clamped == iconSize else {
                iconSize = clamped
                return
            }
            persist(clamped, forKey: Self.iconSizeDefaultsKey)
        }
    }

    /// Slider entry points. A drag publishes per frame; these keep the current
    /// value in memory (so previews follow) but store the newest value only
    /// once per coalescing interval. Programmatic writes keep their immediate
    /// persistence contract.
    func setIconSizeFromSlider(_ value: Double) {
        isCoalescingSliderWrite = true
        iconSize = value
        isCoalescingSliderWrite = false
    }

    func setBatterySymbolScaleFromSlider(_ value: Double) {
        isCoalescingSliderWrite = true
        batterySymbolScale = value
        isCoalescingSliderWrite = false
    }

    func setWiFiSymbolScaleFromSlider(_ value: Double) {
        isCoalescingSliderWrite = true
        wifiSymbolScale = value
        isCoalescingSliderWrite = false
    }

    // #315: the top marker is stored per power state, replacing the old
    // "show percentage" + "show charging indicator" + "connected indicator"
    // trio. Each state can carry its own marker so the settings surface reads as
    // three plain choices.
    @Published var batteryOnBatteryMarker: BatteryTopMarker {
        didSet {
            defaults.set(
                batteryOnBatteryMarker.rawValue,
                forKey: Self.batteryOnBatteryMarkerDefaultsKey
            )
        }
    }
    @Published var batteryChargingMarker: BatteryTopMarker {
        didSet {
            defaults.set(
                batteryChargingMarker.rawValue,
                forKey: Self.batteryChargingMarkerDefaultsKey
            )
        }
    }
    @Published var batteryConnectedMarker: BatteryTopMarker {
        didSet {
            defaults.set(
                batteryConnectedMarker.rawValue,
                forKey: Self.batteryConnectedMarkerDefaultsKey
            )
        }
    }
    /// A battery-less Mac's decorative top marker (plug / bolt / nothing).
    @Published var batteryNoBatteryMarker: BatteryTopMarker {
        didSet {
            defaults.set(
                batteryNoBatteryMarker.rawValue,
                forKey: Self.batteryNoBatteryMarkerDefaultsKey
            )
        }
    }

    /// Legacy-shaped accessor retained for older call sites. In the new model it
    /// simply reports whether the on-battery state shows the percentage.
    var showsBatteryPercentage: Bool {
        get { batteryOnBatteryMarker == .percentage }
        set { batteryOnBatteryMarker = newValue ? .percentage : .hidden }
    }

    /// The single switch for the details page's power flow diagram. When on it
    /// draws the full diagram (input, battery, breakdown/system); when off the
    /// diagram is hidden. The old per-rail switches were folded into this one.
    @Published var showsBatteryPowerFlow: Bool {
        didSet { defaults.set(showsBatteryPowerFlow, forKey: Self.showsBatteryPowerFlowDefaultsKey) }
    }
    /// Provisional: shows input/battery/system power under the panel's battery
    /// module. Off by default; not yet an accepted specification.
    @Published var showsBatteryPowerInfoBar: Bool {
        didSet { defaults.set(showsBatteryPowerInfoBar, forKey: Self.showsBatteryPowerInfoBarDefaultsKey) }
    }
    @Published var showsHighEnergyApps: Bool {
        didSet { defaults.set(showsHighEnergyApps, forKey: Self.showsHighEnergyAppsDefaultsKey) }
    }
    /// Every quick action in the Settings list order, enabled or not (#395).
    @Published private(set) var quickActionOrder: [QuickActionID] {
        didSet {
            defaults.set(
                quickActionOrder.map(\.rawValue),
                forKey: Self.quickActionOrderDefaultsKey
            )
        }
    }
    /// The enabled subset of `quickActionOrder`, in the same order: what the
    /// status panel's grid draws. An empty list hides the whole panel section.
    @Published private(set) var quickActionIDs: [QuickActionID] {
        didSet {
            defaults.set(
                quickActionIDs.map(\.rawValue),
                forKey: Self.quickActionIDsDefaultsKey
            )
            PersonalActions.shared.stopHiddenActions(keeping: quickActionIDs)
        }
    }
    /// How many quick-action tiles share one row in the status panel. Four is
    /// the shipped layout; the count changes the tile width only.
    @Published var quickActionColumns: QuickActionColumns = .four {
        didSet {
            guard quickActionColumns != oldValue else { return }
            defaults.set(
                quickActionColumns.rawValue,
                forKey: Self.quickActionColumnsDefaultsKey
            )
        }
    }
    /// How tall a quick-action tile is, the same for every column count. The
    /// default is the middle height.
    @Published var quickActionTileHeight: QuickActionTileHeight = .standard {
        didSet {
            guard quickActionTileHeight != oldValue else { return }
            defaults.set(
                quickActionTileHeight.rawValue,
                forKey: Self.quickActionTileHeightDefaultsKey
            )
        }
    }
    /// When on, the dark-mode quick action keeps the system's Automatic
    /// appearance policy and only overrides the rendered theme temporarily
    /// (#439). Off pins light/dark and turns Automatic off.
    @Published var appearanceToggleKeepsAutomatic: Bool = false {
        didSet {
            defaults.set(
                appearanceToggleKeepsAutomatic,
                forKey: Self.appearanceToggleKeepsAutomaticDefaultsKey
            )
        }
    }
    /// When on, the keyboard-cleaning action also blocks the trackpad and
    /// mouse so wiping the keyboard cannot click or scroll anything (#449).
    @Published var cleanKeyboardBlocksPointer: Bool = false {
        didSet {
            defaults.set(
                cleanKeyboardBlocksPointer,
                forKey: Self.cleanKeyboardBlocksPointerDefaultsKey
            )
        }
    }
    /// Legacy accessor, now derived from `quickActionIDs`: whether the panel's
    /// quick actions include the "keep screen awake" toggle. Kept computed so
    /// the semantic catalog, the dev profile and existing tests keep working
    /// without a second stored copy of the same choice.
    var showsKeepScreenButton: Bool {
        get { quickActionIDs.contains(.keepScreenAwake) }
        set { setQuickAction(.keepScreenAwake, enabled: newValue) }
    }
    /// Legacy accessor for the "keep awake with lid closed" toggle.
    var showsLidSleepButton: Bool {
        get { quickActionIDs.contains(.lidSleepOff) }
        set { setQuickAction(.lidSleepOff, enabled: newValue) }
    }
    /// Allow the lid-sleep toggle while on battery (not just external power).
    @Published var allowLidSleepOnBattery: Bool {
        didSet { defaults.set(allowLidSleepOnBattery, forKey: Self.allowLidSleepOnBatteryDefaultsKey) }
    }
    /// Auto-disable the lid-sleep toggle when the battery gets low.
    @Published var autoDisableLidSleepOnLowBattery: Bool {
        didSet { defaults.set(autoDisableLidSleepOnLowBattery, forKey: Self.autoDisableLidSleepOnLowBatteryDefaultsKey) }
    }
    /// Turn off the built-in display when the lid closes while lid-sleep
    /// prevention is active. External displays are left alone.
    @Published var turnsOffBuiltinDisplayOnLidClose: Bool {
        didSet { defaults.set(turnsOffBuiltinDisplayOnLidClose, forKey: Self.turnsOffBuiltinDisplayOnLidCloseDefaultsKey) }
    }
    @Published var highEnergyAppsRefreshIntervalSeconds: Double {
        didSet {
            let clamped = Self.clampedHighEnergyAppsRefreshInterval(highEnergyAppsRefreshIntervalSeconds)
            guard clamped == highEnergyAppsRefreshIntervalSeconds else {
                highEnergyAppsRefreshIntervalSeconds = clamped
                return
            }
            defaults.set(clamped, forKey: Self.highEnergyAppsRefreshIntervalDefaultsKey)
        }
    }

    var batteryPowerDisplayOptions: BatteryPowerDisplayOptions {
        // One switch drives every rail; the reader still only samples what the
        // diagram needs.
        BatteryPowerDisplayOptions(
            showsInput: showsBatteryPowerFlow,
            showsCharging: showsBatteryPowerFlow,
            showsSystem: showsBatteryPowerFlow,
            showsBreakdown: showsBatteryPowerFlow
        )
    }

    @Published var showsChargeToFullNowButton: Bool {
        didSet {
            defaults.set(
                showsChargeToFullNowButton,
                forKey: Self.showsChargeToFullNowButtonDefaultsKey
            )
        }
    }

    /// Whether the panel offers "Cancel Charge to Full" and may write the
    /// system charge limit back. Off by default: cancelling changes the user's
    /// battery charge limit, so it is an explicit opt-in.
    @Published var enablesChargeToFullCancel: Bool {
        didSet {
            defaults.set(
                enablesChargeToFullCancel,
                forKey: Self.enablesChargeToFullCancelDefaultsKey
            )
        }
    }

    /// Low versions (macOS 13–15): whether the battery panel shows the
    /// "立即充满电" button for the legacy limiter.
    @Published var showsLegacyChargeToFullButton: Bool {
        didSet {
            defaults.set(
                showsLegacyChargeToFullButton,
                forKey: Self.showsLegacyChargeToFullButtonDefaultsKey
            )
        }
    }

    /// Low versions (macOS 13–15): sleep behaviour while a ceiling is held.
    @Published var legacySleepPolicy: LegacySleepPolicy {
        didSet {
            defaults.set(
                legacySleepPolicy.rawValue,
                forKey: Self.legacySleepPolicyDefaultsKey
            )
        }
    }

    /// Whether the battery summary row draws the Low/High Power Mode quick
    /// buttons. The same actions remain in Quick Actions when this is off.
    @Published var showsBatteryPowerModeButtons: Bool {
        didSet {
            defaults.set(
                showsBatteryPowerModeButtons,
                forKey: Self.showsBatteryPowerModeButtonsDefaultsKey
            )
        }
    }

    /// Legacy-shaped accessor: reports whether the charging state shows the bolt.
    var showsChargingIndicator: Bool {
        get { batteryChargingMarker == .bolt }
        set {
            batteryChargingMarker = newValue
                ? .bolt
                : (batteryOnBatteryMarker == .percentage ? .percentage : .hidden)
        }
    }

    @Published var showsMenuBarChargingEffect: Bool {
        didSet {
            defaults.set(
                showsMenuBarChargingEffect,
                forKey: Self.showsMenuBarChargingEffectDefaultsKey
            )
            if !showsMenuBarChargingEffect && !showsDockChargingEffect {
                testsChargingEffect = false
            }
        }
    }

    @Published var showsDockChargingEffect: Bool {
        didSet {
            defaults.set(
                showsDockChargingEffect,
                forKey: Self.showsDockChargingEffectDefaultsKey
            )
            if !showsMenuBarChargingEffect && !showsDockChargingEffect {
                testsChargingEffect = false
            }
        }
    }

    /// The shared scene carries the effect when either surface can animate.
    /// Each renderer removes it independently for a surface that is switched off.
    var showsChargingEffect: Bool {
        get { showsMenuBarChargingEffect || showsDockChargingEffect }
        set {
            showsMenuBarChargingEffect = newValue
            showsDockChargingEffect = newValue
        }
    }

    @Published var showsChargingBoltHeartbeat: Bool {
        didSet {
            defaults.set(
                showsChargingBoltHeartbeat,
                forKey: Self.showsChargingBoltHeartbeatDefaultsKey
            )
        }
    }

    /// When the top gap shows an icon or the percentage, make the visible arc
    /// carry the whole 0–100% scale (left half 0–50%, right half 50–100%) so the
    /// gap no longer hides progress (#205). Off by default.
    @Published var batterySplitGapProgress: Bool {
        didSet {
            defaults.set(
                batterySplitGapProgress,
                forKey: Self.batterySplitGapProgressDefaultsKey
            )
        }
    }

    @Published private(set) var testsChargingEffect = false

    func setChargingEffectTestEnabled(_ enabled: Bool) {
        testsChargingEffect = enabled
    }

    /// Development-only: turns on the synthetic charging input without touching
    /// the animation preference, so a measurement run can compare the animation
    /// on and off against the same charging state. See
    /// `ChargingEffectTestMode.forceChargingInputEnvironmentKey`.
    func setChargingEffectTestInputEnabled(_ enabled: Bool) {
        testsChargingEffect = enabled
    }

    /// Legacy-shaped accessor for the connected-without-charging marker.
    var batteryConnectedIndicator: BatteryConnectedIndicator {
        get {
            switch batteryConnectedMarker {
            case .percentage: return .percentage
            case .bolt: return .bolt
            case .plug, .hidden: return .plug
            }
        }
        set {
            switch newValue {
            case .plug: batteryConnectedMarker = .plug
            case .bolt: batteryConnectedMarker = .bolt
            case .percentage: batteryConnectedMarker = .percentage
            }
        }
    }

    @Published var usesBatteryStatusColors: Bool {
        didSet {
            defaults.set(usesBatteryStatusColors, forKey: Self.usesBatteryStatusColorsDefaultsKey)
        }
    }

    /// nil = automatic: black/white on a battery-less Mac, the connected colour
    /// when a battery is present. An explicit value fixes the user's choice.
    @Published var monochromeChargingRing: Bool? {
        didSet {
            if let value = monochromeChargingRing {
                defaults.set(value, forKey: Self.monochromeChargingRingDefaultsKey)
            } else {
                defaults.removeObject(forKey: Self.monochromeChargingRingDefaultsKey)
            }
        }
    }

    /// Developer-only: preview the icon and settings as if the Mac had no battery.
    /// Never takes effect in a packaged release; see `isNoBatterySimulationActive`.
    @Published var simulatesNoBattery: Bool {
        didSet {
            defaults.set(simulatesNoBattery, forKey: Self.simulatesNoBatteryDefaultsKey)
        }
    }

    /// Whether the no-battery preview is actually allowed to run. Developer-only:
    /// a packaged release never simulates, regardless of any stale value in
    /// `UserDefaults`, so the release rule lives in one place.
    var isNoBatterySimulationActive: Bool {
        isDevelopmentBuild && simulatesNoBattery
    }

    /// Per-role colour overrides for the charging, low-power and critical states.
    /// Edited in place by the settings UI, so a nested mutation still triggers
    /// this `didSet` and publishes one fresh value.
    @Published var batteryStatusColors: BatteryStatusColors {
        didSet {
            guard batteryStatusColors != oldValue else { return }
            defaults.set(
                batteryStatusColors.discharging.storageValue,
                forKey: Self.batteryStatusColorsDischargingDefaultsKey
            )
            defaults.set(
                batteryStatusColors.charging.storageValue,
                forKey: Self.batteryStatusColorsChargingDefaultsKey
            )
            defaults.set(
                batteryStatusColors.connected.storageValue,
                forKey: Self.batteryStatusColorsConnectedDefaultsKey
            )
            defaults.set(
                batteryStatusColors.lowPower.storageValue,
                forKey: Self.batteryStatusColorsLowPowerDefaultsKey
            )
            defaults.set(
                batteryStatusColors.highPower.storageValue,
                forKey: Self.batteryStatusColorsHighPowerDefaultsKey
            )
            defaults.set(
                batteryStatusColors.critical.storageValue,
                forKey: Self.batteryStatusColorsCriticalDefaultsKey
            )
        }
    }

    @Published var batterySymbolScale: Double {
        didSet {
            let clamped = Self.clampedBatterySymbolScale(batterySymbolScale)
            guard clamped == batterySymbolScale else {
                batterySymbolScale = clamped
                return
            }
            persist(clamped, forKey: Self.batterySymbolScaleDefaultsKey)
        }
    }

    @Published var batteryCriticalThreshold: Double {
        didSet {
            let clamped = Self.clampedBatteryCriticalThreshold(batteryCriticalThreshold)
            guard clamped == batteryCriticalThreshold else {
                batteryCriticalThreshold = clamped
                return
            }
            defaults.set(clamped, forKey: Self.batteryCriticalThresholdDefaultsKey)
        }
    }

    /// The level at which #246 switches Low Power Mode on by itself.
    @Published var autoLowPowerThreshold: Double {
        didSet {
            let clamped = Self.clampedAutoLowPowerThreshold(autoLowPowerThreshold)
            guard clamped == autoLowPowerThreshold else {
                autoLowPowerThreshold = clamped
                return
            }
            defaults.set(clamped, forKey: Self.autoLowPowerThresholdDefaultsKey)
        }
    }

    /// The level at which #423 switches Low Power Mode off by itself.
    @Published var lowPowerAutoDisableThreshold: Double {
        didSet {
            let clamped = Self.clampedLowPowerAutoDisableThreshold(lowPowerAutoDisableThreshold)
            guard clamped == lowPowerAutoDisableThreshold else {
                lowPowerAutoDisableThreshold = clamped
                return
            }
            defaults.set(clamped, forKey: Self.lowPowerAutoDisableThresholdDefaultsKey)
        }
    }

    /// The level at which the battery ring counts as full (#105).
    ///
    /// Charge limiting holds a plugged-in battery below 100%, so a ring scaled
    /// to a fixed 100% never closes. Rescaling the arc to this level makes the
    /// ring close at the cap the user actually reaches.
    @Published var batteryFullThreshold: Double {
        didSet {
            // Dragging the slider is the user taking manual control; a note
            // about a failed “使用充电上限” press no longer applies.
            batteryFullThresholdReadFailed = false
            let clamped = Self.clampedBatteryFullThreshold(batteryFullThreshold)
            guard clamped == batteryFullThreshold else {
                batteryFullThreshold = clamped
                return
            }
            defaults.set(clamped, forKey: Self.batteryFullThresholdDefaultsKey)
        }
    }

    /// The charge limit the user cancels Charge to Full Now back to.
    ///
    /// macOS removes the persisted limit while its own temporary override runs,
    /// so cancelling writes this explicit value back instead of guessing.
    @Published var chargeToFullRestoreLimit: Double {
        didSet {
            let clamped = Self.clampedChargeToFullRestoreLimit(
                chargeToFullRestoreLimit
            )
            guard clamped == chargeToFullRestoreLimit else {
                chargeToFullRestoreLimit = clamped
                return
            }
            defaults.set(
                clamped,
                forKey: Self.chargeToFullRestoreLimitDefaultsKey
            )
        }
    }

    /// Test seam: a recorded plist to read instead of the live one, so the
    /// follow path is tested against a known limit rather than whatever this
    /// Mac happens to be set to. `nil` in the app, which reads the real file.
    var chargeLimitURLForTesting: URL?

    /// Whether the macOS charge limit can be read at all (#105).
    ///
    /// The value lives in a private, root-owned plist that no public API
    /// exposes. It is readable on an unsandboxed build, but it is not guaranteed
    /// to be there, so the button that fills the slider in from it is hidden
    /// behind this rather than failing silently when pressed.
    var canReadSystemChargeLimit: Bool {
        if let url = chargeLimitURLForTesting {
            return SystemChargeLimitReader.chargeLimit(from: url) != nil
        }
        return SystemChargeLimitReader.chargeLimit() != nil
    }

    /// Whether the last “使用充电上限” press failed to read the private plist.
    /// Drives the ring page's "check System Settings" note, which is shown only
    /// after a failed attempt rather than proactively. Any manual threshold
    /// change or successful read clears it again.
    @Published private(set) var batteryFullThresholdReadFailed = false

    @Published var showsWiFiIconForEthernet: Bool {
        didSet {
            defaults.set(
                showsWiFiIconForEthernet,
                forKey: Self.showsWiFiIconForEthernetDefaultsKey
            )
        }
    }

    @Published var showsWiFiIconForHotspot: Bool {
        didSet {
            defaults.set(
                showsWiFiIconForHotspot,
                forKey: Self.showsWiFiIconForHotspotDefaultsKey
            )
        }
    }

    @Published var showsWiFiIconForTemporaryConnection: Bool {
        didSet {
            defaults.set(
                showsWiFiIconForTemporaryConnection,
                forKey: Self.showsWiFiIconForTemporaryConnectionDefaultsKey
            )
        }
    }

    @Published var showsWiFiIconForInternetSharing: Bool {
        didSet {
            defaults.set(
                showsWiFiIconForInternetSharing,
                forKey: Self.showsWiFiIconForInternetSharingDefaultsKey
            )
        }
    }

    @Published var showsLocalIPAddress: Bool {
        didSet {
            defaults.set(
                showsLocalIPAddress,
                forKey: Self.showsLocalIPAddressDefaultsKey
            )
        }
    }

    @Published var showsSpatialAudioControls: Bool {
        didSet {
            defaults.set(
                showsSpatialAudioControls,
                forKey: Self.showsSpatialAudioControlsDefaultsKey
            )
        }
    }

    @Published var showsConversationAwarenessControls: Bool {
        didSet {
            defaults.set(
                showsConversationAwarenessControls,
                forKey: Self.showsConversationAwarenessControlsDefaultsKey
            )
        }
    }

    @Published var connectionCenterSource: ConnectionCenterSource {
        didSet {
            defaults.set(
                connectionCenterSource.rawValue,
                forKey: Self.connectionCenterSourceDefaultsKey
            )
            synchronizeSlotBindingFromLegacySettings(for: .center)
        }
    }

    /// The glyph the middle-icon source picker stores for `.customIcon`.
    /// Editing it keeps `.customIcon` selected; only an explicitly empty pick
    /// (the picker's remove button) falls back to the network glyph.
    @Published var connectionCenterCustomIcon: MenuBarIconSpec? {
        didSet {
            guard connectionCenterCustomIcon != oldValue else { return }
            if let icon = connectionCenterCustomIcon,
               let data = try? JSONEncoder().encode(icon) {
                defaults.set(data, forKey: Self.connectionCenterCustomIconDefaultsKey)
            } else {
                defaults.removeObject(forKey: Self.connectionCenterCustomIconDefaultsKey)
            }
        }
    }

    /// The hardware-monitor reading the centre slot draws when
    /// `connectionCenterSource` is `.hardwareMetric`. Turned into a sample by
    /// the hardware-monitor plugin; changing it never rewrites the slot binding.
    @Published var connectionCenterMetric: HardwareMonitorMetric = SettingsStore.defaultConnectionCenterMetric {
        didSet {
            // A temperature reading has no source while monitoring is off; keep
            // the slot on the usage fallback instead of showing a permanent
            // placeholder. Same rule as `bottomIndicatorMetric`.
            let metric = hardwareTemperatureMonitoringEnabled
                ? connectionCenterMetric
                : connectionCenterMetric.withoutCPUGPUTemperature
            if metric != connectionCenterMetric {
                connectionCenterMetric = metric
            }
            defaults.set(metric.rawValue, forKey: Self.connectionCenterMetricDefaultsKey)
        }
    }

    /// How Apple's two Pinyin input sources draw their middle marker: the
    /// system image (default, pre-#297), 简/繁, or 中. See
    /// `InputSourceMarkerStyle`.
    @Published var inputSourceMarkerStyle: InputSourceMarkerStyle {
        didSet {
            defaults.set(
                inputSourceMarkerStyle.rawValue,
                forKey: Self.inputSourceMarkerStyleDefaultsKey
            )
        }
    }

    /// How the English-layout input source draws its letter case: follow
    /// Caps Lock / Shift (default), a fixed `A` / `a`, or off (no letter, and
    /// no modifier observer). See `InputSourceCaseDisplay`.
    @Published var inputSourceCaseDisplay: InputSourceCaseDisplay {
        didSet {
            defaults.set(
                inputSourceCaseDisplay.rawValue,
                forKey: Self.inputSourceCaseDisplayDefaultsKey
            )
        }
    }

    @Published var prioritizesNetworkErrors: Bool {
        didSet {
            defaults.set(prioritizesNetworkErrors, forKey: Self.prioritizesNetworkErrorsDefaultsKey)
        }
    }

    /// The centre Bluetooth glyph's colour: default blue, adaptive primary, or
    /// a user-picked colour (#275). Independent of the volume footer's colour.
    @Published var bluetoothIconColor: BluetoothIconColorSelection {
        didSet {
            defaults.set(
                bluetoothIconColor.storageValue,
                forKey: Self.bluetoothIconColorDefaultsKey
            )
        }
    }

    @Published var usesBluetoothAudioVolumeColor: Bool {
        didSet {
            defaults.set(
                usesBluetoothAudioVolumeColor,
                forKey: Self.usesBluetoothAudioVolumeColorDefaultsKey
            )
        }
    }

    /// The Bluetooth audio volume indicator colour (replaces the old blue switch).
    @Published var bluetoothVolumeColor: BluetoothVolumeColorSelection = .automatic {
        didSet {
            defaults.set(bluetoothVolumeColor.storageValue,
                         forKey: Self.bluetoothVolumeColorDefaultsKey)
            // Keep the legacy boolean roughly accurate for older readers.
            let enabled = bluetoothVolumeColor != .automatic
            if usesBluetoothAudioVolumeColor != enabled {
                usesBluetoothAudioVolumeColor = enabled
            }
        }
    }

    /// The colour role the volume footer uses for Bluetooth audio output.
    /// `nil` keeps the normal primary colour.
    var bluetoothVolumeColorRole: IconColorRole? {
        Self.iconColorRole(for: bluetoothVolumeColor)
    }

    @Published var showsBluetoothBatteryLevels: Bool {
        didSet {
            defaults.set(
                showsBluetoothBatteryLevels,
                forKey: Self.showsBluetoothBatteryLevelsDefaultsKey
            )
        }
    }

    /// The Wi-Fi radio switch needs no helper or extra permission. It is on by
    /// default and only hides the panel affordance when explicitly turned off.
    @Published var showsWiFiPowerControl: Bool {
        didSet { defaults.set(showsWiFiPowerControl, forKey: Self.showsWiFiPowerControlDefaultsKey) }
    }

    /// Ask before turning the Wi-Fi radio off while a network is associated
    /// (#305). On by default so upgrades keep the existing confirmation; the
    /// user can opt out to switch off directly from the panel.
    @Published var confirmsWiFiPowerOff: Bool {
        didSet {
            defaults.set(confirmsWiFiPowerOff, forKey: Self.confirmsWiFiPowerOffDefaultsKey)
        }
    }

    /// The Bluetooth radio switch uses private IOBluetooth symbols, but needs
    /// no helper or additional permission. It is on by default and only hides
    /// the panel affordance when explicitly turned off.
    @Published var showsBluetoothPowerControl: Bool {
        didSet {
            defaults.set(
                showsBluetoothPowerControl,
                forKey: Self.showsBluetoothPowerControlDefaultsKey
            )
        }
    }

    /// Nil on first launch, allowing adoption of an existing helper registration.
    var savedLowPowerModeControlPreference: Bool? {
        defaults.object(forKey: Self.controlsLowPowerModeDefaultsKey) as? Bool
    }

    @Published var controlsLowPowerMode: Bool {
        didSet {
            defaults.set(controlsLowPowerMode, forKey: Self.controlsLowPowerModeDefaultsKey)
        }
    }

    /// Whether the app switches Low Power Mode on by itself when the battery
    /// drops below `batteryCriticalThreshold` while running on battery (#246).
    /// Off by default: silently changing the power profile is opt-in.
    @Published var autoEnablesLowPowerMode: Bool {
        didSet {
            defaults.set(
                autoEnablesLowPowerMode,
                forKey: Self.autoEnablesLowPowerModeDefaultsKey
            )
        }
    }

    /// Whether the app switches Low Power Mode back off once the battery
    /// reaches `lowPowerAutoDisableThreshold` (#423). Independent of
    /// `autoEnablesLowPowerMode`; off by default so the new automation never
    /// changes the behaviour an existing user already sees.
    @Published var autoDisablesLowPowerModeAtThreshold: Bool {
        didSet {
            defaults.set(
                autoDisablesLowPowerModeAtThreshold,
                forKey: Self.autoDisablesLowPowerModeAtThresholdDefaultsKey
            )
        }
    }

    @Published var showsNearbyBluetoothBatteryDevices: Bool {
        didSet {
            defaults.set(
                showsNearbyBluetoothBatteryDevices,
                forKey: Self.showsNearbyBluetoothBatteryDevicesDefaultsKey
            )
        }
    }

    @Published var showsAppleDevicesAndBattery: Bool {
        didSet { defaults.set(showsAppleDevicesAndBattery, forKey: Self.showsAppleDevicesAndBatteryDefaultsKey) }
    }

    @Published var refreshesAppleBatteriesInBackground: Bool {
        didSet {
            defaults.set(
                refreshesAppleBatteriesInBackground,
                forKey: Self.refreshesAppleBatteriesInBackgroundDefaultsKey
            )
        }
    }

    @Published var appleBatteryRefreshIntervalMinutes: Int {
        didSet {
            let clamped = Self.clampedAppleBatteryRefreshInterval(appleBatteryRefreshIntervalMinutes)
            guard clamped == appleBatteryRefreshIntervalMinutes else {
                appleBatteryRefreshIntervalMinutes = clamped
                return
            }
            defaults.set(clamped, forKey: Self.appleBatteryRefreshIntervalMinutesDefaultsKey)
        }
    }

    @Published private(set) var archivedLegacyNearbyBLESelections: [NearbyBLEDeviceSelection]

    @Published private(set) var trustedAppleDeviceMetadata: [AppleDeviceCandidate] {
        didSet {
            guard let data = try? JSONEncoder().encode(trustedAppleDeviceMetadata) else { return }
            defaults.set(data, forKey: Self.trustedAppleDeviceMetadataDefaultsKey)
        }
    }

    @Published var showsMobileDeviceBatteryLevels: Bool {
        didSet {
            defaults.set(
                showsMobileDeviceBatteryLevels,
                forKey: Self.showsMobileDeviceBatteryLevelsDefaultsKey
            )
        }
    }

    /// The real listening-mode master switch. When on, the app discovers and
    /// shows noise-cancelling/transparency/off capsules for connected AirPods
    /// and supported HUAWEI headphones while the Bluetooth or volume section is
    /// visible. When off, no real discovery, SPP session, or control capsules
    /// are presented anywhere (the synthetic interface preview is a separate,
    /// test-only toggle gated behind this one). Defaults to on so real devices
    /// keep working out of the box.
    @Published var showsBluetoothListeningMode: Bool {
        didSet {
            defaults.set(
                showsBluetoothListeningMode,
                forKey: Self.showsBluetoothListeningModeDefaultsKey
            )
        }
    }

    /// Interface preview for the AirPods listening-mode switch. When on, every
    /// connected AirPods row shows the three mode capsules and tapping them
    /// drives the same busy → settled animation, but no CoreAudio write is
    /// issued. The toggle exists so the row's layout, focus order, and tap
    /// feedback can be exercised on a Mac that has no controllable AirPods
    /// attached; it is off by default so a normal user never sees a
    /// non-functional capsule. Only has effect while `showsBluetoothListeningMode`
    /// is also on.
    @Published var previewsBluetoothListeningMode: Bool {
        didSet {
            defaults.set(
                previewsBluetoothListeningMode,
                forKey: Self.previewsBluetoothListeningModeDefaultsKey
            )
        }
    }

    /// Whether the synthetic listening-mode preview is actually allowed to run.
    ///
    /// Developer-only: a packaged release never previews, regardless of any stale
    /// value in `UserDefaults`. Every consumer gates on this one property so the
    /// release rule lives in a single place.
    var isListeningModePreviewActive: Bool {
        isDevelopmentBuild
            && showsBluetoothListeningMode
            && previewsBluetoothListeningMode
    }

    /// Optional override for the synthetic preview rows' device name. Empty means
    /// "use the built-in default", which already contains the string "AirPods"
    /// — an override without that substring still works because the synthetic
    /// addresses are prefixed, and the preview controller admits any
    /// preview-prefixed device regardless of `isAirPods`.
    @Published var bluetoothListeningModePreviewDeviceName: String {
        didSet {
            defaults.set(
                bluetoothListeningModePreviewDeviceName,
                forKey: Self.bluetoothListeningModePreviewDeviceNameDefaultsKey
            )
        }
    }

    /// How many synthetic AirPods rows to inject in preview. 0...3. Default 2,
    /// which is enough to check both the wrapped layout on one row and the list's
    /// 330pt scroll boundary on two.
    @Published var bluetoothListeningModePreviewDeviceCount: Int {
        didSet {
            let range = Self.bluetoothListeningModePreviewDeviceCountRange
            let clamped = min(max(bluetoothListeningModePreviewDeviceCount, range.lowerBound), range.upperBound)
            guard clamped == bluetoothListeningModePreviewDeviceCount else {
                bluetoothListeningModePreviewDeviceCount = clamped
                return
            }
            defaults.set(
                clamped,
                forKey: Self.bluetoothListeningModePreviewDeviceCountDefaultsKey
            )
        }
    }

    /// Empty string means "follow the current system / app language", and the
    /// preview block inherits the panel's localization. Any other value is an
    /// `AppLanguage.rawValue`, and the synthetic block renders its capsule names
    /// in that language while the rest of the panel keeps the real one. This is
    /// the whole point: side-by-side comparison of the same layout across two
    /// languages without leaving the panel.
    @Published var bluetoothListeningModePreviewLanguage: String {
        didSet {
            defaults.set(
                bluetoothListeningModePreviewLanguage,
                forKey: Self.bluetoothListeningModePreviewLanguageDefaultsKey
            )
        }
    }


    /// What the outer ring shows: the Mac battery (default) or the AirPods
    /// battery. See `OuterRingContent`.
    @Published var outerRingContent: OuterRingContent = .systemBattery {
        didSet {
            defaults.set(outerRingContent.rawValue, forKey: Self.outerRingContentDefaultsKey)
            synchronizeSlotBindingFromLegacySettings(for: .outerRing)
        }
    }

    /// Whether the AirPods ring is split into two left/right arcs.
    @Published var airPodsRingUsesDualRing: Bool = true {
        didSet { defaults.set(airPodsRingUsesDualRing, forKey: Self.airPodsRingUsesDualRingDefaultsKey) }
    }

    /// Whether the AirPods ring draws the small AirPods glyph at the top.
    @Published var showsAirPodsTopSymbolInRing: Bool = true {
        didSet { defaults.set(showsAirPodsTopSymbolInRing, forKey: Self.showsAirPodsTopSymbolInRingDefaultsKey) }
    }

    /// What an unavailable AirPods ring falls back to: the Mac battery ring
    /// (historical default), the custom system-monitoring ring, or nothing.
    @Published var airPodsRingFallback: AirPodsRingFallback = .battery {
        didSet {
            defaults.set(airPodsRingFallback.rawValue, forKey: Self.airPodsRingFallbackDefaultsKey)
            synchronizeSlotBindingFromLegacySettings(for: .outerRing)
        }
    }

    /// AirPods ring arc colours (#388): left ear, right ear, and the single-arc
    /// view. Defaults keep the historical look (left blue, right/single primary).
    @Published var airPodsLeftArcColor: BluetoothIconColorSelection = .systemBlue {
        didSet { defaults.set(airPodsLeftArcColor.storageValue, forKey: Self.airPodsLeftArcColorDefaultsKey) }
    }
    @Published var airPodsRightArcColor: BluetoothIconColorSelection = .primary {
        didSet { defaults.set(airPodsRightArcColor.storageValue, forKey: Self.airPodsRightArcColorDefaultsKey) }
    }
    @Published var airPodsSingleArcColor: BluetoothIconColorSelection = .primary {
        didSet { defaults.set(airPodsSingleArcColor.storageValue, forKey: Self.airPodsSingleArcColorDefaultsKey) }
    }

    /// Internal configuration of the "System Monitoring" (`hardwareMonitor`)
    /// ring source. Persisted as JSON; projected into `behaviors.hardwareRing`.
    @Published var hardwareRingConfiguration: HardwareRingConfiguration = .default {
        didSet {
            guard !isSyncingIconConfiguration else { return }
            if let data = try? JSONEncoder().encode(hardwareRingConfiguration.normalized()) {
                defaults.set(data, forKey: Self.hardwareRingConfigurationDefaultsKey)
            }
            if !hardwareTemperatureMonitoringEnabled {
                let normalized = hardwareRingConfiguration.replacingUnavailableTemperatures()
                if normalized != hardwareRingConfiguration {
                    hardwareRingConfiguration = normalized
                }
            }
        }
    }

    /// Shared per-metric colours: the status-panel bar and the hardware-ring arc
    /// both read this one field. Missing metrics fall back to the recommended
    /// colour. Editing in either surface writes here.
    @Published var hardwareMonitorMetricColors: [HardwareMonitorMetric: IconRGBA] = [:] {
        didSet {
            guard !isSyncingIconConfiguration else { return }
            if let data = try? JSONEncoder().encode(hardwareMonitorMetricColors) {
                defaults.set(data, forKey: Self.hardwareMonitorMetricColorsDefaultsKey)
            }
        }
    }

    /// Colour of the SSD (disk capacity) ring arc. SSD usage is read from the
    /// disk-capacity query rather than a sampled metric, so it is not part of
    /// `hardwareMonitorMetricColors`; it gets its own field but the same
    /// override-or-recommended fallback, and is edited from the monitor colour
    /// group the same way as the other ring metrics.
    @Published var hardwareDiskRingColor: IconRGBA = HardwareRingColorConfiguration.solidStateDriveColor {
        didSet {
            if let data = try? JSONEncoder().encode(hardwareDiskRingColor.normalized()) {
                defaults.set(data, forKey: Self.hardwareDiskRingColorDefaultsKey)
            }
        }
    }

    /// The effective base colour for a metric (shared field, else recommended).
    func hardwareColor(for metric: HardwareMonitorMetric) -> IconRGBA {
        hardwareMonitorMetricColors[metric]
            ?? HardwareRingColorConfiguration.recommendedBaseColor(for: metric)
    }

    /// Write the shared per-metric colour (used by both the monitor tab and the
    /// ring's colour rows).
    func setHardwareColor(_ color: IconRGBA, for metric: HardwareMonitorMetric) {
        var copy = hardwareMonitorMetricColors
        copy[metric] = color.normalized()
        hardwareMonitorMetricColors = copy
    }

    /// Broadband caps used to turn network throughput into a ring fraction.
    @Published var hardwareDownloadCapMbps: Double = SettingsStore.defaultHardwareDownloadCapMbps {
        didSet {
            let clamped = Self.clampedHardwareSpeedCap(hardwareDownloadCapMbps, fallback: Self.defaultHardwareDownloadCapMbps)
            guard clamped == hardwareDownloadCapMbps else { hardwareDownloadCapMbps = clamped; return }
            defaults.set(clamped, forKey: Self.hardwareDownloadCapMbpsDefaultsKey)
        }
    }

    @Published var hardwareUploadCapMbps: Double = SettingsStore.defaultHardwareUploadCapMbps {
        didSet {
            let clamped = Self.clampedHardwareSpeedCap(hardwareUploadCapMbps, fallback: Self.defaultHardwareUploadCapMbps)
            guard clamped == hardwareUploadCapMbps else { hardwareUploadCapMbps = clamped; return }
            defaults.set(clamped, forKey: Self.hardwareUploadCapMbpsDefaultsKey)
        }
    }

    /// How byte rates spell their unit on the panel summary row and the menu
    /// bar: "12.5 MB/s", "12.5M", or "12.5M/s". The icon-ring gap stays compact.
    @Published var hardwareSpeedUnitStyle: SpeedUnitStyle = .standard {
        didSet {
            guard hardwareSpeedUnitStyle != oldValue else { return }
            defaults.set(hardwareSpeedUnitStyle.rawValue,
                         forKey: Self.hardwareSpeedUnitStyleDefaultsKey)
        }
    }

    /// Whether hardware history keeps recording while the panel is closed, at the
    /// panel refresh cadence. Default on so a detail page opens with a trend.
    @Published var hardwareBackgroundHistoryEnabled: Bool = SettingsStore.defaultHardwareBackgroundHistoryEnabled {
        didSet {
            guard hardwareBackgroundHistoryEnabled != oldValue else { return }
            defaults.set(hardwareBackgroundHistoryEnabled, forKey: Self.hardwareBackgroundHistoryEnabledDefaultsKey)
        }
    }

    /// Per-collector hardware cadence in whole seconds. Each hardware

    /// collector has a foreground and background target; the sampler picks

    /// one at a time (or the faster of the two while both are demanded).

    @Published var hardwareCPUUsageForegroundRefreshSeconds: Int = CollectionCollector.cpuUsage.foregroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareCPUUsageForegroundRefreshSeconds, to: CollectionCollector.cpuUsage.foregroundRange)
            if clamped != hardwareCPUUsageForegroundRefreshSeconds {
                hardwareCPUUsageForegroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareCPUUsageForegroundRefreshSeconds, forKey: Self.hardwareCPUUsageForegroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareCPUUsageBackgroundRefreshSeconds: Int = CollectionCollector.cpuUsage.backgroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareCPUUsageBackgroundRefreshSeconds, to: CollectionCollector.cpuUsage.backgroundRange)
            if clamped != hardwareCPUUsageBackgroundRefreshSeconds {
                hardwareCPUUsageBackgroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareCPUUsageBackgroundRefreshSeconds, forKey: Self.hardwareCPUUsageBackgroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareCPUFrequencyForegroundRefreshSeconds: Int = CollectionCollector.cpuFrequency.foregroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareCPUFrequencyForegroundRefreshSeconds, to: CollectionCollector.cpuFrequency.foregroundRange)
            if clamped != hardwareCPUFrequencyForegroundRefreshSeconds {
                hardwareCPUFrequencyForegroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareCPUFrequencyForegroundRefreshSeconds, forKey: Self.hardwareCPUFrequencyForegroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareCPUFrequencyBackgroundRefreshSeconds: Int = CollectionCollector.cpuFrequency.backgroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareCPUFrequencyBackgroundRefreshSeconds, to: CollectionCollector.cpuFrequency.backgroundRange)
            if clamped != hardwareCPUFrequencyBackgroundRefreshSeconds {
                hardwareCPUFrequencyBackgroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareCPUFrequencyBackgroundRefreshSeconds, forKey: Self.hardwareCPUFrequencyBackgroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareGPUUsageForegroundRefreshSeconds: Int = CollectionCollector.gpuUsage.foregroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareGPUUsageForegroundRefreshSeconds, to: CollectionCollector.gpuUsage.foregroundRange)
            if clamped != hardwareGPUUsageForegroundRefreshSeconds {
                hardwareGPUUsageForegroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareGPUUsageForegroundRefreshSeconds, forKey: Self.hardwareGPUUsageForegroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareGPUUsageBackgroundRefreshSeconds: Int = CollectionCollector.gpuUsage.backgroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareGPUUsageBackgroundRefreshSeconds, to: CollectionCollector.gpuUsage.backgroundRange)
            if clamped != hardwareGPUUsageBackgroundRefreshSeconds {
                hardwareGPUUsageBackgroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareGPUUsageBackgroundRefreshSeconds, forKey: Self.hardwareGPUUsageBackgroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareMemoryForegroundRefreshSeconds: Int = CollectionCollector.memory.foregroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareMemoryForegroundRefreshSeconds, to: CollectionCollector.memory.foregroundRange)
            if clamped != hardwareMemoryForegroundRefreshSeconds {
                hardwareMemoryForegroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareMemoryForegroundRefreshSeconds, forKey: Self.hardwareMemoryForegroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareMemoryBackgroundRefreshSeconds: Int = CollectionCollector.memory.backgroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareMemoryBackgroundRefreshSeconds, to: CollectionCollector.memory.backgroundRange)
            if clamped != hardwareMemoryBackgroundRefreshSeconds {
                hardwareMemoryBackgroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareMemoryBackgroundRefreshSeconds, forKey: Self.hardwareMemoryBackgroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareNetworkForegroundRefreshSeconds: Int = CollectionCollector.network.foregroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareNetworkForegroundRefreshSeconds, to: CollectionCollector.network.foregroundRange)
            if clamped != hardwareNetworkForegroundRefreshSeconds {
                hardwareNetworkForegroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareNetworkForegroundRefreshSeconds, forKey: Self.hardwareNetworkForegroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareNetworkBackgroundRefreshSeconds: Int = CollectionCollector.network.backgroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareNetworkBackgroundRefreshSeconds, to: CollectionCollector.network.backgroundRange)
            if clamped != hardwareNetworkBackgroundRefreshSeconds {
                hardwareNetworkBackgroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareNetworkBackgroundRefreshSeconds, forKey: Self.hardwareNetworkBackgroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareDiskForegroundRefreshSeconds: Int = CollectionCollector.diskThroughput.foregroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareDiskForegroundRefreshSeconds, to: CollectionCollector.diskThroughput.foregroundRange)
            if clamped != hardwareDiskForegroundRefreshSeconds {
                hardwareDiskForegroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareDiskForegroundRefreshSeconds, forKey: Self.hardwareDiskForegroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareDiskBackgroundRefreshSeconds: Int = CollectionCollector.diskThroughput.backgroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareDiskBackgroundRefreshSeconds, to: CollectionCollector.diskThroughput.backgroundRange)
            if clamped != hardwareDiskBackgroundRefreshSeconds {
                hardwareDiskBackgroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareDiskBackgroundRefreshSeconds, forKey: Self.hardwareDiskBackgroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareDiskCapacityForegroundRefreshSeconds: Int = CollectionCollector.diskCapacity.foregroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareDiskCapacityForegroundRefreshSeconds, to: CollectionCollector.diskCapacity.foregroundRange)
            if clamped != hardwareDiskCapacityForegroundRefreshSeconds {
                hardwareDiskCapacityForegroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareDiskCapacityForegroundRefreshSeconds, forKey: Self.hardwareDiskCapacityForegroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareDiskCapacityBackgroundRefreshSeconds: Int = CollectionCollector.diskCapacity.backgroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareDiskCapacityBackgroundRefreshSeconds, to: CollectionCollector.diskCapacity.backgroundRange)
            if clamped != hardwareDiskCapacityBackgroundRefreshSeconds {
                hardwareDiskCapacityBackgroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareDiskCapacityBackgroundRefreshSeconds, forKey: Self.hardwareDiskCapacityBackgroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareTemperatureForegroundRefreshSeconds: Int = CollectionCollector.temperature.foregroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareTemperatureForegroundRefreshSeconds, to: CollectionCollector.temperature.foregroundRange)
            if clamped != hardwareTemperatureForegroundRefreshSeconds {
                hardwareTemperatureForegroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareTemperatureForegroundRefreshSeconds, forKey: Self.hardwareTemperatureForegroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareTemperatureBackgroundRefreshSeconds: Int = CollectionCollector.temperature.backgroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareTemperatureBackgroundRefreshSeconds, to: CollectionCollector.temperature.backgroundRange)
            if clamped != hardwareTemperatureBackgroundRefreshSeconds {
                hardwareTemperatureBackgroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareTemperatureBackgroundRefreshSeconds, forKey: Self.hardwareTemperatureBackgroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareFanForegroundRefreshSeconds: Int = CollectionCollector.fan.foregroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareFanForegroundRefreshSeconds, to: CollectionCollector.fan.foregroundRange)
            if clamped != hardwareFanForegroundRefreshSeconds {
                hardwareFanForegroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareFanForegroundRefreshSeconds, forKey: Self.hardwareFanForegroundRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareFanBackgroundRefreshSeconds: Int = CollectionCollector.fan.backgroundDefaultSeconds {
        didSet {
            let clamped = Self.clamped(hardwareFanBackgroundRefreshSeconds, to: CollectionCollector.fan.backgroundRange)
            if clamped != hardwareFanBackgroundRefreshSeconds {
                hardwareFanBackgroundRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareFanBackgroundRefreshSeconds, forKey: Self.hardwareFanBackgroundRefreshSecondsDefaultsKey)
        }
    }

    // Legacy single-cadence accessors. They address the foreground value so
    // existing callers and old tests keep compiling; background has its own
    // explicit property.

    var hardwareCPUUsageRefreshSeconds: Int {
        get { hardwareCPUUsageForegroundRefreshSeconds }
        set { hardwareCPUUsageForegroundRefreshSeconds = newValue }
    }

    var hardwareCPUFrequencyRefreshSeconds: Int {
        get { hardwareCPUFrequencyForegroundRefreshSeconds }
        set { hardwareCPUFrequencyForegroundRefreshSeconds = newValue }
    }

    var hardwareGPUUsageRefreshSeconds: Int {
        get { hardwareGPUUsageForegroundRefreshSeconds }
        set { hardwareGPUUsageForegroundRefreshSeconds = newValue }
    }

    var hardwareMemoryRefreshSeconds: Int {
        get { hardwareMemoryForegroundRefreshSeconds }
        set { hardwareMemoryForegroundRefreshSeconds = newValue }
    }

    var hardwareNetworkRefreshSeconds: Int {
        get { hardwareNetworkForegroundRefreshSeconds }
        set { hardwareNetworkForegroundRefreshSeconds = newValue }
    }

    var hardwareDiskRefreshSeconds: Int {
        get { hardwareDiskForegroundRefreshSeconds }
        set { hardwareDiskForegroundRefreshSeconds = newValue }
    }

    var hardwareDiskCapacityRefreshSeconds: Int {
        get { hardwareDiskCapacityForegroundRefreshSeconds }
        set { hardwareDiskCapacityForegroundRefreshSeconds = newValue }
    }

    var hardwareTemperatureRefreshSeconds: Int {
        get { hardwareTemperatureForegroundRefreshSeconds }
        set { hardwareTemperatureForegroundRefreshSeconds = newValue }
    }

    var hardwareFanRefreshSeconds: Int {
        get { hardwareFanForegroundRefreshSeconds }
        set { hardwareFanForegroundRefreshSeconds = newValue }
    }
    /// Cadence for the high-usage app list. This is a preference: each list
    /// still enforces its own floor (GPU 1 s, CPU/network 2 s, memory 6 s).
    @Published var hardwareTopAppsRefreshSeconds: Int = SettingsStore.defaultHardwareTopAppsRefreshSeconds {
        didSet {
            let clamped = Self.clamped(hardwareTopAppsRefreshSeconds,
                                       to: CollectionCollector.topApps.cadenceRange)
            if clamped != hardwareTopAppsRefreshSeconds {
                hardwareTopAppsRefreshSeconds = clamped
                return
            }
            defaults.set(hardwareTopAppsRefreshSeconds, forKey: Self.hardwareTopAppsRefreshSecondsDefaultsKey)
        }
    }

    @Published var hardwareUIRefreshIntervalSeconds: Int = SettingsStore.defaultHardwareUIRefreshIntervalSeconds {
        didSet {
            let clamped = Self.clamped(hardwareUIRefreshIntervalSeconds,
                                       to: Self.hardwareUIRefreshIntervalRange)
            if clamped != hardwareUIRefreshIntervalSeconds {
                hardwareUIRefreshIntervalSeconds = clamped
                return
            }
            defaults.set(hardwareUIRefreshIntervalSeconds,
                         forKey: Self.hardwareUIRefreshIntervalSecondsDefaultsKey)
        }
    }

    func hardwareCadenceSeconds(for collector: CollectionCollector) -> Int {
        hardwareCadenceSeconds(for: collector, context: .foreground)
    }

    func hardwareCadenceSeconds(
        for collector: CollectionCollector,
        context: CollectionSamplingContext
    ) -> Int {
        func pair(_ foreground: Int, _ background: Int) -> Int {
            context == .foreground ? foreground : background
        }
        switch collector {
        case .cpuUsage:
            return pair(hardwareCPUUsageForegroundRefreshSeconds,
                        hardwareCPUUsageBackgroundRefreshSeconds)
        case .cpuFrequency:
            return pair(hardwareCPUFrequencyForegroundRefreshSeconds,
                        hardwareCPUFrequencyBackgroundRefreshSeconds)
        case .gpuUsage:
            return pair(hardwareGPUUsageForegroundRefreshSeconds,
                        hardwareGPUUsageBackgroundRefreshSeconds)
        case .memory:
            return pair(hardwareMemoryForegroundRefreshSeconds,
                        hardwareMemoryBackgroundRefreshSeconds)
        case .network:
            return pair(hardwareNetworkForegroundRefreshSeconds,
                        hardwareNetworkBackgroundRefreshSeconds)
        case .diskThroughput:
            return pair(hardwareDiskForegroundRefreshSeconds,
                        hardwareDiskBackgroundRefreshSeconds)
        case .diskCapacity:
            return pair(hardwareDiskCapacityForegroundRefreshSeconds,
                        hardwareDiskCapacityBackgroundRefreshSeconds)
        case .temperature:
            return pair(hardwareTemperatureForegroundRefreshSeconds,
                        hardwareTemperatureBackgroundRefreshSeconds)
        case .fan:
            return pair(hardwareFanForegroundRefreshSeconds,
                        hardwareFanBackgroundRefreshSeconds)
        case .topApps: return hardwareTopAppsRefreshSeconds
        case .appEnergy: return Int(highEnergyAppsRefreshIntervalSeconds.rounded())
        case .systemStatus: return Int(refreshIntervalOnBatterySeconds.rounded())
        case .batteryDetails: return CollectionCollector.batteryDetails.defaultSeconds
        }
    }

    func setHardwareCadenceSeconds(_ seconds: Int, for collector: CollectionCollector) {
        setHardwareCadenceSeconds(seconds, for: collector, context: .foreground)
    }

    func setHardwareCadenceSeconds(
        _ seconds: Int,
        for collector: CollectionCollector,
        context: CollectionSamplingContext
    ) {
        func setPair(_ foreground: inout Int, _ background: inout Int) {
            if context == .foreground {
                foreground = seconds
            } else {
                background = seconds
            }
        }
        switch collector {
        case .cpuUsage:
            setPair(&hardwareCPUUsageForegroundRefreshSeconds,
                    &hardwareCPUUsageBackgroundRefreshSeconds)
        case .cpuFrequency:
            setPair(&hardwareCPUFrequencyForegroundRefreshSeconds,
                    &hardwareCPUFrequencyBackgroundRefreshSeconds)
        case .gpuUsage:
            setPair(&hardwareGPUUsageForegroundRefreshSeconds,
                    &hardwareGPUUsageBackgroundRefreshSeconds)
        case .memory:
            setPair(&hardwareMemoryForegroundRefreshSeconds,
                    &hardwareMemoryBackgroundRefreshSeconds)
        case .network:
            setPair(&hardwareNetworkForegroundRefreshSeconds,
                    &hardwareNetworkBackgroundRefreshSeconds)
        case .diskThroughput:
            setPair(&hardwareDiskForegroundRefreshSeconds,
                    &hardwareDiskBackgroundRefreshSeconds)
        case .diskCapacity:
            setPair(&hardwareDiskCapacityForegroundRefreshSeconds,
                    &hardwareDiskCapacityBackgroundRefreshSeconds)
        case .temperature:
            setPair(&hardwareTemperatureForegroundRefreshSeconds,
                    &hardwareTemperatureBackgroundRefreshSeconds)
        case .fan:
            setPair(&hardwareFanForegroundRefreshSeconds,
                    &hardwareFanBackgroundRefreshSeconds)
        case .topApps: hardwareTopAppsRefreshSeconds = seconds
        case .appEnergy: highEnergyAppsRefreshIntervalSeconds = Double(seconds)
        case .systemStatus:
            refreshIntervalOnBatterySeconds = Double(seconds)
            refreshIntervalOnPowerSeconds = Double(seconds)
        case .batteryDetails: break
        }
    }

    /// The preset whose values match every user-editable cadence, or nil when
    /// at least one value has been changed individually.
    var currentSamplingPreset: CollectionPreset? {
        CollectionPreset.allCases.first { preset in
            let values = preset.values
            for collector in CollectionCollector.hardwareCollectors {
                guard let pair = values[collector],
                      pair.foreground == hardwareCadenceSeconds(for: collector, context: .foreground),
                      pair.background == hardwareCadenceSeconds(for: collector, context: .background)
                else { return false }
            }
            guard let topApps = values[.topApps],
                  topApps.foreground == hardwareTopAppsRefreshSeconds,
                  let appEnergy = values[.appEnergy],
                  appEnergy.foreground == Int(highEnergyAppsRefreshIntervalSeconds.rounded()),
                  let system = values[.systemStatus]
            else { return false }
            return Int(refreshIntervalOnBatterySeconds.rounded()) == system.foreground
                && Int(refreshIntervalOnPowerSeconds.rounded()) == system.foreground
        }
    }

    /// Applies all values of a preset. The caller is responsible for asking the
    /// sampler to reschedule once; `samplingCadencePublisher` coalesces the
    /// individual property writes.
    func applySamplingProfile(_ preset: CollectionPreset) {
        let values = preset.values
        for collector in CollectionCollector.hardwareCollectors {
            if let value = values[collector] {
                setHardwareCadenceSeconds(value.foreground, for: collector, context: .foreground)
                setHardwareCadenceSeconds(value.background, for: collector, context: .background)
            }
        }
        if let system = values[.systemStatus] {
            refreshIntervalOnBatterySeconds = Double(system.foreground)
            refreshIntervalOnPowerSeconds = Double(system.foreground)
        }
        if let topApps = values[.topApps] {
            hardwareTopAppsRefreshSeconds = topApps.foreground
        }
        if let appEnergy = values[.appEnergy] {
            highEnergyAppsRefreshIntervalSeconds = Double(appEnergy.foreground)
        }
    }

    /// Coalesced signal for any cadence change. `AppEnvironment` debounces this
    /// and asks the sampler to recompute once.
    var samplingCadencePublisher: AnyPublisher<Void, Never> {
        let merged: [AnyPublisher<Void, Never>] = [
            $hardwareCPUUsageForegroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareCPUUsageBackgroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareCPUFrequencyForegroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareCPUFrequencyBackgroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareGPUUsageForegroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareGPUUsageBackgroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareMemoryForegroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareMemoryBackgroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareNetworkForegroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareNetworkBackgroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareTemperatureForegroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareTemperatureBackgroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareFanForegroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareFanBackgroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareDiskForegroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareDiskBackgroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareDiskCapacityForegroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
            $hardwareDiskCapacityBackgroundRefreshSeconds.map { _ in () }.eraseToAnyPublisher(),
        ]
        return Publishers.MergeMany(merged).eraseToAnyPublisher()
    }

    /// How many minutes of hardware history the detail trend keeps. One of the
    /// shipped options; 3 minutes is the default.
    @Published var hardwareHistoryWindowMinutes: Int = SettingsStore.defaultHardwareHistoryWindowMinutes {
        didSet {
            guard Self.hardwareHistoryWindowOptions.contains(hardwareHistoryWindowMinutes) else {
                hardwareHistoryWindowMinutes = Self.defaultHardwareHistoryWindowMinutes
                return
            }
            defaults.set(hardwareHistoryWindowMinutes, forKey: Self.hardwareHistoryWindowMinutesDefaultsKey)
        }
    }

    /// The history window in seconds, for the sampler and chart.
    var hardwareHistoryWindowSeconds: TimeInterval { TimeInterval(hardwareHistoryWindowMinutes * 60) }

    /// Which blocks the status-panel hardware summary shows. Per-metric toggles
    /// were removed because the panel samples a fixed set; these two control the
    /// four rings and the bottom data row independently.
    @Published var showsHardwareRings: Bool = true {
        didSet { defaults.set(showsHardwareRings, forKey: Self.showsHardwareRingsDefaultsKey) }
    }

    @Published var showsHardwareSummaryRow: Bool = true {
        didSet { defaults.set(showsHardwareSummaryRow, forKey: Self.showsHardwareSummaryRowDefaultsKey) }
    }

    /// Whether hardware detail pages show the ranked top-application list. The
    /// list runs a process-table sample per tick, so turning it off removes that
    /// cost while the charts keep updating.
    @Published var showsHardwareTopApps: Bool = true {
        didSet { defaults.set(showsHardwareTopApps, forKey: Self.showsHardwareTopAppsDefaultsKey) }
    }

    /// Network trend scale: false = auto (window peak x1.15), true = fixed to
    /// the download/upload caps.
    @Published var hardwareNetworkChartFixedScale: Bool = false {
        didSet { defaults.set(hardwareNetworkChartFixedScale, forKey: Self.hardwareNetworkChartFixedScaleDefaultsKey) }
    }

    /// Which ring cards the status-panel hardware summary shows. Hiding one lets
    /// the rest divide the row width evenly; at least one stays on so a block
    /// never collapses silently while its master toggle is on.
    @Published private(set) var enabledHardwareRingSlots: Set<HardwareRingSlot> {
        didSet {
            defaults.set(
                enabledHardwareRingSlots.map(\.rawValue).sorted(),
                forKey: Self.enabledHardwareRingSlotsDefaultsKey
            )
        }
    }

    /// Which bottom info-bar metrics the status-panel hardware summary shows.
    @Published private(set) var enabledHardwareSummaryMetrics: Set<HardwareSummaryMetric> {
        didSet {
            defaults.set(
                enabledHardwareSummaryMetrics.map(\.rawValue).sorted(),
                forKey: Self.enabledHardwareSummaryMetricsDefaultsKey
            )
        }
    }

    /// What the RAM ring shows: consumed, remaining, or memory pressure.
    @Published var memoryRingDisplayMode: MemoryRingDisplayMode {
        didSet { defaults.set(memoryRingDisplayMode.rawValue, forKey: Self.memoryRingDisplayModeDefaultsKey) }
    }

    /// Whether the "Memory Used" figure counts purgeable pages. Off (the
    /// default) subtracts them so the number reads lower; on matches Activity
    /// Monitor.
    @Published var includesPurgeableInMemoryUsed: Bool = false {
        didSet {
            defaults.set(includesPurgeableInMemoryUsed,
                         forKey: Self.includesPurgeableInMemoryUsedDefaultsKey)
        }
    }

    /// Whether the SSD ring reads as consumed or remaining (default consumed).
    @Published var ssdRingDisplayMode: RingValueDisplayMode {
        didSet { defaults.set(ssdRingDisplayMode.rawValue, forKey: Self.ssdRingDisplayModeDefaultsKey) }
    }

    /// Whether the four panel rings carry their progress across the top gap
    /// instead of the gap absorbing it: the visible left half reads 0–50% and
    /// the right half 50–100%, so the percentage in the gap never hides progress
    /// (#375). Mirrors the menu-bar battery ring's split-gap option.
    @Published var hardwareRingSplitGapProgress: Bool = false {
        didSet {
            defaults.set(
                hardwareRingSplitGapProgress,
                forKey: Self.hardwareRingSplitGapProgressDefaultsKey
            )
        }
    }

    /// Whether the SSD ring's top percentage pools the internal disk with the
    /// external volumes the user ticked in Settings. Off (default) keeps the
    /// percentage on the startup volume alone.
    @Published var hardwareSSDIncludeExternalInPercent: Bool = false {
        didSet {
            defaults.set(
                hardwareSSDIncludeExternalInPercent,
                forKey: Self.hardwareSSDIncludeExternalInPercentDefaultsKey
            )
        }
    }

    /// Mount paths of the external volumes the user ticked to include in the SSD
    /// ring's external total (and, when enabled, its percentage). Device-specific
    /// state, so it is intentionally excluded from settings export/import.
    @Published var hardwareSSDExternalVolumePaths: Set<String> = [] {
        didSet {
            defaults.set(
                hardwareSSDExternalVolumePaths.sorted(),
                forKey: Self.hardwareSSDExternalVolumePathsDefaultsKey
            )
        }
    }

    func setHardwareSSDExternalVolume(path: String, included: Bool) {
        if included {
            hardwareSSDExternalVolumePaths.insert(path)
        } else {
            hardwareSSDExternalVolumePaths.remove(path)
        }
    }

    /// Master switch for CPU/GPU temperature sampling. Off means no SMC or HID
    /// temperature reads anywhere; panel rings fall back to frequency (CPU) or a dash.
    @Published var hardwareTemperatureMonitoringEnabled: Bool = true {
        didSet {
            defaults.set(hardwareTemperatureMonitoringEnabled,
                         forKey: Self.hardwareTemperatureMonitoringEnabledDefaultsKey)
            if !hardwareTemperatureMonitoringEnabled {
                normalizeIconMetricsForTemperatureAvailability()
            }
        }
    }

    /// What the CPU ring shows in its center. CPU frequency is an IOReport
    /// estimate; GPU has no reliable unprivileged frequency source, so only the
    /// CPU setting offers the frequency option.
    @Published var cpuRingCenterContent: HardwareRingCenterContent = .temperature {
        didSet { defaults.set(cpuRingCenterContent.rawValue, forKey: Self.cpuRingCenterContentDefaultsKey) }
    }

    /// Kept separate for forward compatibility; the UI currently only offers
    /// temperature for the GPU ring.
    @Published var gpuRingCenterContent: HardwareRingCenterContent = .temperature {
        didSet { defaults.set(gpuRingCenterContent.rawValue, forKey: Self.gpuRingCenterContentDefaultsKey) }
    }

    /// Persist usable CPU/GPU metrics for both icon slots when monitoring is off.
    /// Re-enabling monitoring keeps the fallback selection until the user edits it.
    private func normalizeIconMetricsForTemperatureAvailability() {
        let normalized = hardwareRingConfiguration.replacingUnavailableTemperatures()
        if normalized != hardwareRingConfiguration {
            hardwareRingConfiguration = normalized
        }
        let metric = bottomIndicatorMetric.withoutCPUGPUTemperature
        if bottomIndicatorMetric != metric {
            bottomIndicatorMetric = metric
        }
        let centerMetric = connectionCenterMetric.withoutCPUGPUTemperature
        if connectionCenterMetric != centerMetric {
            connectionCenterMetric = centerMetric
        }
    }

    /// Turn one ring card on or off. The final remaining ring cannot be removed.
    func setHardwareRingSlot(_ slot: HardwareRingSlot, enabled: Bool) {
        if enabled {
            enabledHardwareRingSlots.insert(slot)
        } else if enabledHardwareRingSlots.count > 1 {
            enabledHardwareRingSlots.remove(slot)
        }
    }

    /// Turn one bottom info-bar metric on or off. The final remaining item
    /// cannot be removed.
    func setHardwareSummaryMetric(_ metric: HardwareSummaryMetric, enabled: Bool) {
        if enabled {
            enabledHardwareSummaryMetrics.insert(metric)
        } else if enabledHardwareSummaryMetrics.count > 1 {
            enabledHardwareSummaryMetrics.remove(metric)
        }
    }

    /// Replace the whole enabled set (settings import). Ignores an empty set so a
    /// transfer can never leave a block with nothing to draw.
    func setEnabledHardwareRingSlots(_ slots: Set<HardwareRingSlot>) {
        guard !slots.isEmpty else { return }
        enabledHardwareRingSlots = slots
    }

    func setEnabledHardwareSummaryMetrics(_ metrics: Set<HardwareSummaryMetric>) {
        guard !metrics.isEmpty else { return }
        enabledHardwareSummaryMetrics = metrics
    }

    @Published var bluetoothAudioIconChoiceRawValue: String {
        didSet { defaults.set(bluetoothAudioIconChoiceRawValue, forKey: Self.bluetoothAudioIconChoiceDefaultsKey) }
    }

    var bluetoothAudioIconChoice: BluetoothAudioIconChoice {
        get {
            BluetoothAudioIconChoice.persisted(bluetoothAudioIconChoiceRawValue) { symbol in
                SymbolFallback.isAvailable(symbol)
            }
        }
        set { bluetoothAudioIconChoiceRawValue = newValue.rawValue }
    }

    @Published var wifiSymbolScale: Double {
        didSet {
            let clamped = Self.clampedWifiSymbolScale(wifiSymbolScale)
            guard clamped == wifiSymbolScale else {
                wifiSymbolScale = clamped
                return
            }
            persist(clamped, forKey: Self.wifiSymbolScaleDefaultsKey)
        }
    }

    /// Unified middle-icon size: the Bluetooth centre glyph now shares the same
    /// scale as the Wi-Fi glyph, input-source icon and numeric content.
    var bluetoothSymbolScale: Double {
        get { wifiSymbolScale }
        set { wifiSymbolScale = newValue }
    }

    @Published var volumeDisplayStyle: VolumeDisplayStyle {
        didSet {
            defaults.set(volumeDisplayStyle.rawValue, forKey: Self.volumeDisplayStyleDefaultsKey)
        }
    }

    /// Which quantity the bottom indicator shows. Independent of
    /// `volumeDisplayStyle`, which only chooses the dots/arc artwork. Kept as a
    /// separate persisted key so an upgrade keeps the stored volume style and
    /// the indicator still defaults to volume.
    @Published var bottomIndicatorSource: BottomIndicatorSource {
        didSet {
            defaults.set(bottomIndicatorSource.rawValue, forKey: Self.bottomIndicatorSourceDefaultsKey)
            synchronizeSlotBindingFromLegacySettings(for: .footer)
        }
    }

    /// The hardware-monitor metric drawn when `bottomIndicatorSource == .metric`.
    /// Only meaningful in that mode; changing it never rewrites the source or the
    /// persisted slot binding (the metric rides the runtime inputs, not the
    /// binding), but it must still publish so the menu bar re-resolves.
    @Published var bottomIndicatorMetric: BottomIndicatorMetric {
        didSet {
            let metric = hardwareTemperatureMonitoringEnabled
                ? bottomIndicatorMetric : bottomIndicatorMetric.withoutCPUGPUTemperature
            if metric != bottomIndicatorMetric {
                bottomIndicatorMetric = metric
            }
            defaults.set(metric.rawValue, forKey: Self.bottomIndicatorMetricDefaultsKey)
        }
    }

    /// The style used when the bottom source is `.metric` (defaults to arc).
    @Published var metricBottomIndicatorStyle: VolumeDisplayStyle {
        didSet {
            defaults.set(metricBottomIndicatorStyle.rawValue,
                         forKey: Self.metricBottomIndicatorStyleDefaultsKey)
        }
    }

    /// The style used when the bottom source is `.wifi`.
    @Published var wifiBottomIndicatorStyle: VolumeDisplayStyle {
        didSet {
            defaults.set(wifiBottomIndicatorStyle.rawValue,
                         forKey: Self.wifiBottomIndicatorStyleDefaultsKey)
        }
    }

    /// The style used when the bottom source is `.battery`.
    @Published var batteryBottomIndicatorStyle: VolumeDisplayStyle {
        didSet {
            defaults.set(batteryBottomIndicatorStyle.rawValue,
                         forKey: Self.batteryBottomIndicatorStyleDefaultsKey)
        }
    }

    /// The dot/arc style one bottom source draws with. Every source is
    /// independent; `.volume` keeps the original `volumeDisplayStyle` key.
    func bottomIndicatorStyle(for source: BottomIndicatorSource) -> VolumeDisplayStyle {
        Self.iconBottomIndicatorStyle(
            for: source,
            volume: volumeDisplayStyle,
            wifi: wifiBottomIndicatorStyle,
            battery: batteryBottomIndicatorStyle,
            metric: metricBottomIndicatorStyle
        )
    }

    /// The dot/arc style the currently selected bottom source draws with.
    var effectiveBottomIndicatorStyle: VolumeDisplayStyle {
        bottomIndicatorStyle(for: bottomIndicatorSource)
    }

    @Published var ringShape: IconRingShape {
        didSet {
            guard ringShape != oldValue else { return }
            defaults.set(ringShape.rawValue, forKey: Self.ringShapeDefaultsKey)
        }
    }

    @Published var ringStrokeStyle: RingStrokeStyle {
        didSet {
            defaults.set(ringStrokeStyle.rawValue, forKey: Self.ringStrokeStyleDefaultsKey)
        }
    }

    @Published var refreshIntervalSeconds: Double {
        didSet {
            let clamped = Self.clampedRefreshInterval(refreshIntervalSeconds)
            guard clamped == refreshIntervalSeconds else {
                refreshIntervalSeconds = clamped
                return
            }
            defaults.set(clamped, forKey: Self.refreshIntervalDefaultsKey)
        }
    }

    /// Refresh cadence while the Mac runs on battery (#255). Kept separate from
    /// the wall-power cadence so a laptop can poll faster on battery than when
    /// plugged in, or the other way round.
    @Published var refreshIntervalOnBatterySeconds: Double {
        didSet {
            let clamped = Self.clampedDualRefreshInterval(refreshIntervalOnBatterySeconds)
            guard clamped == refreshIntervalOnBatterySeconds else {
                refreshIntervalOnBatterySeconds = clamped
                return
            }
            defaults.set(clamped, forKey: Self.refreshIntervalOnBatteryDefaultsKey)
        }
    }

    /// Refresh cadence while the Mac runs on wall power (#255). Desktops with no
    /// battery always use this value.
    @Published var refreshIntervalOnPowerSeconds: Double {
        didSet {
            let clamped = Self.clampedDualRefreshInterval(refreshIntervalOnPowerSeconds)
            guard clamped == refreshIntervalOnPowerSeconds else {
                refreshIntervalOnPowerSeconds = clamped
                return
            }
            defaults.set(clamped, forKey: Self.refreshIntervalOnPowerDefaultsKey)
        }
    }

    @Published var maxVisibleOutputDevices: Int {
        didSet {
            let clamped = Self.clampedOutputDeviceLimit(maxVisibleOutputDevices)
            guard clamped == maxVisibleOutputDevices else {
                maxVisibleOutputDevices = clamped
                return
            }
            defaults.set(clamped, forKey: Self.maxVisibleOutputDevicesDefaultsKey)
        }
    }

    @Published var alwaysShowsAllOutputDevices: Bool {
        didSet {
            defaults.set(
                alwaysShowsAllOutputDevices,
                forKey: Self.alwaysShowsAllOutputDevicesDefaultsKey
            )
        }
    }

    @Published var maxVisibleInputDevices: Int {
        didSet {
            let clamped = Self.clampedInputDeviceLimit(maxVisibleInputDevices)
            guard clamped == maxVisibleInputDevices else {
                maxVisibleInputDevices = clamped
                return
            }
            defaults.set(clamped, forKey: Self.maxVisibleInputDevicesDefaultsKey)
        }
    }

    @Published var alwaysShowsAllInputDevices: Bool {
        didSet {
            defaults.set(
                alwaysShowsAllInputDevices,
                forKey: Self.alwaysShowsAllInputDevicesDefaultsKey
            )
        }
    }

    @Published private(set) var outputDeviceOrder: [String] {
        didSet {
            defaults.set(outputDeviceOrder, forKey: Self.outputDeviceOrderDefaultsKey)
        }
    }

    /// UIDs of output devices the user unchecked in Settings. The status panel
    /// leaves them out unless one is the active output.
    @Published private(set) var hiddenOutputDeviceUIDs: Set<String> {
        didSet {
            defaults.set(Array(hiddenOutputDeviceUIDs), forKey: Self.hiddenOutputDeviceUIDsDefaultsKey)
        }
    }

    @Published private(set) var inputDeviceOrder: [String] {
        didSet {
            defaults.set(inputDeviceOrder, forKey: Self.inputDeviceOrderDefaultsKey)
        }
    }

    /// UIDs of input devices the user unchecked in Settings. The Audio Input
    /// section leaves them out unless one is the current input.
    @Published private(set) var hiddenInputDeviceUIDs: Set<String> {
        didSet {
            defaults.set(Array(hiddenInputDeviceUIDs), forKey: Self.hiddenInputDeviceUIDsDefaultsKey)
        }
    }

    @Published private(set) var externalVolumeConfigurations: [String: ExternalVolumeConfiguration] {
        didSet {
            guard !externalVolumeConfigurations.isEmpty,
                  let data = try? JSONEncoder().encode(externalVolumeConfigurations)
            else {
                defaults.removeObject(forKey: Self.externalVolumeConfigurationsDefaultsKey)
                return
            }
            defaults.set(data, forKey: Self.externalVolumeConfigurationsDefaultsKey)
        }
    }

    @Published private(set) var externalBrightnessConfigurations: [String: ExternalBrightnessConfiguration] {
        didSet {
            guard !externalBrightnessConfigurations.isEmpty,
                  let data = try? JSONEncoder().encode(externalBrightnessConfigurations)
            else {
                defaults.removeObject(forKey: Self.externalBrightnessConfigurationsDefaultsKey)
                return
            }
            defaults.set(data, forKey: Self.externalBrightnessConfigurationsDefaultsKey)
        }
    }

    /// Display IDs the user unchecked in the Brightness settings tab. The
    /// status panel's brightness section leaves those displays out entirely.
    @Published private(set) var hiddenBrightnessDisplayIDs: Set<String> {
        didSet {
            defaults.set(
                Array(hiddenBrightnessDisplayIDs),
                forKey: Self.hiddenBrightnessDisplayIDsDefaultsKey
            )
        }
    }

    /// Whether BetterDisplay-backed displays should use BetterDisplay's
    /// combined-brightness scale instead of the hardware scale. See
    /// `useBetterDisplayCombinedBrightnessDefaultsKey`.
    @Published var useBetterDisplayCombinedBrightness: Bool {
        didSet {
            defaults.set(
                useBetterDisplayCombinedBrightness,
                forKey: Self.useBetterDisplayCombinedBrightnessDefaultsKey
            )
        }
    }

    @Published var showsBluetoothDeviceList: Bool {
        didSet {
            defaults.set(
                showsBluetoothDeviceList,
                forKey: Self.showsBluetoothDeviceListDefaultsKey
            )
        }
    }

    @Published var maxVisibleBluetoothDevices: Int {
        didSet {
            let clamped = Self.clampedBluetoothDeviceLimit(maxVisibleBluetoothDevices)
            guard clamped == maxVisibleBluetoothDevices else {
                maxVisibleBluetoothDevices = clamped
                return
            }
            defaults.set(clamped, forKey: Self.maxVisibleBluetoothDevicesDefaultsKey)
        }
    }

    @Published private(set) var bluetoothDeviceOrder: [String] {
        didSet {
            defaults.set(bluetoothDeviceOrder, forKey: Self.bluetoothDeviceOrderDefaultsKey)
        }
    }

    @Published private(set) var nearbyBLESelections: [NearbyBLEDeviceSelection] {
        didSet {
            guard let data = try? JSONEncoder().encode(nearbyBLESelections) else { return }
            defaults.set(data, forKey: Self.nearbyBLEConsentDefaultsKey)
        }
    }

    @Published var hidesGhostBluetoothDevices: Bool {
        didSet {
            defaults.set(hidesGhostBluetoothDevices, forKey: Self.hidesGhostBluetoothDevicesDefaultsKey)
        }
    }

    @Published var hiddenBluetoothDeviceAddresses: Set<String> {
        didSet {
            defaults.set(Array(hiddenBluetoothDeviceAddresses), forKey: Self.hiddenBluetoothDeviceAddressesDefaultsKey)
        }
    }

    /// Normalized addresses of ghost devices the user has explicitly revealed,
    /// overriding the automatic ghost filter for those devices. Ghost devices are
    /// hidden by default, so this set starts empty; the user opens individual
    /// ones from Settings without showing every unpaired device at once.
    @Published var revealedGhostBluetoothDeviceAddresses: Set<String> {
        didSet {
            defaults.set(
                Array(revealedGhostBluetoothDeviceAddresses),
                forKey: Self.revealedGhostBluetoothDeviceAddressesDefaultsKey
            )
        }
    }

    /// The Bluetooth device whose icon replaces the network icon, by its
    /// normalized address. `nil` follows the current Bluetooth audio output —
    /// the original behavior and the default. Only the picker's highlight reads
    /// the address; the icon itself draws `bluetoothNetworkIconSymbolName`.
    @Published var bluetoothNetworkIconDeviceAddress: String? {
        didSet {
            defaults.set(
                bluetoothNetworkIconDeviceAddress,
                forKey: Self.bluetoothNetworkIconDeviceAddressDefaultsKey
            )
        }
    }

    /// The SF Symbol the picked device resolved to when it was chosen, stored
    /// so the icon pipeline needs no live device list: `iconAppearancePublisher`
    /// stays settings-only, and the menu bar and the Dock draw what the picker
    /// showed. Set together with the address through
    /// `setBluetoothNetworkIconDevice(address:symbolName:)`.
    @Published var bluetoothNetworkIconSymbolName: String? {
        didSet {
            defaults.set(
                bluetoothNetworkIconSymbolName,
                forKey: Self.bluetoothNetworkIconSymbolNameDefaultsKey
            )
        }
    }

    @Published private(set) var popupSectionOrder: [PopupSection] {
        didSet {
            defaults.set(
                popupSectionOrder.map(\.rawValue),
                forKey: Self.popupSectionOrderDefaultsKey
            )
        }
    }

    @Published private(set) var enabledPopupSections: Set<PopupSection> {
        didSet {
            defaults.set(
                enabledPopupSections.map(\.rawValue).sorted(),
                forKey: Self.enabledPopupSectionsDefaultsKey
            )
            if !enabledPopupSections.contains(.quickActions) {
                PersonalActions.shared.stopHiddenActions(keeping: [])
            }
        }
    }

    @Published private(set) var hardwareMonitorMetricOrder: [HardwareMonitorMetric] {
        didSet {
            defaults.set(
                hardwareMonitorMetricOrder.map(\.rawValue),
                forKey: Self.hardwareMonitorMetricOrderDefaultsKey
            )
        }
    }

    @Published private(set) var enabledHardwareMonitorMetrics: Set<HardwareMonitorMetric> {
        didSet {
            defaults.set(
                enabledHardwareMonitorMetrics.map(\.rawValue).sorted(),
                forKey: Self.enabledHardwareMonitorMetricsDefaultsKey
            )
        }
    }

    /// Card metrics in display order, filtered to the enabled ones.
    var visibleHardwareMetrics: [HardwareMonitorMetric] {
        hardwareMonitorMetricOrder.filter { enabledHardwareMonitorMetrics.contains($0) }
    }

    @Published var popupPanelScrollAdjustsVolume: Bool {
        didSet {
            defaults.set(
                popupPanelScrollAdjustsVolume,
                forKey: Self.popupPanelScrollAdjustsVolumeDefaultsKey
            )
        }
    }

    /// Whether the wheel over a panel level slider (volume, brightness, audio
    /// input) changes its value. When off, those sliders let the wheel scroll
    /// the panel instead, so a long panel can be scrolled without changing a
    /// level by accident (issue #417).
    @Published var popupPanelScrollWheelAdjustsSliders: Bool {
        didSet {
            defaults.set(
                popupPanelScrollWheelAdjustsSliders,
                forKey: Self.popupPanelScrollWheelAdjustsSlidersDefaultsKey
            )
        }
    }

    @Published var popupPanelSliderScrollTrigger: PopupSliderScrollTrigger {
        didSet {
            defaults.set(
                popupPanelSliderScrollTrigger.rawValue,
                forKey: Self.popupPanelSliderScrollTriggerDefaultsKey
            )
        }
    }

    @Published var returnsToSummaryOnOpen: Bool {
        didSet {
            defaults.set(
                returnsToSummaryOnOpen,
                forKey: Self.returnsToSummaryOnOpenDefaultsKey
            )
        }
    }

    /// Positive phrasing of `returnsToSummaryOnOpen` for the settings UI: when
    /// on, a detail page that was open when the panel closed comes back the
    /// next time the panel opens, in whichever presentation mode is active.
    var restoresPanelDetailsOnOpen: Bool {
        get { !returnsToSummaryOnOpen }
        set { returnsToSummaryOnOpen = !newValue }
    }

    @Published var showsPanelDetailsAlongside: Bool {
        didSet {
            defaults.set(
                showsPanelDetailsAlongside,
                forKey: Self.showsPanelDetailsAlongsideDefaultsKey
            )
        }
    }

    /// Issue #355: hover the menu-bar icon to show the panel, leave to hide it.
    @Published var showsPanelOnHover: Bool {
        didSet {
            defaults.set(
                showsPanelOnHover,
                forKey: Self.showsPanelOnHoverDefaultsKey
            )
        }
    }

    @Published var statusPanelBoldTextEnabled: Bool {
        didSet {
            defaults.set(
                statusPanelBoldTextEnabled,
                forKey: Self.statusPanelBoldTextDefaultsKey
            )
        }
    }

    @Published var statusPanelMediumTextEnabled: Bool {
        didSet {
            defaults.set(
                statusPanelMediumTextEnabled,
                forKey: Self.statusPanelMediumTextDefaultsKey
            )
        }
    }

    /// Applies the single "Bold panel text" settings switch. One control drives
    /// both weight tiers so the panel matches the classic, heavier look: on
    /// enables semibold titles/values *and* medium-weight captions; off returns
    /// both to regular. Kept here as one method so no surface can set only half
    /// the pair and leave the panel half-bold.
    func applyPanelBoldTextToggle(_ enabled: Bool) {
        statusPanelBoldTextEnabled = enabled
        statusPanelMediumTextEnabled = enabled
    }

    @Published var statusPanelBoldAllTextEnabled: Bool {
        didSet {
            defaults.set(
                statusPanelBoldAllTextEnabled,
                forKey: Self.statusPanelBoldAllTextDefaultsKey
            )
        }
    }

    @Published var statusPanelAllTextWeight: StatusPanelAllTextWeight {
        didSet {
            defaults.set(
                statusPanelAllTextWeight.rawValue,
                forKey: Self.statusPanelAllTextWeightDefaultsKey
            )
        }
    }

    var effectiveStatusPanelAllTextWeight: StatusPanelAllTextWeight? {
        statusPanelBoldAllTextEnabled ? statusPanelAllTextWeight : nil
    }

    @Published var keepsPanelOpenWhenOpeningSettings: Bool {
        didSet {
            defaults.set(
                keepsPanelOpenWhenOpeningSettings,
                forKey: Self.keepsPanelOpenWhenOpeningSettingsDefaultsKey
            )
        }
    }

    @Published var popupVolumeScrollDirection: PopupVolumeScrollDirection {
        didSet {
            defaults.set(
                popupVolumeScrollDirection.rawValue,
                forKey: Self.popupVolumeScrollDirectionDefaultsKey
            )
        }
    }

    @Published var popupVolumeNaturalScrolling: Bool {
        didSet {
            defaults.set(
                popupVolumeNaturalScrolling,
                forKey: Self.popupVolumeNaturalScrollingDefaultsKey
            )
        }
    }

    @Published var popupScrollWheelStepPercent: Double {
        didSet {
            let valid = Self.validatedPopupScrollWheelStepPercent(popupScrollWheelStepPercent)
            if valid != popupScrollWheelStepPercent { popupScrollWheelStepPercent = valid }
            defaults.set(valid, forKey: Self.popupScrollWheelStepPercentDefaultsKey)
        }
    }

    /// The stored app-level choice for the scroll-to-change-volume tick.
    ///
    /// `nil` means the user has never toggled it, and the effective value
    /// follows the macOS system switch. Once they toggle it, this holds an
    /// explicit value that wins over the system switch (#194).
    @Published var popupVolumeScrollFeedbackOverride: Bool? {
        didSet {
            if let popupVolumeScrollFeedbackOverride {
                defaults.set(
                    popupVolumeScrollFeedbackOverride,
                    forKey: Self.popupVolumeScrollFeedbackDefaultsKey
                )
            } else {
                defaults.removeObject(forKey: Self.popupVolumeScrollFeedbackDefaultsKey)
            }
        }
    }

    /// The switch value the settings row and the player should use.
    var popupVolumeScrollFeedback: Bool {
        popupVolumeScrollFeedbackOverride
            ?? SystemVolumeFeedbackPreference.isEnabled(in: defaults)
    }

    /// Records an explicit choice, leaving the "follow the system" state behind.
    func setPopupVolumeScrollFeedbackOverride(_ enabled: Bool) {
        popupVolumeScrollFeedbackOverride = enabled
    }

    var visiblePopupSections: [PopupSection] {
        popupSectionOrder.filter { enabledPopupSections.contains($0) }
    }

    var refreshInterval: Duration {
        .seconds(Int(refreshIntervalSeconds.rounded()))
    }

    /// The effective fallback cadence for a Mac that is (or is not) on wall
    /// power (#255). A Mac with no battery has no battery mode, so callers pass
    /// `true` for it and get the wall-power cadence.
    func refreshInterval(forPluggedIn pluggedIn: Bool) -> Duration {
        let seconds = pluggedIn
            ? refreshIntervalOnPowerSeconds
            : refreshIntervalOnBatterySeconds
        return .seconds(Int(seconds.rounded()))
    }

    var visibleOutputDeviceLimit: Int? {
        alwaysShowsAllOutputDevices ? nil : maxVisibleOutputDevices
    }

    var visibleInputDeviceLimit: Int? {
        alwaysShowsAllInputDevices ? nil : maxVisibleInputDevices
    }

    var bluetoothDeviceListOptions: BluetoothDeviceListOptions {
        BluetoothDeviceListOptions(
            showsList: showsBluetoothDeviceList,
            maxVisibleDevices: maxVisibleBluetoothDevices,
            order: bluetoothDeviceOrder,
            hidesGhostDevices: hidesGhostBluetoothDevices,
            hiddenDeviceAddresses: hiddenBluetoothDeviceAddresses,
            revealedGhostDeviceAddresses: revealedGhostBluetoothDeviceAddresses
        )
    }

    var outputDeviceListPreferences: AudioOutputListPreferences {
        AudioOutputListPreferences(
            order: outputDeviceOrder,
            hiddenUIDs: hiddenOutputDeviceUIDs,
            visibleLimit: visibleOutputDeviceLimit
        )
    }

    var inputDeviceListPreferences: AudioInputListPreferences {
        AudioInputListPreferences(
            order: inputDeviceOrder,
            hiddenUIDs: hiddenInputDeviceUIDs,
            visibleLimit: visibleInputDeviceLimit
        )
    }

    /// The Settings order list, in the saved order. Hidden devices keep their
    /// place here; only the status panel filters them out.
    func orderedOutputDevices(_ devices: [AudioOutputDevice]) -> [AudioOutputDevice] {
        OutputDeviceListPresentation.orderedDevices(devices, using: outputDeviceOrder)
    }

    func externalVolumeConfiguration(for uid: String) -> ExternalVolumeConfiguration {
        let uid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty else { return .default }
        return externalVolumeConfigurations[uid] ?? .default
    }

    func setExternalVolumeConfiguration(
        _ configuration: ExternalVolumeConfiguration,
        for uid: String
    ) {
        let uid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty else { return }

        var updated = externalVolumeConfigurations
        if let sanitized = configuration.sanitized(), sanitized != .default {
            updated[uid] = sanitized
        } else {
            updated.removeValue(forKey: uid)
        }
        guard updated != externalVolumeConfigurations else { return }
        externalVolumeConfigurations = updated
    }

    func externalBrightnessConfiguration(for displayID: String) -> ExternalBrightnessConfiguration {
        let displayID = displayID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !displayID.isEmpty else { return .automatic }
        return externalBrightnessConfigurations[displayID] ?? .automatic
    }

    func setExternalBrightnessConfiguration(
        _ configuration: ExternalBrightnessConfiguration,
        for displayID: String
    ) {
        let displayID = displayID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !displayID.isEmpty else { return }

        var updated = externalBrightnessConfigurations
        if let sanitized = configuration.sanitized() {
            // Persist every explicit choice, including direct DDC. Removing a
            // direct-DDC entry would turn the display back into automatic.
            updated[displayID] = sanitized
        } else {
            updated.removeValue(forKey: displayID)
        }
        guard updated != externalBrightnessConfigurations else { return }
        externalBrightnessConfigurations = updated
    }

    func setBrightnessDisplayHidden(_ displayID: String, hidden: Bool) {
        let displayID = displayID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !displayID.isEmpty else { return }
        var updated = hiddenBrightnessDisplayIDs
        if hidden {
            updated.insert(displayID)
        } else {
            updated.remove(displayID)
        }
        guard updated != hiddenBrightnessDisplayIDs else { return }
        hiddenBrightnessDisplayIDs = updated
    }

    func moveOutputDevices(
        fromOffsets source: IndexSet,
        toOffset destination: Int,
        in devices: [AudioOutputDevice]
    ) {
        guard let reordered = Self.movedDeviceUIDs(
            devices.map(\.uid),
            fromOffsets: source,
            toOffset: destination
        ) else { return }
        outputDeviceOrder = Self.mergedDeviceOrder(reordered, previous: outputDeviceOrder)
    }

    /// Shows or hides one output device in the status panel. Hiding never
    /// reorders the list, so the saved order stays independent of the checkbox.
    func setOutputDeviceHidden(_ uid: String, hidden: Bool) {
        guard !uid.isEmpty else { return }
        if hidden {
            hiddenOutputDeviceUIDs.insert(uid)
        } else {
            hiddenOutputDeviceUIDs.remove(uid)
        }
    }

    func moveInputDevices(
        fromOffsets source: IndexSet,
        toOffset destination: Int,
        in devices: [AudioInputDevice]
    ) {
        guard let reordered = Self.movedDeviceUIDs(
            devices.map(\.uid),
            fromOffsets: source,
            toOffset: destination
        ) else { return }
        inputDeviceOrder = Self.mergedDeviceOrder(reordered, previous: inputDeviceOrder)
    }

    /// Shows or hides one input device in the Audio Input section. Hiding never
    /// reorders the list, so the saved order stays independent of the checkbox.
    func setInputDeviceHidden(_ uid: String, hidden: Bool) {
        guard !uid.isEmpty else { return }
        if hidden {
            hiddenInputDeviceUIDs.insert(uid)
        } else {
            hiddenInputDeviceUIDs.remove(uid)
        }
    }

    /// The UIDs of `devices` after a drag, or `nil` for an out-of-range move.
    /// Devices without a UID take part in the move but are not saved.
    private static func movedDeviceUIDs(
        _ uids: [String?],
        fromOffsets source: IndexSet,
        toOffset destination: Int
    ) -> [String]? {
        guard !source.isEmpty,
              source.allSatisfy({ uids.indices.contains($0) }),
              (0...uids.count).contains(destination) else {
            return nil
        }

        let moved = source.map { uids[$0] }
        var reordered = uids.enumerated()
            .filter { !source.contains($0.offset) }
            .map(\.element)
        let insertionOffset = destination - source.filter { $0 < destination }.count
        reordered.insert(contentsOf: moved, at: min(insertionOffset, reordered.count))
        return reordered.compactMap { $0 }
    }

    /// Rebuilds a saved device order from the devices on screen. A remembered
    /// device that is absent right now stays right after the device it followed
    /// before, so AirPods that are disconnected while the list is rearranged
    /// keep their place instead of dropping to the end when they reconnect.
    static func mergedDeviceOrder(_ displayed: [String], previous: [String]) -> [String] {
        var merged = displayed
        var placed = Set(displayed)
        var anchor: String?
        for uid in previous {
            if placed.insert(uid).inserted {
                let index = anchor.flatMap { merged.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
                merged.insert(uid, at: index)
            }
            anchor = uid
        }
        return merged
    }

    func moveBluetoothDevices(
        fromOffsets source: IndexSet,
        toOffset destination: Int,
        in devices: [BluetoothDevice]
    ) {
        guard !source.isEmpty,
              source.allSatisfy({ devices.indices.contains($0) }),
              (0...devices.count).contains(destination) else {
            return
        }

        let movedDevices = source.map { devices[$0] }
        let remainingDevices = devices.enumerated()
            .filter { !source.contains($0.offset) }
            .map(\.element)
        let insertionOffset = destination - source.filter { $0 < destination }.count

        var reorderedDevices = remainingDevices
        reorderedDevices.insert(
            contentsOf: movedDevices,
            at: min(insertionOffset, reorderedDevices.count)
        )
        bluetoothDeviceOrder = reorderedDevices.map {
            BluetoothDeviceIdentity.preferenceKey($0.id)
        }
    }

    /// Hides or reveals a single device in the status-panel list, by its
    /// normalized address. Manual hides are independent of the automatic
    /// "hide devices not in System Settings" filter, so a device the user hides
    /// stays hidden whatever the profiler reports next.
    func setBluetoothDeviceHidden(_ address: String, hidden: Bool) {
        let key = BluetoothDeviceIdentity.preferenceKey(address)
        guard !key.isEmpty else { return }
        if hidden {
            hiddenBluetoothDeviceAddresses.insert(key)
        } else {
            hiddenBluetoothDeviceAddresses.remove(key)
        }
    }

    /// Reveals or re-hides a single ghost device from the automatic
    /// "hide devices not in System Settings" filter, by its normalized address.
    /// Ghost devices are hidden by default; the user opens individual ones here
    /// without turning the global filter off (which would reveal every unpaired
    /// device at once). Revealing is a no-op for non-ghost devices.
    func setBluetoothGhostRevealed(_ address: String, revealed: Bool) {
        let key = BluetoothDeviceIdentity.preferenceKey(address)
        guard !key.isEmpty else { return }
        if revealed {
            revealedGhostBluetoothDeviceAddresses.insert(key)
        } else {
            revealedGhostBluetoothDeviceAddresses.remove(key)
        }
    }

    func setNearbyBLEDeviceSelected(_ candidate: NearbyBLEDeviceCandidate, selected: Bool) {
        let rowID = BluetoothDeviceIdentity.bleRowID(candidate.id)
        if selected {
            if let index = nearbyBLESelections.firstIndex(where: { $0.id == candidate.id }) {
                nearbyBLESelections[index].name = candidate.name
                nearbyBLESelections[index].vendor = candidate.vendor
            } else {
                nearbyBLESelections.append(NearbyBLEDeviceSelection(
                    id: candidate.id,
                    name: candidate.name,
                    vendor: candidate.vendor,
                    model: nil
                ))
            }
            if !bluetoothDeviceOrder.contains(rowID) {
                bluetoothDeviceOrder.append(rowID)
            }
            hiddenBluetoothDeviceAddresses.remove(rowID)
            revealedGhostBluetoothDeviceAddresses.remove(rowID)
        } else {
            nearbyBLESelections.removeAll { $0.id == candidate.id }
            bluetoothDeviceOrder.removeAll { BluetoothDeviceIdentity.preferenceKey($0) == rowID }
            hiddenBluetoothDeviceAddresses.remove(rowID)
            revealedGhostBluetoothDeviceAddresses.remove(rowID)
        }
    }

    /// A valid battery response is the only event that creates or refreshes a
    /// persisted nearby row. Row hide/order preferences remain keyed by UUID.
    func updateNearbyBLEMetadata(_ devices: [NearbyBluetoothBatteryDevice]) {
        var updated = nearbyBLESelections
        var changed = false
        for device in devices where (0...100).contains(device.batteryLevel) {
            guard !device.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if let index = updated.firstIndex(where: { $0.id == device.id }) {
                updated[index].name = device.name
                updated[index].vendor = .apple
                if let model = device.model { updated[index].model = model }
                updated[index].batteryLevel = device.batteryLevel
                updated[index].batteryLastUpdated = device.lastUpdated
            } else {
                updated.append(NearbyBLEDeviceSelection(
                    id: device.id,
                    name: device.name,
                    vendor: .apple,
                    model: device.model,
                    batteryLevel: device.batteryLevel,
                    batteryLastUpdated: device.lastUpdated
                ))
                let rowID = BluetoothDeviceIdentity.bleRowID(device.id)
                if !bluetoothDeviceOrder.contains(rowID) { bluetoothDeviceOrder.append(rowID) }
            }
            changed = true
        }
        guard changed, updated != nearbyBLESelections else { return }
        nearbyBLESelections = updated
    }


    func movePopupSections(
        fromOffsets source: IndexSet,
        toOffset destination: Int
    ) {
        guard !source.isEmpty,
              source.allSatisfy({ popupSectionOrder.indices.contains($0) }),
              (0...popupSectionOrder.count).contains(destination) else {
            return
        }

        let movedSections = source.map { popupSectionOrder[$0] }
        let remainingSections = popupSectionOrder.enumerated()
            .filter { !source.contains($0.offset) }
            .map(\.element)
        let insertionOffset = destination - source.filter { $0 < destination }.count

        var reorderedSections = remainingSections
        reorderedSections.insert(
            contentsOf: movedSections,
            at: min(insertionOffset, reorderedSections.count)
        )
        popupSectionOrder = reorderedSections
    }

    func setPopupSection(_ section: PopupSection, enabled: Bool) {
        if enabled {
            enabledPopupSections.insert(section)
        } else {
            enabledPopupSections.remove(section)
        }
    }

    // MARK: - Quick actions (#395)

    func isQuickActionEnabled(_ action: QuickActionID) -> Bool {
        quickActionIDs.contains(action)
    }

    /// Checks or unchecks one action in the single Settings list. Unchecking
    /// only removes it from the panel (and keeps its place in the list order),
    /// so rechecking later restores it where the user left it.
    func setQuickAction(_ action: QuickActionID, enabled: Bool) {
        if enabled {
            guard quickActionOrder.contains(action),
                  !quickActionIDs.contains(action) else { return }
            let membership = Set(quickActionIDs + [action])
            quickActionIDs = quickActionOrder.filter { membership.contains($0) }
        } else {
            guard quickActionIDs.contains(action) else { return }
            quickActionIDs.removeAll { $0 == action }
        }
    }

    /// Reorders the whole list (enabled and hidden actions together), then
    /// keeps the panel's enabled subset in the same order. The source and
    /// destination are the offsets the SwiftUI `List` reports.
    func moveQuickActions(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !source.isEmpty,
              source.allSatisfy({ quickActionOrder.indices.contains($0) }),
              (0...quickActionOrder.count).contains(destination) else {
            return
        }
        let enabled = Set(quickActionIDs)
        let moved = source.map { quickActionOrder[$0] }
        let remaining = quickActionOrder.enumerated()
            .filter { !source.contains($0.offset) }
            .map(\.element)
        let insertionOffset = destination - source.filter { $0 < destination }.count
        var reordered = remaining
        reordered.insert(contentsOf: moved, at: min(insertionOffset, reordered.count))
        quickActionOrder = reordered
        quickActionIDs = reordered.filter { enabled.contains($0) }
    }

    func moveHardwareMonitorMetrics(fromOffsets source: IndexSet, toOffset destination: Int) {
        guard !source.isEmpty,
              source.allSatisfy({ hardwareMonitorMetricOrder.indices.contains($0) }),
              (0...hardwareMonitorMetricOrder.count).contains(destination) else { return }
        let moved = source.map { hardwareMonitorMetricOrder[$0] }
        let remaining = hardwareMonitorMetricOrder.enumerated()
            .filter { !source.contains($0.offset) }
            .map(\.element)
        let insertionOffset = destination - source.filter { $0 < destination }.count
        var reordered = remaining
        reordered.insert(contentsOf: moved, at: min(insertionOffset, reordered.count))
        hardwareMonitorMetricOrder = reordered
    }

    /// Enabling/disabling one tile. The last enabled tile cannot be turned off,
    /// so an enabled card always has something to draw.
    func setHardwareMonitorMetric(_ metric: HardwareMonitorMetric, enabled: Bool) {
        if enabled {
            enabledHardwareMonitorMetrics.insert(metric)
        } else if enabledHardwareMonitorMetrics.count > 1 {
            enabledHardwareMonitorMetrics.remove(metric)
        }
    }

    var isBatterySymbolSizeEnabled: Bool {
        Self.batterySymbolSizeIsEnabled(
            onBattery: batteryOnBatteryMarker,
            charging: batteryChargingMarker,
            connected: batteryConnectedMarker,
            noBattery: batteryNoBatteryMarker
        )
    }

    /// The single rule behind `isBatterySymbolSizeEnabled`, shared with the
    /// instance editors so both read the same answer from the layered fields.
    static func batterySymbolSizeIsEnabled(
        onBattery: BatteryTopMarker,
        charging: BatteryTopMarker,
        connected: BatteryTopMarker,
        noBattery: BatteryTopMarker
    ) -> Bool {
        [onBattery, charging, connected, noBattery].contains { $0 != .hidden }
    }

    /// Re-reads the macOS charge limit into the full-ring level.
    ///
    /// Called on launch and whenever the follow toggle is switched on. A limit
    /// the plist does not carry, or a plist that no longer parses, leaves the
    /// level exactly where it was: the setting follows the system when it can
    /// and silently stays manual when it cannot, rather than resetting the
    /// user's level on a read failure.
    ///
    /// - Parameter url: The plist to read. Injectable so tests can record one
    ///   instead of depending on what this Mac happens to be set to.
    func applySystemChargeLimit(from url: URL? = nil) {
        // The test seam wins when it is set, so a test never reads whatever
        // limit the machine running it happens to be set to.
        let url = url ?? chargeLimitURLForTesting
        let limit = url.map { SystemChargeLimitReader.chargeLimit(from: $0) }
            ?? SystemChargeLimitReader.chargeLimit()
        guard let limit else {
            batteryFullThresholdReadFailed = true
            return
        }
        batteryFullThreshold = Double(limit)
        batteryFullThresholdReadFailed = false
    }

    /// Fills the restore-limit slider in from the system. Like
    /// `applySystemChargeLimit`, this is a one-shot convenience: nothing
    /// re-reads the plist behind the user's back afterwards.
    func applySystemChargeToFullRestoreLimit(from url: URL? = nil) {
        let url = url ?? chargeLimitURLForTesting
        let limit = url.map { SystemChargeLimitReader.chargeLimit(from: $0) }
            ?? SystemChargeLimitReader.chargeLimit()
        guard let limit,
              Self.chargeToFullRestoreLimitRange.contains(Double(limit)) else {
            return
        }
        chargeToFullRestoreLimit = Double(limit)
    }

    var batteryIconOptions: BatteryIconOptions {
        BatteryIconOptions(
            showsChargingEffect: showsChargingEffect,
            showsChargingBoltHeartbeat: showsChargingBoltHeartbeat,
            splitGapProgress: batterySplitGapProgress,
            usesStatusColors: usesBatteryStatusColors,
            criticalThreshold: Int(batteryCriticalThreshold.rounded()),
            fullThreshold: Int(batteryFullThreshold.rounded()),
            textScale: batterySymbolScale * BatteryIconOptions.defaultTextScale,
            ringStrokeScale: ringStrokeStyle.scale,
            batteryStatusColors: batteryStatusColors,
            onBatteryMarker: batteryOnBatteryMarker,
            chargingMarker: batteryChargingMarker,
            connectedMarker: batteryConnectedMarker,
            noBatteryMarker: batteryNoBatteryMarker,
            monochromeCharging: monochromeChargingRing
        )
    }

    var connectionIconOptions: ConnectionIconOptions {
        ConnectionIconOptions(
            showsWiFiIconForEthernet: showsWiFiIconForEthernet,
            showsWiFiIconForHotspot: showsWiFiIconForHotspot,
            showsWiFiIconForTemporaryConnection: showsWiFiIconForTemporaryConnection,
            showsWiFiIconForInternetSharing: showsWiFiIconForInternetSharing,
            centerSource: connectionCenterSource,
            centerMetric: connectionCenterMetric,
            centerCustomIcon: connectionCenterCustomIcon,
            prioritizesNetworkErrors: prioritizesNetworkErrors,
            wifiScale: wifiSymbolScale
        )
    }

    /// Bluetooth volume-colour-only options for the settings previews. Visual
    /// option cards must ignore the picked Bluetooth device symbol/choice (only
    /// the main live preview uses those), but they still need the volume colour.
    var bluetoothVolumePreviewOptions: BluetoothAudioIconOptions {
        BluetoothAudioIconOptions(
            usesVolumeColor: usesBluetoothAudioVolumeColor,
            volumeColorRole: bluetoothVolumeColorRole
        )
    }

    var bluetoothAudioIconOptions: BluetoothAudioIconOptions {
        BluetoothAudioIconOptions(
            iconColor: bluetoothIconColor,
            usesVolumeColor: usesBluetoothAudioVolumeColor,
            symbolScale: wifiSymbolScale,
            networkIconSymbolOverride: bluetoothNetworkIconSymbolName,
            iconChoice: bluetoothAudioIconChoice,
            volumeColorRole: bluetoothVolumeColorRole
        )
    }

    /// Picks which Bluetooth device's icon replaces the network icon.
    ///
    /// The address and the resolved symbol are stored together so the choice is
    /// atomic: the picker highlights by address while the icon draws the symbol
    /// the device resolved to at pick time. `nil` for both returns to the
    /// default — the current Bluetooth audio output.
    func setBluetoothNetworkIconDevice(address: String?, symbolName: String?) {
        bluetoothNetworkIconDeviceAddress = address
        bluetoothNetworkIconSymbolName = symbolName
    }

    var volumeIconOptions: VolumeIconOptions {
        VolumeIconOptions(
            displayStyle: volumeDisplayStyle,
            ringStrokeScale: ringStrokeStyle.scale
        )
    }

    let defaults: UserDefaults
    private let persistCoalescingInterval: Duration
    /// Whether this bundle is a development build (carries a
    /// `STDevelopmentCodename`). Injectable so tests can exercise both the
    /// development and the packaged-release behaviour of developer-only features
    /// such as the listening-mode preview.
    let isDevelopmentBuild: Bool
    private var pendingPersistValues: [String: Any] = [:]
    private var pendingPersistTask: Task<Void, Never>?
    private var isCoalescingSliderWrite = false

    /// Persists any coalesced slider writes now. Called on termination; the
    /// timer normally drains them.
    func flushPendingPersists() {
        pendingPersistTask?.cancel()
        pendingPersistTask = nil
        for (key, value) in pendingPersistValues {
            defaults.set(value, forKey: key)
        }
        pendingPersistValues.removeAll(keepingCapacity: false)
    }

    /// Stores a high-frequency write (a slider that publishes per frame) once
    /// per coalescing interval. The in-memory property is already current, so
    /// previews and the icon do not wait for the write.
    func schedulePersist(_ value: Any, forKey key: String) {
        pendingPersistValues[key] = value
        guard pendingPersistTask == nil else { return }
        let interval = persistCoalescingInterval
        pendingPersistTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: interval)
            } catch {
                return
            }
            guard let self else { return }
            self.pendingPersistTask = nil
            self.flushPendingPersists()
        }
    }

    private func persist(_ value: Any, forKey key: String) {
        if isCoalescingSliderWrite {
            schedulePersist(value, forKey: key)
        } else {
            // An immediate write is newer than anything a drag left pending;
            // the timer must not overwrite it.
            pendingPersistValues.removeValue(forKey: key)
            defaults.set(value, forKey: key)
        }
    }

    /// The defaults domain this settings object owns, exposed so panel-level
    /// caches (such as the device-list layout snapshots) persist in the same
    /// domain and tests get isolated suites for free.
    var userDefaults: UserDefaults { defaults }

    func updateTrustedAppleDeviceMetadata(_ candidates: [AppleDeviceCandidate]) {
        var values = Dictionary(
            trustedAppleDeviceMetadata.filter(\.isVerifiedTrustedAppleDevice).map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        for candidate in candidates where candidate.isVerifiedTrustedAppleDevice {
            guard let existing = values[candidate.id] else {
                values[candidate.id] = candidate
                continue
            }
            let transports = ([MobileBatteryTransport.usb, .network] as [MobileBatteryTransport]).filter {
                existing.transports.contains($0) || candidate.transports.contains($0)
            }
            values[candidate.id] = AppleDeviceCandidate(
                id: candidate.id,
                name: candidate.name,
                model: candidate.model ?? existing.model,
                transports: transports,
                trustRequired: false,
                evidence: candidate.evidence
            )
        }
        let updated = values.values.sorted { $0.id.rowID < $1.id.rowID }
        guard updated != trustedAppleDeviceMetadata else { return }
        trustedAppleDeviceMetadata = updated
    }

    init(
        defaults: UserDefaults = .standard,
        systemChargeLimit: () -> Int? = { SystemChargeLimitReader.chargeLimit() },
        persistCoalescingInterval: Duration = .milliseconds(250),
        isDevelopmentBuild: Bool = AppMetadata.isDevelopmentBuild,
        backgroundUITestingForcesHardwareMonitor: Bool = false,
        systemLiquidGlassTranslucencyReader: @escaping () -> Double = {
            LiquidGlassAppearance.systemTranslucency()
        }
    ) {
        self.systemLiquidGlassTranslucencyReader = systemLiquidGlassTranslucencyReader
        self.systemLiquidGlassTranslucency = LiquidGlassAppearance.clampedTranslucency(
            systemLiquidGlassTranslucencyReader()
        )
        self.defaults = defaults
        self.persistCoalescingInterval = persistCoalescingInterval
        self.isDevelopmentBuild = isDevelopmentBuild
        self.statusPanelShortcut = defaults
            .data(forKey: Self.statusPanelShortcutDefaultsKey)
            .flatMap { try? JSONDecoder().decode(StatusPanelShortcut.self, from: $0) }
        let appleMigration = AppleDeviceSettingsMigration.migrate(defaults: defaults)
        let hadLegacyInstallMarker =
            defaults.bool(forKey: Self.sparkleHasLaunchedBeforeDefaultsKey)
            || defaults.bool(forKey: Self.hasSeenIconGuideDefaultsKey)
            || defaults.bool(forKey: Self.hasCompletedIconGuideOnboardingDefaultsKey)
        if let storedConsentVersion = defaults.object(
            forKey: Self.telemetryConsentVersionDefaultsKey
        ) as? Int {
            self.telemetryConsentVersion = storedConsentVersion
            self.sharesAnonymousAnalytics = defaults.bool(
                forKey: Self.sharesAnonymousAnalyticsDefaultsKey
            )
        } else if hadLegacyInstallMarker {
            self.telemetryConsentVersion = TelemetryConsent.currentVersion
            self.sharesAnonymousAnalytics = false
            defaults.set(false, forKey: Self.sharesAnonymousAnalyticsDefaultsKey)
            defaults.set(
                TelemetryConsent.currentVersion,
                forKey: Self.telemetryConsentVersionDefaultsKey
            )
        } else {
            self.telemetryConsentVersion = 0
            self.sharesAnonymousAnalytics = false
            defaults.set(false, forKey: Self.sharesAnonymousAnalyticsDefaultsKey)
            defaults.set(0, forKey: Self.telemetryConsentVersionDefaultsKey)
        }
        let storedTrustedMetadata = Self.decodedTrustedAppleDeviceMetadata(
            defaults.data(forKey: Self.trustedAppleDeviceMetadataDefaultsKey)
        )
        if defaults.object(forKey: Self.hasCompletedIconGuideOnboardingDefaultsKey) != nil {
            self.hasCompletedIconGuideOnboarding = defaults.bool(
                forKey: Self.hasCompletedIconGuideOnboardingDefaultsKey
            )
        } else {
            // Sparkle writes this before its first update check. AppDelegate requests
            // onboarding before starting Sparkle, so its presence identifies upgrades.
            let isExistingInstallation =
                defaults.bool(forKey: Self.sparkleHasLaunchedBeforeDefaultsKey)
                || defaults.bool(forKey: Self.hasSeenIconGuideDefaultsKey)
            self.hasCompletedIconGuideOnboarding = isExistingInstallation
            defaults.set(
                isExistingInstallation,
                forKey: Self.hasCompletedIconGuideOnboardingDefaultsKey
            )
        }
        let storedIconSize = (defaults.object(forKey: Self.iconSizeDefaultsKey) as? NSNumber)?.doubleValue
        let storedRingShape = defaults.string(forKey: Self.ringShapeDefaultsKey)
        let storedCriticalThreshold = (defaults.object(forKey: Self.batteryCriticalThresholdDefaultsKey) as? NSNumber)?.doubleValue
        let storedFullThreshold = (defaults.object(forKey: Self.batteryFullThresholdDefaultsKey) as? NSNumber)?.doubleValue
        let storedRestoreLimit = (defaults.object(
            forKey: Self.chargeToFullRestoreLimitDefaultsKey
        ) as? NSNumber)?.doubleValue
        let storedBatterySymbolScale = (defaults.object(forKey: Self.batterySymbolScaleDefaultsKey) as? NSNumber)?.doubleValue
        let storedOutputDeviceLimit = (defaults.object(forKey: Self.maxVisibleOutputDevicesDefaultsKey) as? NSNumber)?.intValue
        let storedInputDeviceLimit = (defaults.object(forKey: Self.maxVisibleInputDevicesDefaultsKey) as? NSNumber)?.intValue
        let storedBluetoothDeviceLimit = (defaults.object(
            forKey: Self.maxVisibleBluetoothDevicesDefaultsKey
        ) as? NSNumber)?.intValue
        let storedBluetoothDeviceOrder = defaults.stringArray(
            forKey: Self.bluetoothDeviceOrderDefaultsKey
        ) ?? []
        let storedNearbyBLESelections = Self.decodedNearbyBLESelections(
            defaults.data(forKey: Self.nearbyBLEConsentDefaultsKey)
        )
        let storedHidesGhostBluetoothDevices = defaults.object(
            forKey: Self.hidesGhostBluetoothDevicesDefaultsKey
        ) as? Bool ?? true
        let storedHiddenBluetoothDeviceAddresses = Set(
            defaults.stringArray(forKey: Self.hiddenBluetoothDeviceAddressesDefaultsKey) ?? []
        )
        let storedRevealedGhostBluetoothDeviceAddresses = Set(
            defaults.stringArray(forKey: Self.revealedGhostBluetoothDeviceAddressesDefaultsKey) ?? []
        )
        let storedRefreshInterval = (defaults.object(forKey: Self.refreshIntervalDefaultsKey) as? NSNumber)?.doubleValue
        let storedRefreshOnBattery = (defaults.object(
            forKey: Self.refreshIntervalOnBatteryDefaultsKey
        ) as? NSNumber)?.doubleValue
        let storedRefreshOnPower = (defaults.object(
            forKey: Self.refreshIntervalOnPowerDefaultsKey
        ) as? NSNumber)?.doubleValue
        let storedWifiSymbolScale = (defaults.object(forKey: Self.wifiSymbolScaleDefaultsKey) as? NSNumber)?.doubleValue
        let storedVolumeDisplayStyle = defaults.string(forKey: Self.volumeDisplayStyleDefaultsKey)
        let storedBottomIndicatorSource = defaults.string(forKey: Self.bottomIndicatorSourceDefaultsKey)
        let storedBottomIndicatorMetric = defaults.string(forKey: Self.bottomIndicatorMetricDefaultsKey)
        let storedMetricBottomIndicatorStyle = defaults.string(forKey: Self.metricBottomIndicatorStyleDefaultsKey)
        let storedWifiBottomIndicatorStyle = defaults.string(forKey: Self.wifiBottomIndicatorStyleDefaultsKey)
        let storedBatteryBottomIndicatorStyle = defaults.string(forKey: Self.batteryBottomIndicatorStyleDefaultsKey)
        let storedRingStrokeStyle = defaults.string(forKey: Self.ringStrokeStyleDefaultsKey)
        let storedOutputDeviceOrder = defaults.stringArray(forKey: Self.outputDeviceOrderDefaultsKey) ?? []
        let storedHiddenOutputDeviceUIDs = Set(
            defaults.stringArray(forKey: Self.hiddenOutputDeviceUIDsDefaultsKey) ?? []
        )
        let storedInputDeviceOrder = defaults.stringArray(forKey: Self.inputDeviceOrderDefaultsKey) ?? []
        let storedHiddenInputDeviceUIDs = Set(
            defaults.stringArray(forKey: Self.hiddenInputDeviceUIDsDefaultsKey) ?? []
        )
        let storedHiddenBrightnessDisplayIDs = Set(
            defaults.stringArray(forKey: Self.hiddenBrightnessDisplayIDsDefaultsKey) ?? []
        )
        let storedExternalVolumeConfigurations = Self.decodedExternalVolumeConfigurations(
            defaults.data(forKey: Self.externalVolumeConfigurationsDefaultsKey)
        )
        let storedExternalBrightnessConfigurations = Self.decodedExternalBrightnessConfigurations(
            defaults.data(forKey: Self.externalBrightnessConfigurationsDefaultsKey)
        )
        let storedPopupSectionOrder = defaults.stringArray(
            forKey: Self.popupSectionOrderDefaultsKey
        )
        let storedEnabledPopupSections = defaults.stringArray(
            forKey: Self.enabledPopupSectionsDefaultsKey
        )
        let storedQuickActionOrder = defaults.stringArray(
            forKey: Self.quickActionOrderDefaultsKey
        )
        let storedQuickActionIDs = defaults.stringArray(
            forKey: Self.quickActionIDsDefaultsKey
        )
        let storedQuickActionColumns = defaults.string(
            forKey: Self.quickActionColumnsDefaultsKey
        )
        let storedQuickActionTileHeight = defaults.string(
            forKey: Self.quickActionTileHeightDefaultsKey
        )
        // Only read to migrate a pre-#395 installation. The stored list, once
        // present, is authoritative and this value is never consulted again.
        let legacyShowsKeepScreenButton = defaults.object(
            forKey: Self.showsKeepScreenButtonDefaultsKey
        ) as? Bool ?? true
        let legacyShowsLidSleepButton = defaults.object(
            forKey: Self.showsLidSleepButtonDefaultsKey
        ) as? Bool ?? true
        let storedHardwareMetricOrder = defaults.stringArray(
            forKey: Self.hardwareMonitorMetricOrderDefaultsKey
        )
        let storedEnabledHardwareMetrics = defaults.stringArray(
            forKey: Self.enabledHardwareMonitorMetricsDefaultsKey
        )
        let storedLegacyPopupScrollScope = defaults.string(
            forKey: Self.legacyPopupVolumeScrollScopeDefaultsKey
        )
        let storedLegacyPopupScrollMaster = defaults.object(
            forKey: Self.legacyPopupScrollAdjustsVolumeDefaultsKey
        ) as? Bool
        let storedPopupVolumeScrollDirection = defaults.string(
            forKey: Self.popupVolumeScrollDirectionDefaultsKey
        )

        let storedAppIconPlacement = defaults.string(forKey: Self.appIconPlacementDefaultsKey)
        let legacyVisibility = AppIconVisibility(
            legacy: storedAppIconPlacement.flatMap(AppIconPlacement.init(rawValue:)) ?? .menuBar
        )
        self.appIconVisibility = AppIconVisibility(
            showsDockIcon: defaults.object(forKey: Self.showsDockIconDefaultsKey) as? Bool
                ?? legacyVisibility.showsDockIcon,
            showsMenuBarIcons: defaults.object(forKey: Self.showsMenuBarIconsDefaultsKey) as? Bool
                ?? legacyVisibility.showsMenuBarIcons,
            showsMenuBarTextInstances: defaults.object(
                forKey: Self.showsMenuBarTextInstancesDefaultsKey
            ) as? Bool ?? legacyVisibility.showsMenuBarTextInstances
        )
        let storedDockIconBackgroundPreference = defaults.string(
            forKey: Self.dockIconBackgroundPreferenceDefaultsKey
        )
        self.dockIconBackgroundPreference = storedDockIconBackgroundPreference
            .flatMap(DockIconBackgroundPreference.init(rawValue:))
            ?? .system
        let storedStatusTrioAppearance = defaults.string(
            forKey: Self.statusTrioAppearanceDefaultsKey
        )
        self.statusTrioAppearance = storedStatusTrioAppearance
            .flatMap(StatusTrioAppearance.init(rawValue:))
            ?? .system
        let storedPanelBackgroundStyle = defaults.string(
            forKey: Self.panelBackgroundStyleDefaultsKey
        )
        self.panelBackgroundStyle = PanelBackgroundStyle.resolved(
            storedPanelBackgroundStyle.flatMap(PanelBackgroundStyle.init(rawValue:))
        )
        let storedLiquidGlassTranslucency = defaults.object(
            forKey: Self.panelLiquidGlassTranslucencyDefaultsKey
        ) as? Double
        let initialLiquidGlassTranslucency = LiquidGlassAppearance.clampedTranslucency(
            storedLiquidGlassTranslucency ?? LiquidGlassAppearance.defaultTranslucency
        )
        self.panelLiquidGlassTranslucency = initialLiquidGlassTranslucency
        if LiquidGlassPreset.matching(translucency: initialLiquidGlassTranslucency) == .custom {
            self.lastCustomLiquidGlassTranslucency = initialLiquidGlassTranslucency
        }
        self.panelLiquidGlassUsesAccentTint = defaults.bool(
            forKey: Self.panelLiquidGlassUsesAccentTintDefaultsKey
        )
        self.panelLiquidGlassUsesSystemTranslucency = defaults.bool(
            forKey: Self.panelLiquidGlassUsesSystemTranslucencyDefaultsKey
        )
        let storedLiquidGlassLayout = defaults.string(
            forKey: Self.panelLiquidGlassLayoutDefaultsKey
        )
        self.panelLiquidGlassLayout = storedLiquidGlassLayout
            .flatMap(LiquidGlassLayout.init(rawValue:))
            ?? .unified
        self.panelOpenAnimation = defaults.string(
            forKey: Self.panelOpenAnimationDefaultsKey
        ).flatMap(PanelOpenAnimation.init(rawValue:)) ?? .fade
        let storedPanelLevelSliderColor = defaults.string(
            forKey: Self.panelLevelSliderColorDefaultsKey
        )
        self.panelLevelSliderColor = storedPanelLevelSliderColor
            .map(PanelLevelSliderColorSelection.init(storageValue:))
            ?? .default
        self.panelLevelSliderMatchesBrightnessThickness = defaults.object(
            forKey: Self.panelLevelSliderMatchesBrightnessThicknessDefaultsKey
        ) as? Bool ?? false
        let storedMenuBarRightClickAction = defaults.string(
            forKey: Self.menuBarRightClickActionDefaultsKey
        )
        self.menuBarRightClickAction = storedMenuBarRightClickAction
            .flatMap(MenuBarRightClickAction.init(rawValue:))
            ?? .contextMenu
        self.iconSize = Self.clampedIconSize(storedIconSize ?? Self.defaultIconSize)
        self.ringShape = storedRingShape.flatMap(IconRingShape.init(rawValue:)) ?? Self.defaultRingShape
        // #315 migration inputs: the old two booleans plus the connected choice.
        let legacyShowsPercentage = defaults.object(forKey: Self.showsBatteryPercentageDefaultsKey) as? Bool ?? true
        self.showsBatteryPowerFlow = defaults.object(forKey: Self.showsBatteryPowerFlowDefaultsKey) as? Bool ?? true
        self.useBetterDisplayCombinedBrightness = defaults.object(
            forKey: Self.useBetterDisplayCombinedBrightnessDefaultsKey
        ) as? Bool ?? false
        self.showsBatteryPowerInfoBar = defaults.object(forKey: Self.showsBatteryPowerInfoBarDefaultsKey) as? Bool ?? false
        self.allowLidSleepOnBattery = defaults.object(forKey: Self.allowLidSleepOnBatteryDefaultsKey) as? Bool ?? true
        self.autoDisableLidSleepOnLowBattery = defaults.object(forKey: Self.autoDisableLidSleepOnLowBatteryDefaultsKey) as? Bool ?? true
        self.turnsOffBuiltinDisplayOnLidClose = defaults.object(
            forKey: Self.turnsOffBuiltinDisplayOnLidCloseDefaultsKey
        ) as? Bool ?? true
        self.showsHighEnergyApps = defaults.object(forKey: Self.showsHighEnergyAppsDefaultsKey) as? Bool ?? false
        self.highEnergyAppsRefreshIntervalSeconds = Self.clampedHighEnergyAppsRefreshInterval(
            defaults.object(forKey: Self.highEnergyAppsRefreshIntervalDefaultsKey) as? Double
                ?? Self.defaultHighEnergyAppsRefreshIntervalSeconds
        )
        self.showsChargeToFullNowButton = defaults.object(
            forKey: Self.showsChargeToFullNowButtonDefaultsKey
        ) as? Bool ?? true
        self.enablesChargeToFullCancel = defaults.object(
            forKey: Self.enablesChargeToFullCancelDefaultsKey
        ) as? Bool ?? false
        self.showsLegacyChargeToFullButton = defaults.object(
            forKey: Self.showsLegacyChargeToFullButtonDefaultsKey
        ) as? Bool ?? false
        self.legacySleepPolicy = (defaults.string(forKey: Self.legacySleepPolicyDefaultsKey)
            .flatMap(LegacySleepPolicy.init(rawValue:))) ?? .pauseCharging
        self.showsBatteryPowerModeButtons = defaults.object(
            forKey: Self.showsBatteryPowerModeButtonsDefaultsKey
        ) as? Bool ?? true
        let legacyShowsCharging = defaults.object(forKey: Self.showsChargingIndicatorDefaultsKey) as? Bool ?? true
        let legacyChargingEffect = defaults.object(
            forKey: Self.showsChargingEffectDefaultsKey
        ) as? Bool
        let storedMenuBarChargingEffect = defaults.object(
            forKey: Self.showsMenuBarChargingEffectDefaultsKey
        ) as? Bool
        let storedDockChargingEffect = defaults.object(
            forKey: Self.showsDockChargingEffectDefaultsKey
        ) as? Bool
        let resolvedMenuBarChargingEffect =
            storedMenuBarChargingEffect ?? legacyChargingEffect ?? true
        let resolvedDockChargingEffect =
            storedDockChargingEffect ?? legacyChargingEffect ?? true
        self.showsMenuBarChargingEffect = resolvedMenuBarChargingEffect
        self.showsDockChargingEffect = resolvedDockChargingEffect
        if storedMenuBarChargingEffect == nil {
            defaults.set(
                resolvedMenuBarChargingEffect,
                forKey: Self.showsMenuBarChargingEffectDefaultsKey
            )
        }
        if storedDockChargingEffect == nil {
            defaults.set(
                resolvedDockChargingEffect,
                forKey: Self.showsDockChargingEffectDefaultsKey
            )
        }
        self.showsChargingBoltHeartbeat = defaults.object(
            forKey: Self.showsChargingBoltHeartbeatDefaultsKey
        ) as? Bool ?? true
        self.batterySplitGapProgress = defaults.object(
            forKey: Self.batterySplitGapProgressDefaultsKey
        ) as? Bool ?? false
        // #315: resolve the three per-state markers. Read the new keys first; if
        // they are absent (an upgrade from the old build) derive them from the
        // legacy booleans + connected choice so the current look is preserved,
        // then persist them so this migration runs once.
        func legacyMarker(
            _ connected: BatteryConnectedIndicator,
            showsPercentage: Bool
        ) -> BatteryTopMarker {
            switch connected {
            case .plug: return .plug
            case .bolt: return .bolt
            case .percentage: return showsPercentage ? .percentage : .plug
            }
        }
        let storedConnectedIndicator: BatteryConnectedIndicator = {
            if let stored = defaults
                .string(forKey: Self.batteryConnectedIndicatorDefaultsKey)
                .flatMap(BatteryConnectedIndicator.init(rawValue:)) {
                return stored
            }
            // Migrate the old boolean once: false was the plug, true meant the
            // percentage. Persist the result so the legacy key is not read again
            // on later launches (#195).
            let showedPercentage = defaults.object(
                forKey: Self.showsPercentageWhenConnectedDefaultsKey
            ) as? Bool ?? false
            let migrated: BatteryConnectedIndicator = showedPercentage ? .percentage : .plug
            defaults.set(
                migrated.rawValue,
                forKey: Self.batteryConnectedIndicatorDefaultsKey
            )
            return migrated
        }()
        let storedOnBatteryMarker = defaults
            .string(forKey: Self.batteryOnBatteryMarkerDefaultsKey)
            .flatMap(BatteryTopMarker.init(rawValue:))
        let storedChargingMarker = defaults
            .string(forKey: Self.batteryChargingMarkerDefaultsKey)
            .flatMap(BatteryTopMarker.init(rawValue:))
        let storedConnectedMarker = defaults
            .string(forKey: Self.batteryConnectedMarkerDefaultsKey)
            .flatMap(BatteryTopMarker.init(rawValue:))
        let storedNoBatteryMarker = defaults
            .string(forKey: Self.batteryNoBatteryMarkerDefaultsKey)
            .flatMap(BatteryTopMarker.init(rawValue:))
        let onBatteryMarker = storedOnBatteryMarker
            ?? (legacyShowsPercentage ? .percentage : .hidden)
        let chargingMarker = storedChargingMarker
            ?? (legacyShowsCharging ? .bolt : (legacyShowsPercentage ? .percentage : .hidden))
        let connectedMarker = storedConnectedMarker
            ?? (
                legacyShowsCharging
                    ? legacyMarker(storedConnectedIndicator, showsPercentage: legacyShowsPercentage)
                    : (legacyShowsPercentage ? .percentage : .hidden)
            )
        let noBatteryMarker = storedNoBatteryMarker
            ?? (legacyShowsCharging ? (storedConnectedIndicator == .bolt ? .bolt : .plug) : .hidden)
        self.batteryOnBatteryMarker = onBatteryMarker
        self.batteryChargingMarker = chargingMarker
        self.batteryConnectedMarker = connectedMarker
        self.batteryNoBatteryMarker = noBatteryMarker
        if storedOnBatteryMarker == nil {
            defaults.set(onBatteryMarker.rawValue, forKey: Self.batteryOnBatteryMarkerDefaultsKey)
        }
        if storedChargingMarker == nil {
            defaults.set(chargingMarker.rawValue, forKey: Self.batteryChargingMarkerDefaultsKey)
        }
        if storedConnectedMarker == nil {
            defaults.set(connectedMarker.rawValue, forKey: Self.batteryConnectedMarkerDefaultsKey)
        }
        if storedNoBatteryMarker == nil {
            defaults.set(noBatteryMarker.rawValue, forKey: Self.batteryNoBatteryMarkerDefaultsKey)
        }
        self.usesBatteryStatusColors = defaults.object(forKey: Self.usesBatteryStatusColorsDefaultsKey) as? Bool ?? true
        self.monochromeChargingRing =
            defaults.object(forKey: Self.monochromeChargingRingDefaultsKey) as? Bool
        self.simulatesNoBattery = defaults.object(forKey: Self.simulatesNoBatteryDefaultsKey) as? Bool ?? false
        // #389: `connected` used to share the charging colour. When the key is
        // absent (an upgrade from a build that merged them), inherit the saved
        // charging selection instead of jumping back to system, then persist it
        // so later reads stay stable.
        let storedChargingColor = defaults.string(forKey: Self.batteryStatusColorsChargingDefaultsKey) ?? "system"
        let storedConnectedColor =
            defaults.string(forKey: Self.batteryStatusColorsConnectedDefaultsKey) ?? storedChargingColor
        let connectedSelection = BatteryStatusColorSelection(storageValue: storedConnectedColor)
        self.batteryStatusColors = BatteryStatusColors(
            discharging: BatteryStatusColorSelection(
                storageValue: defaults.string(forKey: Self.batteryStatusColorsDischargingDefaultsKey) ?? "system"
            ),
            charging: BatteryStatusColorSelection(storageValue: storedChargingColor),
            connected: connectedSelection,
            lowPower: BatteryStatusColorSelection(
                storageValue: defaults.string(forKey: Self.batteryStatusColorsLowPowerDefaultsKey) ?? "system"
            ),
            highPower: BatteryStatusColorSelection(
                storageValue: defaults.string(forKey: Self.batteryStatusColorsHighPowerDefaultsKey) ?? "system"
            ),
            critical: BatteryStatusColorSelection(
                storageValue: defaults.string(forKey: Self.batteryStatusColorsCriticalDefaultsKey) ?? "system"
            )
        )
        if defaults.object(forKey: Self.batteryStatusColorsConnectedDefaultsKey) == nil {
            defaults.set(
                connectedSelection.storageValue,
                forKey: Self.batteryStatusColorsConnectedDefaultsKey
            )
        }
        self.batterySymbolScale = Self.clampedBatterySymbolScale(
            storedBatterySymbolScale ?? Self.defaultBatterySymbolScale
        )
        let clampedCritical = Self.clampedBatteryCriticalThreshold(
            storedCriticalThreshold ?? Self.defaultBatteryCriticalThreshold
        )
        let storedAutoThreshold = (defaults.object(
            forKey: Self.autoLowPowerThresholdDefaultsKey
        ) as? NSNumber)?.doubleValue
        // No automatic migration: a raised critical threshold may have been the
        // user's colour choice rather than an automation setting, and moving it
        // would silently change their icon colours.
        self.autoLowPowerThreshold = Self.clampedAutoLowPowerThreshold(
            storedAutoThreshold ?? Self.defaultAutoLowPowerThreshold
        )
        self.batteryCriticalThreshold = clampedCritical
        self.lowPowerAutoDisableThreshold = Self.clampedLowPowerAutoDisableThreshold(
            (defaults.object(forKey: Self.lowPowerAutoDisableThresholdDefaultsKey) as? NSNumber)?.doubleValue
                ?? Self.defaultLowPowerAutoDisableThreshold
        )
        self.batteryFullThreshold = Self.clampedBatteryFullThreshold(
            storedFullThreshold ?? Self.defaultBatteryFullThreshold
        )
        let resolvedRestoreLimit = Self.resolvedChargeToFullRestoreLimit(
            stored: storedRestoreLimit,
            system: Self.systemChargeToFullRestoreLimit(read: systemChargeLimit)
        )
        self.chargeToFullRestoreLimit = resolvedRestoreLimit
        // Initialization does not call didSet; keep the initial restore target
        // even when macOS removes its charge-limit policy during an override.
        defaults.set(resolvedRestoreLimit, forKey: Self.chargeToFullRestoreLimitDefaultsKey)
        self.showsWiFiIconForEthernet = defaults.object(
            forKey: Self.showsWiFiIconForEthernetDefaultsKey
        ) as? Bool ?? false
        self.showsWiFiIconForHotspot = defaults.object(
            forKey: Self.showsWiFiIconForHotspotDefaultsKey
        ) as? Bool ?? false
        self.showsWiFiIconForTemporaryConnection = defaults.object(
            forKey: Self.showsWiFiIconForTemporaryConnectionDefaultsKey
        ) as? Bool ?? false
        self.showsWiFiIconForInternetSharing = defaults.object(
            forKey: Self.showsWiFiIconForInternetSharingDefaultsKey
        ) as? Bool ?? false
        self.showsLocalIPAddress = defaults.object(
            forKey: Self.showsLocalIPAddressDefaultsKey
        ) as? Bool ?? false
        let legacyInlineAirPodsControls = defaults.object(
            forKey: Self.showsInlineAirPodsControlsDefaultsKey
        ) as? Bool
        self.showsSpatialAudioControls = defaults.object(
            forKey: Self.showsSpatialAudioControlsDefaultsKey
        ) as? Bool ?? legacyInlineAirPodsControls ?? true
        self.showsConversationAwarenessControls = defaults.object(
            forKey: Self.showsConversationAwarenessControlsDefaultsKey
        ) as? Bool ?? legacyInlineAirPodsControls ?? true
        // Resolve the effective legacy choice once, then remove competing keys.
        // Persist the new choice even at default so old flags cannot revive.
        let legacyPercentageInSlot = defaults.bool(forKey: Self.showsBatteryPercentageInConnectionSlotDefaultsKey)
        let storedCenterSource = defaults.string(forKey: Self.connectionCenterSourceDefaultsKey)
        let source: ConnectionCenterSource
        if legacyPercentageInSlot {
            source = .batteryPercentage
        } else if let stored = storedCenterSource.flatMap(ConnectionCenterSource.init(rawValue:)) {
            source = stored
        } else if (storedCenterSource == nil || storedCenterSource == "automatic"),
                  defaults.bool(forKey: Self.replacesNetworkIconWithBluetoothAudioDefaultsKey) {
            source = .bluetoothDevice
        } else {
            source = .network
        }
        self.connectionCenterSource = source
        self.connectionCenterMetric = defaults
            .string(forKey: Self.connectionCenterMetricDefaultsKey)
            .flatMap(HardwareMonitorMetric.init(rawValue:))
            ?? Self.defaultConnectionCenterMetric
        self.connectionCenterCustomIcon = defaults
            .data(forKey: Self.connectionCenterCustomIconDefaultsKey)
            .flatMap { data in
                guard let icon = try? JSONDecoder().decode(MenuBarIconSpec.self, from: data) else {
                    return nil
                }
                return Self.drawableCenterCustomIcon(icon)
            }
        let storedMarkerStyle = defaults.string(
            forKey: Self.inputSourceMarkerStyleDefaultsKey
        )
        self.inputSourceMarkerStyle = storedMarkerStyle
            .flatMap(InputSourceMarkerStyle.init(rawValue:))
            ?? .systemIcon
        let storedCaseDisplay = defaults.string(
            forKey: Self.inputSourceCaseDisplayDefaultsKey
        )
        self.inputSourceCaseDisplay = storedCaseDisplay
            .flatMap(InputSourceCaseDisplay.init(rawValue:))
            ?? .follow
        let legacyPriorityKey: String? = switch source {
        case .inputSource: Self.prioritizesNetworkErrorsOverInputSourceDefaultsKey
        case .bluetoothDevice: Self.prioritizesNetworkErrorsOverBluetoothAudioDefaultsKey
        default: nil
        }
        let legacyPriority = legacyPriorityKey.flatMap { defaults.object(forKey: $0) as? Bool } ?? true
        let unifiedPriority = defaults.object(forKey: Self.prioritizesNetworkErrorsDefaultsKey) as? Bool
            ?? legacyPriority
        self.prioritizesNetworkErrors = unifiedPriority
        defaults.set(source.rawValue, forKey: Self.connectionCenterSourceDefaultsKey)
        defaults.set(unifiedPriority, forKey: Self.prioritizesNetworkErrorsDefaultsKey)
        for key in [Self.showsBatteryPercentageInConnectionSlotDefaultsKey,
                    Self.replacesNetworkIconWithBluetoothAudioDefaultsKey,
                    Self.prioritizesNetworkErrorsOverInputSourceDefaultsKey,
                    Self.prioritizesNetworkErrorsOverBluetoothAudioDefaultsKey] {
            defaults.removeObject(forKey: key)
        }
        if let storedBluetoothIconColor = defaults.string(forKey: Self.bluetoothIconColorDefaultsKey) {
            self.bluetoothIconColor = BluetoothIconColorSelection(
                storageValue: storedBluetoothIconColor
            )
        } else if let legacyIconColor = defaults.object(
            forKey: "usesBluetoothAudioIconColor"
        ) as? Bool {
            // Migrate the short-lived boolean this branch shipped first.
            self.bluetoothIconColor = legacyIconColor ? .systemBlue : .primary
        } else {
            self.bluetoothIconColor = .default
        }
        self.usesBluetoothAudioVolumeColor = defaults.object(
            forKey: Self.usesBluetoothAudioVolumeColorDefaultsKey
        ) as? Bool ?? false
        if let storedBluetoothVolumeColor = defaults.string(forKey: Self.bluetoothVolumeColorDefaultsKey) {
            self.bluetoothVolumeColor = BluetoothVolumeColorSelection(
                storageValue: storedBluetoothVolumeColor)
        } else {
            // Migrate the old "use blue" switch onto the blue preset.
            let legacyBlueEnabled = defaults.object(
                forKey: Self.usesBluetoothAudioVolumeColorDefaultsKey) as? Bool ?? false
            self.bluetoothVolumeColor = legacyBlueEnabled
                ? .custom(BluetoothVolumeColorSelection.legacyBlue)
                : .automatic
        }
        self.showsBluetoothBatteryLevels = defaults.object(
            forKey: Self.showsBluetoothBatteryLevelsDefaultsKey
        ) as? Bool ?? true
        self.showsWiFiPowerControl = defaults.object(forKey: Self.showsWiFiPowerControlDefaultsKey) as? Bool ?? true
        self.confirmsWiFiPowerOff = defaults.object(forKey: Self.confirmsWiFiPowerOffDefaultsKey) as? Bool ?? true
        self.showsBluetoothPowerControl = defaults.object(
            forKey: Self.showsBluetoothPowerControlDefaultsKey
        ) as? Bool ?? true
        self.controlsLowPowerMode = defaults.object(
            forKey: Self.controlsLowPowerModeDefaultsKey
        ) as? Bool ?? false
        self.autoEnablesLowPowerMode = defaults.object(
            forKey: Self.autoEnablesLowPowerModeDefaultsKey
        ) as? Bool ?? false
        self.autoDisablesLowPowerModeAtThreshold = defaults.object(
            forKey: Self.autoDisablesLowPowerModeAtThresholdDefaultsKey
        ) as? Bool ?? false
        self.showsNearbyBluetoothBatteryDevices = defaults.object(
            forKey: Self.showsNearbyBluetoothBatteryDevicesDefaultsKey
        ) as? Bool ?? false
        self.showsMobileDeviceBatteryLevels = defaults.object(
            forKey: Self.showsMobileDeviceBatteryLevelsDefaultsKey
        ) as? Bool ?? false
        self.showsAppleDevicesAndBattery = appleMigration.isEnabled
        self.refreshesAppleBatteriesInBackground = defaults.object(
            forKey: Self.refreshesAppleBatteriesInBackgroundDefaultsKey
        ) as? Bool ?? false
        self.appleBatteryRefreshIntervalMinutes = Self.clampedAppleBatteryRefreshInterval(
            (defaults.object(forKey: Self.appleBatteryRefreshIntervalMinutesDefaultsKey) as? NSNumber)?.intValue
                ?? Self.defaultAppleBatteryRefreshIntervalMinutes
        )
        self.archivedLegacyNearbyBLESelections = appleMigration.archivedLegacyBLESelections
        self.trustedAppleDeviceMetadata = storedTrustedMetadata
        self.showsBluetoothListeningMode = defaults.object(
            forKey: Self.showsBluetoothListeningModeDefaultsKey
        ) as? Bool ?? true
        self.previewsBluetoothListeningMode = defaults.object(
            forKey: Self.previewsBluetoothListeningModeDefaultsKey
        ) as? Bool ?? false
        self.bluetoothListeningModePreviewDeviceName = defaults.string(
            forKey: Self.bluetoothListeningModePreviewDeviceNameDefaultsKey
        ) ?? ""
        let storedPreviewCount = defaults.object(
            forKey: Self.bluetoothListeningModePreviewDeviceCountDefaultsKey
        ) as? Int
        let previewCountRange = Self.bluetoothListeningModePreviewDeviceCountRange
        self.bluetoothListeningModePreviewDeviceCount = min(
            max(storedPreviewCount ?? Self.defaultBluetoothListeningModePreviewDeviceCount,
                previewCountRange.lowerBound),
            previewCountRange.upperBound
        )
        self.bluetoothListeningModePreviewLanguage = defaults.string(
            forKey: Self.bluetoothListeningModePreviewLanguageDefaultsKey
        ) ?? ""
        // The listening-mode preview is developer-only. A packaged release must
        // never show it, so scrub any preview state a user may have set while a
        // development build offered the toggle — removing the demo/synthetic
        // rows and the fake device name/count/language from storage. Property
        // observers do not fire during initialization, so reset the in-memory
        // values here and delete the persisted keys afterwards.
        if !isDevelopmentBuild {
            self.simulatesNoBattery = false
            defaults.removeObject(forKey: Self.simulatesNoBatteryDefaultsKey)
            self.previewsBluetoothListeningMode = false
            self.bluetoothListeningModePreviewDeviceName = ""
            self.bluetoothListeningModePreviewDeviceCount =
                Self.defaultBluetoothListeningModePreviewDeviceCount
            self.bluetoothListeningModePreviewLanguage = ""
            for key in [
                Self.previewsBluetoothListeningModeDefaultsKey,
                Self.bluetoothListeningModePreviewDeviceNameDefaultsKey,
                Self.bluetoothListeningModePreviewDeviceCountDefaultsKey,
                Self.bluetoothListeningModePreviewLanguageDefaultsKey,
            ] {
                defaults.removeObject(forKey: key)
            }
        }
        self.wifiSymbolScale = Self.clampedWifiSymbolScale(
            storedWifiSymbolScale
                ?? (defaults.object(forKey: Self.bluetoothSymbolScaleDefaultsKey) as? NSNumber)?.doubleValue
                ?? Self.defaultWifiSymbolScale
        )
        defaults.removeObject(forKey: Self.bluetoothSymbolScaleDefaultsKey)
        let legacyIndicatorStyle = storedVolumeDisplayStyle.flatMap(VolumeDisplayStyle.init(rawValue:))
        self.volumeDisplayStyle = legacyIndicatorStyle ?? Self.defaultVolumeDisplayStyle
        self.bottomIndicatorSource = storedBottomIndicatorSource
            .flatMap(BottomIndicatorSource.init(rawValue:))
            ?? Self.defaultBottomIndicatorSource
        self.bottomIndicatorMetric = storedBottomIndicatorMetric
            .flatMap(BottomIndicatorMetric.init(rawValue:))
            ?? Self.defaultBottomIndicatorMetric
        self.metricBottomIndicatorStyle = storedMetricBottomIndicatorStyle
            .flatMap(VolumeDisplayStyle.init(rawValue:))
            ?? Self.defaultMetricBottomIndicatorStyle
        // Volume, Wi-Fi and battery shared the legacy style. Seed each new
        // key once so later volume edits cannot change the other sources.
        let migratedWifiStyle = legacyIndicatorStyle ?? Self.defaultWifiBottomIndicatorStyle
        let migratedBatteryStyle = legacyIndicatorStyle ?? Self.defaultBatteryBottomIndicatorStyle
        self.wifiBottomIndicatorStyle = storedWifiBottomIndicatorStyle
            .flatMap(VolumeDisplayStyle.init(rawValue:)) ?? migratedWifiStyle
        self.batteryBottomIndicatorStyle = storedBatteryBottomIndicatorStyle
            .flatMap(VolumeDisplayStyle.init(rawValue:)) ?? migratedBatteryStyle
        if defaults.object(forKey: Self.wifiBottomIndicatorStyleDefaultsKey) == nil {
            defaults.set(migratedWifiStyle.rawValue, forKey: Self.wifiBottomIndicatorStyleDefaultsKey)
        }
        if defaults.object(forKey: Self.batteryBottomIndicatorStyleDefaultsKey) == nil {
            defaults.set(migratedBatteryStyle.rawValue, forKey: Self.batteryBottomIndicatorStyleDefaultsKey)
        }
        self.ringStrokeStyle = storedRingStrokeStyle
            .flatMap(RingStrokeStyle.init(rawValue:))
            ?? Self.defaultRingStrokeStyle
        self.refreshIntervalSeconds = Self.clampedRefreshInterval(
            storedRefreshInterval ?? Self.defaultRefreshIntervalSeconds
        )
        // #255 migration: each new key migrates independently from the legacy
        // single value only when that key is absent. A present new key always
        // wins, and the legacy key is left untouched as the migration source.
        let resolvedRefreshOnBattery = Self.resolvedDualRefreshInterval(
            storedValue: storedRefreshOnBattery,
            legacyValue: storedRefreshInterval
        )
        let resolvedRefreshOnPower = Self.resolvedDualRefreshInterval(
            storedValue: storedRefreshOnPower,
            legacyValue: storedRefreshInterval
        )
        self.refreshIntervalOnBatterySeconds = resolvedRefreshOnBattery
        self.refreshIntervalOnPowerSeconds = resolvedRefreshOnPower
        if storedRefreshOnBattery == nil, storedRefreshInterval != nil {
            defaults.set(
                resolvedRefreshOnBattery,
                forKey: Self.refreshIntervalOnBatteryDefaultsKey
            )
        }
        if storedRefreshOnPower == nil, storedRefreshInterval != nil {
            defaults.set(
                resolvedRefreshOnPower,
                forKey: Self.refreshIntervalOnPowerDefaultsKey
            )
        }
        self.maxVisibleOutputDevices = Self.clampedOutputDeviceLimit(
            storedOutputDeviceLimit ?? Self.defaultMaxVisibleOutputDevices
        )
        self.maxVisibleInputDevices = Self.clampedInputDeviceLimit(
            storedInputDeviceLimit ?? Self.defaultMaxVisibleInputDevices
        )
        self.alwaysShowsAllInputDevices = defaults.object(
            forKey: Self.alwaysShowsAllInputDevicesDefaultsKey
        ) as? Bool ?? false
        self.showsBluetoothDeviceList = defaults.object(
            forKey: Self.showsBluetoothDeviceListDefaultsKey
        ) as? Bool ?? true
        self.maxVisibleBluetoothDevices = Self.clampedBluetoothDeviceLimit(
            storedBluetoothDeviceLimit ?? Self.defaultMaxVisibleBluetoothDevices
        )
        self.bluetoothDeviceOrder = storedBluetoothDeviceOrder
        self.nearbyBLESelections = storedNearbyBLESelections
        self.hidesGhostBluetoothDevices = storedHidesGhostBluetoothDevices
        self.hiddenBluetoothDeviceAddresses = storedHiddenBluetoothDeviceAddresses
        self.revealedGhostBluetoothDeviceAddresses = storedRevealedGhostBluetoothDeviceAddresses
        self.bluetoothNetworkIconDeviceAddress = defaults.string(
            forKey: Self.bluetoothNetworkIconDeviceAddressDefaultsKey
        )
        self.bluetoothNetworkIconSymbolName = defaults.string(
            forKey: Self.bluetoothNetworkIconSymbolNameDefaultsKey
        )
        self.bluetoothAudioIconChoiceRawValue = defaults.string(
            forKey: Self.bluetoothAudioIconChoiceDefaultsKey
        ) ?? BluetoothAudioIconChoice.automatic.rawValue
        self.alwaysShowsAllOutputDevices = defaults.object(
            forKey: Self.alwaysShowsAllOutputDevicesDefaultsKey
        ) as? Bool ?? false
        self.outputDeviceOrder = storedOutputDeviceOrder
        self.hiddenOutputDeviceUIDs = storedHiddenOutputDeviceUIDs
        self.inputDeviceOrder = storedInputDeviceOrder
        self.hiddenInputDeviceUIDs = storedHiddenInputDeviceUIDs
        self.hiddenBrightnessDisplayIDs = storedHiddenBrightnessDisplayIDs
        self.externalVolumeConfigurations = storedExternalVolumeConfigurations
        self.externalBrightnessConfigurations = storedExternalBrightnessConfigurations
        self.popupSectionOrder = Self.sanitizedPopupSectionOrder(
            storedPopupSectionOrder ?? []
        )
        let resolvedQuickActions = Self.resolvedQuickActionConfiguration(
            storedOrder: storedQuickActionOrder,
            storedEnabled: storedQuickActionIDs,
            legacyShowsKeepScreenButton: legacyShowsKeepScreenButton,
            legacyShowsLidSleepButton: legacyShowsLidSleepButton
        )
        self.quickActionOrder = resolvedQuickActions.order
        self.quickActionIDs = resolvedQuickActions.enabled
        self.quickActionColumns = storedQuickActionColumns
            .flatMap(QuickActionColumns.init(rawValue:))
            ?? .four
        self.quickActionTileHeight = storedQuickActionTileHeight
            .flatMap(QuickActionTileHeight.init(rawValue:))
            ?? .standard
        self.appearanceToggleKeepsAutomatic = defaults.object(
            forKey: Self.appearanceToggleKeepsAutomaticDefaultsKey
        ) as? Bool ?? false
        self.cleanKeyboardBlocksPointer = defaults.object(
            forKey: Self.cleanKeyboardBlocksPointerDefaultsKey
        ) as? Bool ?? false
        if storedQuickActionOrder != resolvedQuickActions.order.map(\.rawValue) {
            defaults.set(
                resolvedQuickActions.order.map(\.rawValue),
                forKey: Self.quickActionOrderDefaultsKey
            )
        }
        if storedQuickActionIDs != resolvedQuickActions.enabled.map(\.rawValue) {
            defaults.set(
                resolvedQuickActions.enabled.map(\.rawValue),
                forKey: Self.quickActionIDsDefaultsKey
            )
        }
        if storedQuickActionOrder == nil || storedQuickActionIDs == nil {
            defaults.set(
                Self.quickActionConfigurationVersion,
                forKey: Self.quickActionConfigurationVersionDefaultsKey
            )
        }
        var resolvedEnabledPopupSections = Self.sanitizedEnabledPopupSections(
            storedEnabledPopupSections
        )
        if backgroundUITestingForcesHardwareMonitor {
            resolvedEnabledPopupSections.insert(.hardwareMonitor)
        }
        self.enabledPopupSections = resolvedEnabledPopupSections
        let storedPanelScrollAdjustsVolume = defaults.object(
            forKey: Self.popupPanelScrollAdjustsVolumeDefaultsKey
        ) as? Bool
        let resolvedPanelScrollAdjustsVolume = Self.resolvedPanelScrollAdjustsVolume(
            storedValue: storedPanelScrollAdjustsVolume,
            legacyMaster: storedLegacyPopupScrollMaster,
            legacyScopeRaw: storedLegacyPopupScrollScope,
            hasExistingInstallation: hadLegacyInstallMarker
        )
        self.popupPanelScrollAdjustsVolume = resolvedPanelScrollAdjustsVolume
        if storedPanelScrollAdjustsVolume == nil {
            defaults.set(
                resolvedPanelScrollAdjustsVolume,
                forKey: Self.popupPanelScrollAdjustsVolumeDefaultsKey
            )
        }
        self.popupPanelScrollWheelAdjustsSliders = defaults.object(
            forKey: Self.popupPanelScrollWheelAdjustsSlidersDefaultsKey
        ) as? Bool ?? Self.defaultPopupPanelScrollWheelAdjustsSliders
        self.popupPanelSliderScrollTrigger = defaults.string(
            forKey: Self.popupPanelSliderScrollTriggerDefaultsKey
        )
        .flatMap(PopupSliderScrollTrigger.init(rawValue:))
        ?? Self.defaultPopupPanelSliderScrollTrigger
        let migratedHardwareMetricOrder = Self.sanitizedHardwareMonitorMetricOrder(storedHardwareMetricOrder ?? [])
        self.hardwareMonitorMetricOrder = migratedHardwareMetricOrder
        let migratedHardwareOrderRaw = migratedHardwareMetricOrder.map(\.rawValue)
        if let storedHardwareMetricOrder, storedHardwareMetricOrder != migratedHardwareOrderRaw {
            defaults.set(migratedHardwareOrderRaw, forKey: Self.hardwareMonitorMetricOrderDefaultsKey)
        }
        self.enabledHardwareMonitorMetrics = Self.sanitizedEnabledHardwareMonitorMetrics(
            storedEnabledHardwareMetrics
        )
        self.returnsToSummaryOnOpen = defaults.object(
            forKey: Self.returnsToSummaryOnOpenDefaultsKey
        ) as? Bool ?? false
        self.showsPanelOnHover = defaults.object(
            forKey: Self.showsPanelOnHoverDefaultsKey
        ) as? Bool ?? false
        self.showsPanelDetailsAlongside = defaults.object(
            forKey: Self.showsPanelDetailsAlongsideDefaultsKey
        ) as? Bool ?? false
        self.statusPanelBoldTextEnabled = defaults.object(
            forKey: Self.statusPanelBoldTextDefaultsKey
        ) as? Bool ?? false
        self.statusPanelMediumTextEnabled = defaults.object(
            forKey: Self.statusPanelMediumTextDefaultsKey
        ) as? Bool ?? true
        self.statusPanelBoldAllTextEnabled = defaults.object(
            forKey: Self.statusPanelBoldAllTextDefaultsKey
        ) as? Bool ?? false
        self.statusPanelAllTextWeight = defaults.string(
            forKey: Self.statusPanelAllTextWeightDefaultsKey
        ).flatMap(StatusPanelAllTextWeight.init(rawValue:)) ?? .defaultWeight
        self.keepsPanelOpenWhenOpeningSettings = defaults.object(
            forKey: Self.keepsPanelOpenWhenOpeningSettingsDefaultsKey
        ) as? Bool ?? false
        self.popupVolumeScrollDirection = storedPopupVolumeScrollDirection
            .flatMap(PopupVolumeScrollDirection.init(rawValue:))
            ?? Self.defaultPopupVolumeScrollDirection
        self.popupVolumeNaturalScrolling = defaults.object(
            forKey: Self.popupVolumeNaturalScrollingDefaultsKey
        ) as? Bool ?? Self.defaultPopupVolumeNaturalScrolling
        self.popupScrollWheelStepPercent = Self.validatedPopupScrollWheelStepPercent(
            (defaults.object(forKey: Self.popupScrollWheelStepPercentDefaultsKey) as? Double)
                ?? Self.defaultPopupScrollWheelStepPercent
        )
        self.popupVolumeScrollFeedbackOverride = defaults.object(
            forKey: Self.popupVolumeScrollFeedbackDefaultsKey
        ) as? Bool
        self._airPodsIconDeviceAddress = defaults.string(forKey: "airPodsIconDeviceAddress")
        self._connectedBluetoothIconDeviceAddress = defaults.string(forKey: "connectedBluetoothIconDeviceAddress")
        self._refreshesAirPodsBatteryForIcon = defaults.bool(forKey: "refreshesAirPodsBatteryForIcon")
        self.outerRingContent = OuterRingContent(
            rawValue: defaults.string(forKey: Self.outerRingContentDefaultsKey) ?? ""
        ) ?? .systemBattery
        self.airPodsRingUsesDualRing = defaults.object(
            forKey: Self.airPodsRingUsesDualRingDefaultsKey
        ) as? Bool ?? true
        self.showsAirPodsTopSymbolInRing = defaults.object(
            forKey: Self.showsAirPodsTopSymbolInRingDefaultsKey
        ) as? Bool ?? true
        self.airPodsLeftArcColor = defaults.string(forKey: Self.airPodsLeftArcColorDefaultsKey)
            .map(BluetoothIconColorSelection.init(storageValue:)) ?? .systemBlue
        self.airPodsRightArcColor = defaults.string(forKey: Self.airPodsRightArcColorDefaultsKey)
            .map(BluetoothIconColorSelection.init(storageValue:)) ?? .primary
        self.airPodsSingleArcColor = defaults.string(forKey: Self.airPodsSingleArcColorDefaultsKey)
            .map(BluetoothIconColorSelection.init(storageValue:)) ?? .primary
        if let rawFallback = defaults.string(forKey: Self.airPodsRingFallbackDefaultsKey),
           let fallback = AirPodsRingFallback(rawValue: rawFallback) {
            self.airPodsRingFallback = fallback
        } else {
            // The old boolean "falls back to battery" (and its old "off" state)
            // both resolve to the battery fallback now that "no fallback" is gone.
            self.airPodsRingFallback = .battery
        }
        let loadedMenuBarInstances = MenuBarInstancesPersistence.load(from: defaults)
        self.menuBarInstances = loadedMenuBarInstances
        let storedMenuBarGroups = MenuBarGroupsPersistence.load(from: defaults)
        let loadedMenuBarGroups = storedMenuBarGroups.validated(
            liveInstanceIDs: Set(loadedMenuBarInstances.instances.map(\.id))
        ).config
        self.menuBarGroups = loadedMenuBarGroups
        if loadedMenuBarGroups != storedMenuBarGroups {
            MenuBarGroupsPersistence.save(loadedMenuBarGroups, to: defaults)
        }
        if let data = defaults.data(forKey: Self.hardwareRingConfigurationDefaultsKey),
           let decoded = try? JSONDecoder().decode(HardwareRingConfiguration.self, from: data) {
            self.hardwareRingConfiguration = decoded.normalized().migratingLegacyTopIcon()
        } else {
            self.hardwareRingConfiguration = HardwareRingConfiguration.default.migratingLegacyTopIcon()
        }
        if let data = defaults.data(forKey: Self.hardwareMonitorMetricColorsDefaultsKey),
           let decoded = try? JSONDecoder().decode([HardwareMonitorMetric: IconRGBA].self, from: data) {
            self.hardwareMonitorMetricColors = decoded
        } else {
            self.hardwareMonitorMetricColors = [:]
        }
        if let data = defaults.data(forKey: Self.hardwareDiskRingColorDefaultsKey),
           let decoded = try? JSONDecoder().decode(IconRGBA.self, from: data) {
            self.hardwareDiskRingColor = decoded.normalized()
        } else {
            self.hardwareDiskRingColor = HardwareRingColorConfiguration.solidStateDriveColor
        }
        self.hardwareDownloadCapMbps = Self.clampedHardwareSpeedCap(
            defaults.object(forKey: Self.hardwareDownloadCapMbpsDefaultsKey) as? Double ?? Self.defaultHardwareDownloadCapMbps,
            fallback: Self.defaultHardwareDownloadCapMbps)
        self.hardwareUploadCapMbps = Self.clampedHardwareSpeedCap(
            defaults.object(forKey: Self.hardwareUploadCapMbpsDefaultsKey) as? Double ?? Self.defaultHardwareUploadCapMbps,
            fallback: Self.defaultHardwareUploadCapMbps)
        self.hardwareBackgroundHistoryEnabled =
            defaults.object(forKey: Self.hardwareBackgroundHistoryEnabledDefaultsKey) as? Bool
            ?? Self.defaultHardwareBackgroundHistoryEnabled
        let storedTopApps = defaults.object(forKey: Self.hardwareTopAppsRefreshSecondsDefaultsKey) as? Int
            ?? Self.defaultHardwareTopAppsRefreshSeconds
        self.hardwareTopAppsRefreshSeconds = Self.clamped(
            storedTopApps,
            to: CollectionCollector.topApps.cadenceRange)
        self.hardwareUIRefreshIntervalSeconds = Self.clamped(
            defaults.object(forKey: Self.hardwareUIRefreshIntervalSecondsDefaultsKey) as? Int
                ?? Self.defaultHardwareUIRefreshIntervalSeconds,
            to: Self.hardwareUIRefreshIntervalRange)
        // Per-collector cadences. The old single value is copied to both the
        // foreground and background channels on first launch; no Preset-specific
        // remapping and no silent frequency change.
        let legacyPanelSeconds = defaults.object(forKey: Self.hardwarePanelRefreshSecondsDefaultsKey) as? Int
        func seedCadencePair(
            _ collector: CollectionCollector,
            oldKey: String,
            foregroundKey: String,
            backgroundKey: String,
            includeLegacyPanel: Bool = true
        ) -> (Int, Int) {
            let old = defaults.object(forKey: oldKey) as? Int
            let base: Int
            if let old {
                base = old
            } else if includeLegacyPanel,
                      let legacyPanelSeconds,
                      legacyPanelSeconds > collector.defaultSeconds {
                base = legacyPanelSeconds
            } else {
                base = collector.defaultSeconds
            }
            let storedForeground = defaults.object(forKey: foregroundKey) as? Int
            let storedBackground = defaults.object(forKey: backgroundKey) as? Int
            let foreground = Self.clamped(
                storedForeground ?? base,
                to: collector.foregroundRange)
            let background = Self.clamped(
                storedBackground ?? base,
                to: collector.backgroundRange)
            if storedForeground == nil {
                defaults.set(foreground, forKey: foregroundKey)
            }
            if storedBackground == nil {
                defaults.set(background, forKey: backgroundKey)
            }
            return (foreground, background)
        }
        let cPUUsageSides = seedCadencePair(
            .cpuUsage,
            oldKey: Self.hardwareCPUUsageRefreshSecondsDefaultsKey,
            foregroundKey: Self.hardwareCPUUsageForegroundRefreshSecondsDefaultsKey,
            backgroundKey: Self.hardwareCPUUsageBackgroundRefreshSecondsDefaultsKey)
        self.hardwareCPUUsageForegroundRefreshSeconds = cPUUsageSides.0
        self.hardwareCPUUsageBackgroundRefreshSeconds = cPUUsageSides.1
        let cPUFrequencySides = seedCadencePair(
            .cpuFrequency,
            oldKey: Self.hardwareCPUFrequencyRefreshSecondsDefaultsKey,
            foregroundKey: Self.hardwareCPUFrequencyForegroundRefreshSecondsDefaultsKey,
            backgroundKey: Self.hardwareCPUFrequencyBackgroundRefreshSecondsDefaultsKey,
            includeLegacyPanel: false)
        self.hardwareCPUFrequencyForegroundRefreshSeconds = cPUFrequencySides.0
        self.hardwareCPUFrequencyBackgroundRefreshSeconds = cPUFrequencySides.1
        let gPUUsageSides = seedCadencePair(
            .gpuUsage,
            oldKey: Self.hardwareGPUUsageRefreshSecondsDefaultsKey,
            foregroundKey: Self.hardwareGPUUsageForegroundRefreshSecondsDefaultsKey,
            backgroundKey: Self.hardwareGPUUsageBackgroundRefreshSecondsDefaultsKey)
        self.hardwareGPUUsageForegroundRefreshSeconds = gPUUsageSides.0
        self.hardwareGPUUsageBackgroundRefreshSeconds = gPUUsageSides.1
        let memorySides = seedCadencePair(
            .memory,
            oldKey: Self.hardwareMemoryRefreshSecondsDefaultsKey,
            foregroundKey: Self.hardwareMemoryForegroundRefreshSecondsDefaultsKey,
            backgroundKey: Self.hardwareMemoryBackgroundRefreshSecondsDefaultsKey)
        self.hardwareMemoryForegroundRefreshSeconds = memorySides.0
        self.hardwareMemoryBackgroundRefreshSeconds = memorySides.1
        let networkSides = seedCadencePair(
            .network,
            oldKey: Self.hardwareNetworkRefreshSecondsDefaultsKey,
            foregroundKey: Self.hardwareNetworkForegroundRefreshSecondsDefaultsKey,
            backgroundKey: Self.hardwareNetworkBackgroundRefreshSecondsDefaultsKey)
        self.hardwareNetworkForegroundRefreshSeconds = networkSides.0
        self.hardwareNetworkBackgroundRefreshSeconds = networkSides.1
        let temperatureSides = seedCadencePair(
            .temperature,
            oldKey: Self.hardwareTemperatureRefreshSecondsDefaultsKey,
            foregroundKey: Self.hardwareTemperatureForegroundRefreshSecondsDefaultsKey,
            backgroundKey: Self.hardwareTemperatureBackgroundRefreshSecondsDefaultsKey)
        self.hardwareTemperatureForegroundRefreshSeconds = temperatureSides.0
        self.hardwareTemperatureBackgroundRefreshSeconds = temperatureSides.1
        let fanSides = seedCadencePair(
            .fan,
            oldKey: Self.hardwareFanRefreshSecondsDefaultsKey,
            foregroundKey: Self.hardwareFanForegroundRefreshSecondsDefaultsKey,
            backgroundKey: Self.hardwareFanBackgroundRefreshSecondsDefaultsKey,
            includeLegacyPanel: false)
        self.hardwareFanForegroundRefreshSeconds = fanSides.0
        self.hardwareFanBackgroundRefreshSeconds = fanSides.1
        let diskSides = seedCadencePair(
            .diskThroughput,
            oldKey: Self.hardwareDiskRefreshSecondsDefaultsKey,
            foregroundKey: Self.hardwareDiskForegroundRefreshSecondsDefaultsKey,
            backgroundKey: Self.hardwareDiskBackgroundRefreshSecondsDefaultsKey)
        self.hardwareDiskForegroundRefreshSeconds = diskSides.0
        self.hardwareDiskBackgroundRefreshSeconds = diskSides.1
        let diskCapacitySides = seedCadencePair(
            .diskCapacity,
            oldKey: Self.hardwareDiskCapacityRefreshSecondsDefaultsKey,
            foregroundKey: Self.hardwareDiskCapacityForegroundRefreshSecondsDefaultsKey,
            backgroundKey: Self.hardwareDiskCapacityBackgroundRefreshSecondsDefaultsKey,
            includeLegacyPanel: false)
        self.hardwareDiskCapacityForegroundRefreshSeconds = diskCapacitySides.0
        self.hardwareDiskCapacityBackgroundRefreshSeconds = diskCapacitySides.1

        let storedHistoryWindow = defaults.object(forKey: Self.hardwareHistoryWindowMinutesDefaultsKey) as? Int
            ?? Self.defaultHardwareHistoryWindowMinutes
        self.hardwareHistoryWindowMinutes = Self.hardwareHistoryWindowOptions.contains(storedHistoryWindow)
            ? storedHistoryWindow : Self.defaultHardwareHistoryWindowMinutes
        self.showsHardwareRings = defaults.object(forKey: Self.showsHardwareRingsDefaultsKey) as? Bool ?? true
        self.showsHardwareSummaryRow = defaults.object(forKey: Self.showsHardwareSummaryRowDefaultsKey) as? Bool ?? true
        self.showsHardwareTopApps = defaults.object(forKey: Self.showsHardwareTopAppsDefaultsKey) as? Bool ?? true
        self.hardwareNetworkChartFixedScale =
            defaults.object(forKey: Self.hardwareNetworkChartFixedScaleDefaultsKey) as? Bool ?? false
        self.enabledHardwareRingSlots = Self.sanitizedEnabledHardwareRingSlots(
            defaults.array(forKey: Self.enabledHardwareRingSlotsDefaultsKey) as? [String])
        self.enabledHardwareSummaryMetrics = Self.sanitizedEnabledHardwareSummaryMetrics(
            defaults.array(forKey: Self.enabledHardwareSummaryMetricsDefaultsKey) as? [String])
        self.memoryRingDisplayMode = MemoryRingDisplayMode(
            rawValue: defaults.string(forKey: Self.memoryRingDisplayModeDefaultsKey) ?? "") ?? .used
        self.includesPurgeableInMemoryUsed =
            defaults.object(forKey: Self.includesPurgeableInMemoryUsedDefaultsKey) as? Bool ?? false
        self.ssdRingDisplayMode = RingValueDisplayMode(
            rawValue: defaults.string(forKey: Self.ssdRingDisplayModeDefaultsKey) ?? "") ?? .used
        self.hardwareSpeedUnitStyle = SpeedUnitStyle(
            rawValue: defaults.string(forKey: Self.hardwareSpeedUnitStyleDefaultsKey) ?? "") ?? .standard
        self.hardwareRingSplitGapProgress =
            defaults.object(forKey: Self.hardwareRingSplitGapProgressDefaultsKey) as? Bool ?? false
        self.hardwareSSDIncludeExternalInPercent =
            defaults.object(forKey: Self.hardwareSSDIncludeExternalInPercentDefaultsKey) as? Bool ?? false
        self.hardwareSSDExternalVolumePaths = Set(
            defaults.stringArray(forKey: Self.hardwareSSDExternalVolumePathsDefaultsKey) ?? [])
        self.hardwareTemperatureMonitoringEnabled =
            defaults.object(forKey: Self.hardwareTemperatureMonitoringEnabledDefaultsKey) as? Bool ?? true
        self.cpuRingCenterContent = HardwareRingCenterContent(
            rawValue: defaults.string(forKey: Self.cpuRingCenterContentDefaultsKey) ?? "") ?? .temperature
        self.gpuRingCenterContent = HardwareRingCenterContent(
            rawValue: defaults.string(forKey: Self.gpuRingCenterContentDefaultsKey) ?? "") ?? .temperature
        if !hardwareTemperatureMonitoringEnabled {
            normalizeIconMetricsForTemperatureAvailability()
        }
        localIconPluginDirectories =
            defaults.stringArray(forKey: Self.localIconPluginDirectoriesDefaultsKey) ?? []
        bootstrapIconConfiguration()
        bootstrapIconSlotBindings()
        Publishers.Merge(
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification),
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        )
        .sink { [weak self] _ in
            Task { @MainActor in
                guard let self, self.panelLiquidGlassUsesSystemTranslucency else { return }
                self.refreshSystemLiquidGlassTranslucency()
            }
        }
        .store(in: &systemLiquidGlassObservationCancellables)
    }

    /// Legacy raw values of the removed `PopupVolumeScrollScope` picker, read
    /// only to migrate an existing install to the single option.
    private enum LegacyPopupVolumeScrollScope: String {
        case panel
        case volumeControl
    }

    /// Resolve the single panel-scroll option.
    ///
    /// A stored value for the new key always wins. Otherwise an existing install
    /// keeps its prior preference: panel scrolling stays on unless the user had
    /// turned the old master switch off or picked slider-only. A fresh install
    /// gets the new default (off). `hasExistingInstallation` distinguishes "an
    /// old install that never touched the defaults" from "a brand-new install".
    static func resolvedPanelScrollAdjustsVolume(
        storedValue: Bool?,
        legacyMaster: Bool?,
        legacyScopeRaw: String?,
        hasExistingInstallation: Bool
    ) -> Bool {
        if let storedValue { return storedValue }
        let existingInstallation = hasExistingInstallation
            || legacyMaster != nil
            || legacyScopeRaw != nil
        guard existingInstallation else {
            return Self.defaultPopupPanelScrollAdjustsVolume
        }
        let master = legacyMaster ?? true
        let scope = legacyScopeRaw.flatMap(LegacyPopupVolumeScrollScope.init(rawValue:)) ?? .panel
        return master && scope == .panel
    }

    private static func decodedNearbyBLESelections(_ data: Data?) -> [NearbyBLEDeviceSelection] {
        guard let data,
              let decoded = try? JSONDecoder().decode([NearbyBLEDeviceSelection].self, from: data) else {
            return []
        }
        var seen: Set<UUID> = []
        return decoded.filter { seen.insert($0.id).inserted }
    }

    private static func decodedExternalVolumeConfigurations(
        _ data: Data?
    ) -> [String: ExternalVolumeConfiguration] {
        guard let data,
              let decoded = try? JSONDecoder().decode(
                  [String: ExternalVolumeConfiguration].self,
                  from: data
              )
        else {
            return [:]
        }

        var sanitized: [String: ExternalVolumeConfiguration] = [:]
        for (rawUID, configuration) in decoded {
            let uid = rawUID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uid.isEmpty,
                  let configuration = configuration.sanitized(),
                  configuration != .default
            else {
                continue
            }
            sanitized[uid] = configuration
        }
        return sanitized
    }

    private static func decodedExternalBrightnessConfigurations(
        _ data: Data?
    ) -> [String: ExternalBrightnessConfiguration] {
        guard let data,
              let decoded = try? JSONDecoder().decode(
                  [String: ExternalBrightnessConfiguration].self,
                  from: data
              )
        else {
            return [:]
        }

        var sanitized: [String: ExternalBrightnessConfiguration] = [:]
        for (rawID, configuration) in decoded {
            let displayID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !displayID.isEmpty,
                  let configuration = configuration.sanitized()
            else {
                continue
            }
            sanitized[displayID] = configuration
        }
        return sanitized
    }

    private static func decodedTrustedAppleDeviceMetadata(_ data: Data?) -> [AppleDeviceCandidate] {
        guard let data,
              let decoded = try? JSONDecoder().decode([AppleDeviceCandidate].self, from: data) else {
            return []
        }
        var byID: [AppleDeviceID: AppleDeviceCandidate] = [:]
        for candidate in decoded where candidate.isVerifiedTrustedAppleDevice {
            byID[candidate.id] = candidate
        }
        return byID.values.sorted { $0.id.rowID < $1.id.rowID }
    }

    static func clampedIconSize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultIconSize }
        return min(iconSizeRange.upperBound, max(iconSizeRange.lowerBound, value))
    }

    static func clampedBatterySymbolScale(_ value: Double) -> Double {
        guard value.isFinite else { return defaultBatterySymbolScale }
        return min(
            batterySymbolScaleRange.upperBound,
            max(batterySymbolScaleRange.lowerBound, value)
        )
    }

    static func clampedWifiSymbolScale(_ value: Double) -> Double {
        guard value.isFinite else { return defaultWifiSymbolScale }
        return min(
            wifiSymbolScaleRange.upperBound,
            max(wifiSymbolScaleRange.lowerBound, value)
        )
    }

    static func clampedBluetoothSymbolScale(_ value: Double) -> Double {
        guard value.isFinite else { return defaultBluetoothSymbolScale }
        return min(
            bluetoothSymbolScaleRange.upperBound,
            max(bluetoothSymbolScaleRange.lowerBound, value)
        )
    }

    static func clampedAutoLowPowerThreshold(_ value: Double) -> Double {
        guard value.isFinite else { return defaultAutoLowPowerThreshold }
        return min(
            autoLowPowerThresholdRange.upperBound,
            max(autoLowPowerThresholdRange.lowerBound, value)
        ).rounded()
    }

    static func clampedLowPowerAutoDisableThreshold(_ value: Double) -> Double {
        guard value.isFinite else { return defaultLowPowerAutoDisableThreshold }
        return min(
            lowPowerAutoDisableThresholdRange.upperBound,
            max(lowPowerAutoDisableThresholdRange.lowerBound, value)
        ).rounded()
    }

    static func clampedBatteryCriticalThreshold(_ value: Double) -> Double {
        guard value.isFinite else { return defaultBatteryCriticalThreshold }
        return min(
            batteryCriticalThresholdRange.upperBound,
            max(batteryCriticalThresholdRange.lowerBound, value)
        ).rounded()
    }

    static func clampedBatteryFullThreshold(_ value: Double) -> Double {
        guard value.isFinite else { return defaultBatteryFullThreshold }
        return min(
            batteryFullThresholdRange.upperBound,
            max(batteryFullThresholdRange.lowerBound, value)
        ).rounded()
    }

    /// Resolves the stored restore limit into the supported 80...95 range.
    ///
    /// An older build allowed 100% ("no limit"). That choice is gone, so a
    /// stored 100 resolves to the system's current limit, or 95 when none is
    /// readable, instead of silently installing 95 over a known 80.
    static func resolvedChargeToFullRestoreLimit(
        stored: Double?,
        system: Double
    ) -> Double {
        guard let stored, stored.isFinite else {
            return clampedChargeToFullRestoreLimit(system)
        }
        if chargeToFullRestoreLimitRange.contains(stored.rounded()) {
            return clampedChargeToFullRestoreLimit(stored)
        }
        return clampedChargeToFullRestoreLimit(system)
    }

    static func clampedChargeToFullRestoreLimit(_ value: Double) -> Double {
        guard value.isFinite else { return defaultChargeToFullRestoreLimit }
        let clamped = min(
            chargeToFullRestoreLimitRange.upperBound,
            max(chargeToFullRestoreLimitRange.lowerBound, value)
        )
        // PowerUI only accepts the standard five-percent steps.
        return (clamped / 5).rounded() * 5
    }

    /// The first-run default: the limit macOS currently enforces, or 95 when
    /// the system has no readable 80...95 limit.
    static func systemChargeToFullRestoreLimit(
        read: () -> Int? = { SystemChargeLimitReader.chargeLimit() }
    ) -> Double {
        guard let limit = read(),
              chargeToFullRestoreLimitRange.contains(Double(limit)) else {
            return defaultChargeToFullRestoreLimit
        }
        return Double(limit)
    }

    static func clampedRefreshInterval(_ value: Double) -> Double {
        guard value.isFinite else { return defaultRefreshIntervalSeconds }
        let clamped = min(refreshIntervalRange.upperBound, max(refreshIntervalRange.lowerBound, value))
        return (clamped / 5).rounded() * 5
    }

    /// #255 clamping for the per-power-source cadences. These use the same
    /// range as the legacy key but a 1-second step, so a user can pick any
    /// whole second instead of being rounded to a multiple of five.
    static func clampedDualRefreshInterval(_ value: Double) -> Double {
        guard value.isFinite else { return defaultRefreshIntervalSeconds }
        let clamped = min(refreshIntervalRange.upperBound, max(refreshIntervalRange.lowerBound, value))
        return clamped.rounded()
    }

    /// Resolves one dual cadence: a stored per-source value wins, otherwise the
    /// legacy single value is migrated, otherwise the 15-second default.
    static func resolvedDualRefreshInterval(
        storedValue: Double?,
        legacyValue: Double?
    ) -> Double {
        if let storedValue {
            return clampedDualRefreshInterval(storedValue)
        }
        if let legacyValue {
            return clampedDualRefreshInterval(legacyValue)
        }
        return defaultRefreshIntervalSeconds
    }

    static func clampedHighEnergyAppsRefreshInterval(_ value: Double) -> Double {
        guard value.isFinite else { return defaultHighEnergyAppsRefreshIntervalSeconds }
        let clamped = min(
            highEnergyAppsRefreshIntervalRange.upperBound,
            max(highEnergyAppsRefreshIntervalRange.lowerBound, value)
        )
        return (clamped / 5).rounded() * 5
    }

    static func clampedAppleBatteryRefreshInterval(_ value: Int) -> Int {
        min(
            Self.appleBatteryRefreshIntervalMinutesRange.upperBound,
            max(Self.appleBatteryRefreshIntervalMinutesRange.lowerBound, value)
        )
    }

    static func clampedOutputDeviceLimit(_ value: Int) -> Int {
        min(outputDeviceLimitRange.upperBound, max(outputDeviceLimitRange.lowerBound, value))
    }

    static func clampedInputDeviceLimit(_ value: Int) -> Int {
        min(inputDeviceLimitRange.upperBound, max(inputDeviceLimitRange.lowerBound, value))
    }

    static func clampedBluetoothDeviceLimit(_ value: Int) -> Int {
        min(bluetoothDeviceLimitRange.upperBound, max(bluetoothDeviceLimitRange.lowerBound, value))
    }

    static func sanitizedHardwareMonitorMetricOrder(_ rawValues: [String]) -> [HardwareMonitorMetric] {
        var seen: Set<HardwareMonitorMetric> = []
        let stored = rawValues
            .compactMap(HardwareMonitorMetric.init(rawValue:))
            .filter { seen.insert($0).inserted }
        return stored + Self.defaultHardwareMonitorMetricOrder.filter { !seen.contains($0) }
    }

    static func sanitizedEnabledHardwareMonitorMetrics(_ rawValues: [String]?) -> Set<HardwareMonitorMetric> {
        guard let rawValues else { return Self.defaultEnabledHardwareMonitorMetrics }
        let parsed = Set(rawValues.compactMap(HardwareMonitorMetric.init(rawValue:)))
        // An empty/corrupt stored set would leave an enabled card with nothing to
        // draw; fall back to the defaults instead of an empty section.
        return parsed.isEmpty ? Self.defaultEnabledHardwareMonitorMetrics : parsed
    }

    static func sanitizedEnabledHardwareRingSlots(_ rawValues: [String]?) -> Set<HardwareRingSlot> {
        guard let rawValues else { return Self.defaultEnabledHardwareRingSlots }
        let parsed = Set(rawValues.compactMap(HardwareRingSlot.init(rawValue:)))
        return parsed.isEmpty ? Self.defaultEnabledHardwareRingSlots : parsed
    }

    static func sanitizedEnabledHardwareSummaryMetrics(_ rawValues: [String]?) -> Set<HardwareSummaryMetric> {
        guard let rawValues else { return Self.defaultEnabledHardwareSummaryMetrics }
        let parsed = Set(rawValues.compactMap(HardwareSummaryMetric.init(rawValue:)))
        return parsed.isEmpty ? Self.defaultEnabledHardwareSummaryMetrics : parsed
    }

    static func sanitizedPopupSectionOrder(_ rawValues: [String]) -> [PopupSection] {
        var seen: Set<PopupSection> = []
        let storedSections = rawValues
            .compactMap(PopupSection.init(rawValue:))
            .filter { seen.insert($0).inserted }
        return storedSections + Self.defaultPopupSectionOrder.filter { !seen.contains($0) }
    }

    /// Returns the stored selection, or the defaults when nothing is stored.
    ///
    /// A stored list is the user's own choice and is never rewritten. Because
    /// the VPN row is opt-in, a stored list without `.vpn` simply means the row
    /// is off; nothing is added automatically.
    static func sanitizedEnabledPopupSections(
        _ rawValues: [String]?
    ) -> Set<PopupSection> {
        guard let rawValues else {
            return defaultEnabledPopupSections
        }
        return Set(rawValues.compactMap(PopupSection.init(rawValue:)))
    }

    /// Resolves the single ordered list and its enabled subset.
    ///
    /// - A stored order is the user's own arrangement; missing catalog actions
    ///   from a newer build are appended, and the enabled subset is the stored
    ///   enabled list filtered into that order.
    /// - Without a stored order but with the v1 enabled list, that list becomes
    ///   the head of the order so the user's earlier arrangement is kept, and
    ///   the remaining catalog follows.
    /// - With neither, start from the whole catalog in its default order and
    ///   check the default enabled list (the two legacy keep-awake switches are
    ///   applied to the checked subset only). `keepSystemAwake` stays in place
    ///   in the list but unchecked.
    static func resolvedQuickActionConfiguration(
        storedOrder: [String]?,
        storedEnabled: [String]?,
        legacyShowsKeepScreenButton: Bool,
        legacyShowsLidSleepButton: Bool
    ) -> (order: [QuickActionID], enabled: [QuickActionID]) {
        if let storedOrder {
            let order = QuickActionConfiguration.normalizedOrder(storedOrder)
            let enabled = Set(QuickActionConfiguration.sanitized(storedEnabled ?? []))
            return (order, order.filter { enabled.contains($0) })
        }
        if let storedEnabled {
            let enabled = QuickActionConfiguration.sanitized(storedEnabled)
            let order = enabled
                + QuickActionID.catalogOrder.filter { !enabled.contains($0) }
            return (order, order.filter { enabled.contains($0) })
        }
        let order = QuickActionID.catalogOrder
        let enabled = QuickActionConfiguration.initialList(
            showsScreen: legacyShowsKeepScreenButton,
            showsLid: legacyShowsLidSleepButton
        )
        return (order, order.filter { enabled.contains($0) })
    }
}
