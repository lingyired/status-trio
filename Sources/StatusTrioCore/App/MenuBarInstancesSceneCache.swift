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
    private struct DataKey: Equatable {
        var configuration: MenuBarInstancesConfiguration
        var liveInputs: IconInstanceLiveInputs
        var settingsVersion: Int
    }

    private struct Entry {
        var scene: IconSceneState
        var inputsVersion: Int
    }

    private let settings: SettingsStore
    private var cache: [UUID: Entry] = [:]
    private var dataKey: DataKey?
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
        trackers = trackers.filter { ids.contains($0.key) }
    }

    func removeAll() {
        cache.removeAll()
        trackers.removeAll()
        dataKey = nil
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
        let key = DataKey(
            configuration: configuration,
            liveInputs: liveInputs,
            settingsVersion: settingsVersion
        )
        // Same data and same settings: the cached scenes are already the answer,
        // so a repaint triggered by something else (a panel open, an appearance
        // change) pays no mapper/resolver pass at all.
        let reusesCache = key == dataKey
        dataKey = key

        var charging: Set<UUID> = []
        for instance in configuration.instances
        where instance.isEnabled && instance.hasVisibleContent {
            guard case .ring(let fields) = instance.content,
                  enabledIDs.contains(instance.id) else { continue }
            let scene: IconSceneState
            if reusesCache, let cached = cache[instance.id] {
                scene = cached.scene
            } else {
                scene = build(
                    id: instance.id,
                    fields: fields,
                    liveInputs: liveInputs,
                    environment: environment,
                    now: now
                )
            }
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
           cached.inputsVersion == settingsVersion {
            return cached.scene
        }
        return build(
            id: instance.id,
            fields: fields,
            liveInputs: liveInputs,
            environment: environment,
            now: now
        )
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
        cache[id] = Entry(scene: scene, inputsVersion: settingsVersion)
        sceneBuilds += 1
        return scene
    }
}
