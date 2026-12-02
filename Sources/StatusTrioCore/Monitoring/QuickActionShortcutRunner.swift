import AppKit
import Combine
import Foundation

/// The Shortcuts-backed controls report command status/output, not a fabricated
/// live system state. macOS does not expose public third-party readers/writers
/// for every one of these controls.
enum QuickActionShortcutStatus: Equatable, Sendable {
    case checking
    case missing
    case ready
    case running
    case executed(String?)
    case failed
    case unsupported
}

private enum QuickActionShortcutExecutionError: LocalizedError, Sendable {
    case commandUnavailable
    case launchFailed(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .commandUnavailable:
            "The macOS Shortcuts command is unavailable."
        case .launchFailed(let message):
            message
        case .commandFailed(let message):
            message.isEmpty ? "The shortcut could not be run." : message
        }
    }
}

/// Availability of system actions exposed by the macOS Shortcuts library.
/// Set Night Shift was added to Shortcuts in macOS 13.3; keep the catalog
/// visible but prevent a dead action on 13.0–13.2.
enum QuickActionShortcutSupport {
    static func isSupported(
        _ action: QuickActionID,
        osVersion: OperatingSystemVersion
    ) -> Bool {
        guard action == .nightShift else { return true }
        return osVersion.majorVersion > 13
            || (osVersion.majorVersion == 13 && osVersion.minorVersion >= 3)
    }
}

/// Uses Apple's supported /usr/bin/shortcuts command. No AppleScript,
/// Accessibility automation, private preference writes, or privileged helper.
@MainActor
final class QuickActionShortcutRunner: ObservableObject {
    @Published private(set) var statuses: [QuickActionID: QuickActionShortcutStatus] =
        Dictionary(uniqueKeysWithValues: QuickActionID.shortcutActions.map { ($0, .checking) })
    @Published private(set) var lastError: String?

    private var refreshTask: Task<Void, Never>?

    func status(for action: QuickActionID) -> QuickActionShortcutStatus {
        statuses[action] ?? .checking
    }

    func refreshAvailability() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            guard let self else { return }
            await self.loadAvailability()
            self.refreshTask = nil
        }
    }

    func run(_ action: QuickActionID) {
        guard let shortcutName = action.shortcutName else { return }
        guard QuickActionShortcutSupport.isSupported(
            action,
            osVersion: ProcessInfo.processInfo.operatingSystemVersion
        ) else {
            statuses[action] = .unsupported
            return
        }
        guard status(for: action) != .running else { return }

        Task { [weak self] in
            guard let self else { return }
            if let refreshTask = self.refreshTask {
                await refreshTask.value
            } else if self.status(for: action) == .checking {
                await self.loadAvailability()
            }

            switch self.status(for: action) {
            case .missing:
                self.openShortcuts()
                return
            case .running, .unsupported:
                return
            case .checking, .ready, .executed, .failed:
                break
            }

            self.statuses[action] = .running
            self.lastError = nil
            do {
                let output = try await Self.execute(["run", shortcutName])
                self.statuses[action] = .executed(output.isEmpty ? nil : output)
            } catch {
                self.statuses[action] = .failed
                self.lastError = error.localizedDescription
            }
        }
    }

    func openShortcuts() {
        let url = URL(fileURLWithPath: "/System/Applications/Shortcuts.app", isDirectory: true)
        NSWorkspace.shared.open(url)
    }

    private func loadAvailability() async {
        do {
            let output = try await Self.execute(["list"])
            let names = Set(output
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            lastError = nil
            for action in QuickActionID.shortcutActions {
                guard let name = action.shortcutName else { continue }
                guard QuickActionShortcutSupport.isSupported(
                    action,
                    osVersion: ProcessInfo.processInfo.operatingSystemVersion
                ) else {
                    statuses[action] = .unsupported
                    continue
                }
                guard names.contains(name) else {
                    statuses[action] = .missing
                    continue
                }
                // Preserve the last execution output while refreshing only
                // whether the named shortcut still exists.
                switch statuses[action] {
                case .some(.executed), .some(.running):
                    continue
                default:
                    statuses[action] = .ready
                }
            }
        } catch {
            for action in QuickActionID.shortcutActions {
                statuses[action] = .failed
            }
            lastError = error.localizedDescription
        }
    }

    private static func execute(_ arguments: [String]) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let executable = "/usr/bin/shortcuts"
            guard FileManager.default.isExecutableFile(atPath: executable) else {
                throw QuickActionShortcutExecutionError.commandUnavailable
            }

            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = pipe
            process.standardError = pipe

            do {
                try process.run()
            } catch {
                throw QuickActionShortcutExecutionError.launchFailed(error.localizedDescription)
            }

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard process.terminationStatus == 0 else {
                throw QuickActionShortcutExecutionError.commandFailed(output)
            }
            return output
        }.value
    }
}
