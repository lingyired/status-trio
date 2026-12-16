import Foundation

/// Last measured disk-capacity values, persisted across launches. Capacity
/// changes slowly, so showing yesterday's value while the first fresh sample
/// lands is more useful than flashing a dash. Read and written on the main
/// actor by the menu-bar runtime; no timer or background owner is introduced.
struct DiskCapacityCache: Codable, Equatable, Sendable {
    struct Value: Codable, Equatable, Sendable {
        var bytes: Double
        var sampledAt: Date
    }

    struct Volume: Codable, Equatable, Sendable {
        var name: String
        var mountPath: String
        var totalBytes: UInt64
        var freeBytes: UInt64
        var fileSystem: String?
        var isExternal: Bool
        var isReadOnly: Bool

        init(_ reading: DiskVolumeReading) {
            name = reading.name
            mountPath = reading.mountPath
            totalBytes = reading.totalBytes
            freeBytes = reading.freeBytes
            fileSystem = reading.fileSystem
            isExternal = reading.isExternal
            isReadOnly = reading.isReadOnly
        }

        var reading: DiskVolumeReading {
            DiskVolumeReading(
                name: name,
                mountPath: mountPath,
                totalBytes: totalBytes,
                freeBytes: freeBytes,
                fileSystem: fileSystem,
                isExternal: isExternal,
                isReadOnly: isReadOnly
            )
        }
    }

    var usedBytes: Value?
    var freeBytes: Value?
    var externalTotalBytes: Value?
    var externalFreeBytes: Value?
    var volumes: [Volume]? = nil
}

@MainActor
final class DiskCapacityCacheStore {
    static let standard = DiskCapacityCacheStore()

    private static let storageKey = "statusTrio.diskCapacityCache.v1"
    private static let maxAge: TimeInterval = 30 * 24 * 60 * 60

    private let defaults: UserDefaults
    private let key: String
    private let now: () -> Date
    private(set) var cache: DiskCapacityCache?

    init(
        defaults: UserDefaults = .standard,
        key: String = DiskCapacityCacheStore.storageKey,
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.key = key
        self.now = now
        cache = Self.load(defaults: defaults, key: key, now: now())
    }

    /// Stores measured capacity samples. Missing or stale samples never
    /// overwrite a useful cached value, and an unchanged record avoids a
    /// repeated defaults write every sampling tick.
    func record(_ snapshot: HardwareMetricsSnapshot) {
        let timestamp = now()
        var next = cache ?? DiskCapacityCache()

        if let value = measuredValue(snapshot.samples[.diskUsedBytes], at: timestamp) {
            next.usedBytes = value
        }
        if let value = measuredValue(snapshot.samples[.diskFreeBytes], at: timestamp) {
            next.freeBytes = value
        }
        if let value = measuredValue(snapshot.samples[.diskExternalTotalBytes], at: timestamp) {
            next.externalTotalBytes = value
        }
        if let value = measuredValue(snapshot.samples[.diskExternalFreeBytes], at: timestamp) {
            next.externalFreeBytes = value
        }
        if let volumes = snapshot.diskVolumes {
            next.volumes = volumes.map(DiskCapacityCache.Volume.init)
        }
        guard next != cache else { return }
        cache = next
        persist(next)
    }

    /// Cached volumes converted back to the live-reading shape used by the
    /// metric provider. Expired caches are ignored so a replaced disk does not
    /// show an ancient capacity forever.
    var volumes: [DiskVolumeReading]? {
        guard isFresh else { return nil }
        return cache?.volumes?.map(\.reading)
    }

    var isFresh: Bool {
        guard let cache else { return false }
        let values = [
            cache.usedBytes, cache.freeBytes,
            cache.externalTotalBytes, cache.externalFreeBytes,
        ].compactMap { $0 }
        guard let newest = values.map(\.sampledAt).max() else { return false }
        let age = now().timeIntervalSince(newest)
        return age >= -5 && age <= Self.maxAge
    }

    private func measuredValue(
        _ sample: HardwareMetricSample?,
        at timestamp: Date
    ) -> DiskCapacityCache.Value? {
        guard let sample, sample.availability == .measured, let value = sample.value,
              value.isFinite, value >= 0 else { return nil }
        return DiskCapacityCache.Value(bytes: value, sampledAt: timestamp)
    }

    private func persist(_ cache: DiskCapacityCache) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        defaults.set(data, forKey: key)
    }

    private static func load(
        defaults: UserDefaults,
        key: String,
        now: Date
    ) -> DiskCapacityCache? {
        guard let data = defaults.data(forKey: key),
              let cache = try? JSONDecoder().decode(DiskCapacityCache.self, from: data) else {
            return nil
        }
        let values = [
            cache.usedBytes, cache.freeBytes,
            cache.externalTotalBytes, cache.externalFreeBytes,
        ].compactMap { $0 }
        guard let newest = values.map(\.sampledAt).max() else { return nil }
        let age = now.timeIntervalSince(newest)
        guard age >= -5, age <= maxAge else { return nil }
        return cache
    }
}
