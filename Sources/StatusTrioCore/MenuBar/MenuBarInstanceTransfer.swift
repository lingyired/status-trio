import Foundation

/// A portable, human-readable document used to share one menu-bar instance.
///
/// The wrapper leaves room to evolve the file format; decoding also accepts a
/// bare `MenuBarInstance` JSON for files produced by early development builds.
struct MenuBarInstancesDocument: Codable, Sendable {
    static let formatIdentifier = "status-trio.menu-bar-instances"
    static let currentVersion = 1

    var format: String
    var version: Int
    var instances: [MenuBarInstance]

    init(instances: [MenuBarInstance]) {
        self.format = Self.formatIdentifier
        self.version = Self.currentVersion
        self.instances = instances
    }
}

struct MenuBarInstanceDocument: Codable, Sendable {
    static let formatIdentifier = "status-trio.menu-bar-instance"
    static let currentVersion = 1

    var format: String
    var version: Int
    var instance: MenuBarInstance

    init(instance: MenuBarInstance) {
        self.format = Self.formatIdentifier
        self.version = Self.currentVersion
        self.instance = instance
    }
}

enum MenuBarInstanceTransfer {
    static func encode(_ instance: MenuBarInstance) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(MenuBarInstanceDocument(instance: instance))
    }

    static func encodeAll(_ instances: [MenuBarInstance]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(MenuBarInstancesDocument(instances: instances))
    }

    static func decode(_ data: Data) throws -> MenuBarInstance {
        let decoder = JSONDecoder()
        if let document = try? decoder.decode(MenuBarInstanceDocument.self, from: data),
           document.format == MenuBarInstanceDocument.formatIdentifier {
            return document.instance
        }
        return try decoder.decode(MenuBarInstance.self, from: data)
    }

    /// Decodes an import file that may contain one instance, a single-instance
    /// document, a collection document, or a bare instance array.
    static func decodeAll(_ data: Data) throws -> [MenuBarInstance] {
        let decoder = JSONDecoder()
        if let document = try? decoder.decode(MenuBarInstancesDocument.self, from: data),
           document.format == MenuBarInstancesDocument.formatIdentifier {
            return document.instances
        }
        if let document = try? decoder.decode(MenuBarInstanceDocument.self, from: data),
           document.format == MenuBarInstanceDocument.formatIdentifier {
            return [document.instance]
        }
        if let instances = try? decoder.decode([MenuBarInstance].self, from: data) {
            return instances
        }
        return [try decoder.decode(MenuBarInstance.self, from: data)]
    }

    /// A wrapper that swallows per-instance decode failures so one unreadable
    /// entry (for example a newer app version's new metric) cannot kill the
    /// whole batch import.
    private struct LenientlyDecodedInstance: Decodable {
        let instance: MenuBarInstance?

        init(from decoder: Decoder) throws {
            instance = try? MenuBarInstance(from: decoder)
        }
    }

    private struct LenientEnvelope: Decodable {
        let format: String?
        let instances: [LenientlyDecodedInstance]?
    }

    /// Batch-import decoding that skips entries this build cannot read instead
    /// of failing the whole file. Single-instance forms stay strict: a broken
    /// single file has nothing left to salvage.
    ///
    /// - Returns: the readable instances plus how many entries were dropped.
    static func decodeAllLenient(_ data: Data) throws -> (instances: [MenuBarInstance], skipped: Int) {
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(LenientEnvelope.self, from: data),
           envelope.format == MenuBarInstancesDocument.formatIdentifier,
           let entries = envelope.instances {
            let instances = entries.compactMap(\.instance)
            return (instances, entries.count - instances.count)
        }
        if let entries = try? decoder.decode([LenientlyDecodedInstance].self, from: data),
           !entries.isEmpty {
            let instances = entries.compactMap(\.instance)
            return (instances, entries.count - instances.count)
        }
        return (try decodeAll(data), 0)
    }
}
