import Foundation

/// Resolved scenes for the ring instances, with the invalidation rules that
/// keep a 20 Hz animation frame from re-running the mapper and resolver.
///
/// A scene depends on the instance fields, the live inputs, the settings and the
/// per-instance hardware tracker's sample history — never on the charging phase.
/// One data frame resolves each scene once; phase frames reuse the result. The
/// cache lives here instead of inside `MenuBarInstancesRuntime` so the runtime
/// keeps the item lifecycle and this type keeps the scene lifecycle.
@MainActor
final class MenuBarInstancesSceneCache {
    private struct Plan {
        let fields: IconLayerFields
        let settingsVersion: Int
        /// Nil is conservative for an external plugin whose exact inputs are
        /// not a contract of the built-in resolver.
        let metricIDs: Set<HardwareMetricID>?
    }

    private struct Entry {
        var scene: IconSceneState
        var inputsVersion: Int
        var fields: IconLayerFields
        var liveInputs: IconInstanceLiveInputs
    }

    private let settings: SettingsStore
    private var cache: [UUID: Entry] = [:]
    private var plans: [UUID: Plan] = [:]
    /// One tracker per rendered instance: the hardware threshold engine needs
    /// its sample history to survive across frames.
    private var trackers: [UUID: HardwareRingStatusTracker] = [:]
    private var settingsVersion = 0
    /// Test-visible: how many scenes this cache has actually resolved.
    private(set) var sceneBuilds = 0

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// A settings write moved the scene inputs on.
    func invalidateSettings() {
        settingsVersion &+= 1
    }

    /// Drops the caches of instances that no longer exist.
    func prune(keeping ids: Set<UUID>) {
        cache = cache.filter { ids.contains($0.key) }
        plans = plans.filter { ids.contains($0.key) }
        trackers = trackers.filter { ids.contains($0.key) }
    }

    func removeAll() {
        cache.removeAll()
        trackers.removeAll()
        plans.removeAll()
    }

    /// Internal for runtime tests: identity across frames proves the tracker is
    /// kept, and the scenes expose the centre/colour a repaint produced.
    var trackersForTesting: [UUID: HardwareRingStatusTracker] { trackers }

    func cachedScene(for id: UUID) -> IconSceneState? {
        cache[id]?.scene
    }

    /// Resolves every enabled, hosted ring instance once for this data frame.
    ///
    /// Returns the instances whose scene carries the charging effect; the caller
    /// decides whether this surface may animate at all.
    @discardableResult
    func prepare(
        configuration: MenuBarInstancesConfiguration,
        enabledIDs: Set<UUID>,
        liveInputs: IconInstanceLiveInputs,
        environment: IconInstanceSceneEnvironment,
        now: Date
    ) -> Set<UUID> {
        var charging: Set<UUID> = []
        for instance in configuration.instances
        where instance.isEnabled && instance.hasVisibleContent {
            guard case .ring(let fields) = instance.content,
                  enabledIDs.contains(instance.id) else { continue }
            let scene = refreshScene(
                for: instance, fields: fields, liveInputs: liveInputs,
                environment: environment, now: now
            )
            if scene.outerRing?.effect != nil {
                charging.insert(instance.id)
            }
        }
        return charging
    }

    /// The cached scene for one instance, rebuilt when the settings moved on
    /// since it was resolved. Phase frames reach the cache; data frames replace
    /// it through `prepare`.
    func scene(
        for instance: MenuBarInstance,
        fields: IconLayerFields,
        liveInputs: IconInstanceLiveInputs,
        environment: IconInstanceSceneEnvironment,
        now: Date
    ) -> IconSceneState {
        if let cached = cache[instance.id],
           cached.inputsVersion == settingsVersion,
           cached.fields == fields {
            return cached.scene
        }
        return refreshScene(
            for: instance, fields: fields, liveInputs: liveInputs,
            environment: environment, now: now
        )
    }

