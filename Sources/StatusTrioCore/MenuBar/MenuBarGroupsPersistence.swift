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
/// only one key. A missing or unreadable key restores the first-launch state
/// (default group plus two empty custom groups) once and writes it instead of
/// failing the launch.
enum MenuBarGroupsPersistence {
    static let defaultsKey = "menuBarGroups.v1"

    static func load(from defaults: UserDefaults) -> MenuBarGroupsConfiguration {
        guard let data = defaults.data(forKey: defaultsKey) else {
            let initial = MenuBarGroupsConfiguration.initial
            save(initial, to: defaults)
            return initial
        }
        do {
            let decoded = try JSONDecoder().decode(MenuBarGroupsConfiguration.self, from: data)
            let validated = decoded.validated()
            if !validated.warnings.isEmpty {
                menuBarGroupsPersistenceLogger.warning(
                    "Repaired stored menu-bar groups: \(validated.warnings.joined(separator: " | "), privacy: .public)"
                )
            }
            if validated.config != decoded {
                save(validated.config, to: defaults)
            }
            return validated.config
        } catch {
            menuBarGroupsPersistenceLogger.error(
                "Failed to decode stored menu-bar groups; restoring initial state: \(String(describing: error), privacy: .public)"
            )
            let initial = MenuBarGroupsConfiguration.initial
            save(initial, to: defaults)
            return initial
        }
    }

    static func save(_ configuration: MenuBarGroupsConfiguration, to defaults: UserDefaults) {
        let normalized = configuration.validated().config
        do {
            let data = try JSONEncoder().encode(normalized)
            defaults.set(data, forKey: defaultsKey)
        } catch {
            menuBarGroupsPersistenceLogger.error(
                "Failed to encode menu-bar groups: \(String(describing: error), privacy: .public)"
            )
        }
    }
}
