import Foundation
import OSLog

private let menuBarGroupsPersistenceLogger = Logger(
    subsystem: "com.lingsmbp.StatusTrio",
    category: "menubar-groups"
)

/// Stores the merged menu-bar items.
///
/// Groups are additive state: an older build that never heard of them simply
/// shows every instance as its own status item again. There is therefore no
/// downgrade projection to keep in sync (unlike `MenuBarInstancesPersistence`),
/// only one key, and a decode failure falls back to "no groups" instead of
/// failing the launch.
enum MenuBarGroupsPersistence {
    static let defaultsKey = "menuBarGroups.v1"

    static func load(from defaults: UserDefaults) -> MenuBarGroupsConfiguration {
        guard let data = defaults.data(forKey: defaultsKey) else { return .empty }
        do {
            let decoded = try JSONDecoder().decode(MenuBarGroupsConfiguration.self, from: data)
            let validated = decoded.validated()
            if !validated.warnings.isEmpty {
                menuBarGroupsPersistenceLogger.warning(
                    "Repaired stored menu-bar groups: \(validated.warnings.joined(separator: " | "), privacy: .public)"
                )
            }
            return validated.config
        } catch {
            menuBarGroupsPersistenceLogger.error(
                "Failed to decode stored menu-bar groups; keeping none: \(String(describing: error), privacy: .public)"
            )
            return .empty
        }
    }

    static func save(_ configuration: MenuBarGroupsConfiguration, to defaults: UserDefaults) {
        do {
            let data = try JSONEncoder().encode(configuration)
            defaults.set(data, forKey: defaultsKey)
        } catch {
            menuBarGroupsPersistenceLogger.error(
                "Failed to encode menu-bar groups: \(String(describing: error), privacy: .public)"
            )
        }
    }
}