    private func refreshScene(
        for instance: MenuBarInstance,
        fields: IconLayerFields,
        liveInputs: IconInstanceLiveInputs,
        environment: IconInstanceSceneEnvironment,
        now: Date
    ) -> IconSceneState {
        let plan = plan(for: instance.id, fields: fields, environment: environment)
        var projected = liveInputs
        if let ids = plan.metricIDs {
            projected.hardwareSnapshot = Self.project(
                liveInputs.hardwareSnapshot, keeping: ids, now: now
            )
        }
        if let cached = cache[instance.id],
           cached.inputsVersion == settingsVersion,
           cached.fields == fields,
           cached.liveInputs == projected {
            return cached.scene
        }
        return build(
            id: instance.id,
            fields: fields,
            liveInputs: projected,
            environment: environment,
            now: now
        )
    }

    private func plan(for id: UUID, fields: IconLayerFields, environment: IconInstanceSceneEnvironment) -> Plan {
        if let cached = plans[id], cached.fields == fields, cached.settingsVersion == settingsVersion {
            return cached
        }
        let presentation = IconInstanceSceneBuilder.presentationSettings(fields: fields, store: settings)
        let bindings = presentation.slotBindings ?? .migrated(
            from: presentation.iconConfiguration,
            bottomIndicatorSource: fields.bottomIndicatorSource
        )
        let selections = [bindings.outerRing, bindings.center, bindings.footer]
        let ids: Set<HardwareMetricID>?
        if selections.contains(where: { $0.hasExternalBinding }) {
            ids = nil
        } else {
            var selected = MenuBarInstanceDemandCoordinator.ringMetricSet(for: fields)
            let registry = environment.registry()
            let context = IconContentDependencyContext(
                configuration: presentation.iconConfiguration,
                targetIsAudio: false,
                bottomIndicatorMetric: fields.bottomIndicatorMetric,
                centerMetric: fields.centerMetric ?? settings.connectionCenterMetric
            )
            for selection in selections {
                for binding in [selection.primary, selection.fallback].compactMap({ $0 }) {
                    selected.formUnion(registry.dependencies(for: binding, context: context).hardwareMetricIDs)
                }
            }
            ids = selected
        }
        let plan = Plan(fields: fields, settingsVersion: settingsVersion, metricIDs: ids)
        plans[id] = plan
        return plan
    }

    static func project(
        _ snapshot: HardwareMetricsSnapshot, keeping ids: Set<HardwareMetricID>, now: Date
    ) -> HardwareMetricsSnapshot {
        guard !ids.isEmpty else { return .empty }
        // One named fan metric consumes the hottest fan, not just index 0.
        let wantsFans = ids.contains { id in
            if case .fanRPM = id { return true }
            return false
        }
        var projected = HardwareMetricsSnapshot()
        for id in ids { projected.samples[id] = snapshot.samples[id] }
        if wantsFans {
            projected.fanCount = snapshot.fanCount
            for (id, value) in snapshot.samples {
                if case .fanRPM = id { projected.samples[id] = value }
            }
        }
        if ids.contains(.memoryPressure) { projected.memoryPressure = snapshot.memoryPressure }
        if ids.contains(.cpuFrequency) { projected.cpuFrequency = snapshot.cpuFrequency }
        // A clock-only transition out of freshness must still rebuild a scene
        // even when the stored sample's payload and timestamp did not change.
        return projected.expiring(at: now)
    }

    private func build(
        id: UUID,
        fields: IconLayerFields,
        liveInputs: IconInstanceLiveInputs,
        environment: IconInstanceSceneEnvironment,
        now: Date
    ) -> IconSceneState {
        let tracker = trackers[id] ?? {
            let tracker = HardwareRingStatusTracker()
            trackers[id] = tracker
            return tracker
        }()
        let scene = IconInstanceSceneBuilder.scene(
            fields: fields,
            store: settings,
            now: now,
            environment: environment.withLiveInputs(liveInputs),
            tracker: tracker
        )
        cache[id] = Entry(
            scene: scene, inputsVersion: settingsVersion, fields: fields, liveInputs: liveInputs
        )
        sceneBuilds += 1
        return scene
    }
}
