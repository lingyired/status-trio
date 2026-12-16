import AppKit
import Foundation

/// First-launch placement for Status Trio's main menu-bar item.
///
/// AppKit persists a status item's menu-bar position under
/// `NSStatusItem Preferred Position <autosaveName>`. The main item previously
/// had no autosave name, so AppKit called it `Item-0`; this helper gives it a
/// stable name, seeds a default position once, migrates a legacy automatic-name
/// position, and keeps the position across visibility changes.
///
/// AppKit deletes the preferred-position entry when a status item is hidden.
/// `rememberCurrentPosition(defaults:)` keeps a private copy before hiding and
/// `restoreCachedPosition(defaults:)` puts it back before showing.
enum StatusItemPlacement {
    /// The main item's fixed identity. Menu-bar instances use their own
    /// `statusTrio.menuBarInstance.<uuid>` names, so this one is unique.
    static let mainStatusItemAutosaveName = "statusTrio.mainStatusItem"
    /// The automatic name AppKit assigns to the first unnamed status item.
    static let legacyMainStatusItemAutosaveName = "Item-0"
    /// About 200 pt from the menu bar's right edge, matching the first-launch
    /// target. AppKit may clamp this to the first available slot on the right.
    static let defaultMainStatusItemPosition: Double = 200

    /// Private copy of the last known AppKit position. It survives a quit while
    /// the main item is hidden, when AppKit has already removed the public key.
    private static let cachedPositionKey =
        "statusTrio.mainStatusItem.cachedPreferredPosition"

    static func preferredPositionKey(for autosaveName: String) -> String {
        "NSStatusItem Preferred Position \(autosaveName)"
    }

    /// Seeds the main item's position if it has no valid stored value yet and
    /// returns the autosave name to apply to the item.
    ///
    /// - A valid value under the new key wins; nothing is written.
    /// - A missing/invalid value falls back to the hidden-position cache, then
    ///   to the legacy `Item-0` position, then to the default.
    ///
    /// The main item is the first `NSStatusItem` this app creates; the menu-bar
    /// instance runtime starts later and every instance has its own explicit
    /// autosave name. AppKit therefore named the old main item `Item-0`, so a
    /// valid legacy position belongs to the main icon and can be migrated.
    @discardableResult
    static func prepareMainStatusItem(
        defaults: UserDefaults = .standard,
        maximumPosition: Double = .greatestFiniteMagnitude
    ) -> String {
        let key = preferredPositionKey(for: mainStatusItemAutosaveName)
        if let existing = defaults.object(forKey: key),
           validPosition(existing, maximumPosition: maximumPosition) != nil {
            return mainStatusItemAutosaveName
        }

        if let cached = cachedPosition(
            defaults: defaults,
            maximumPosition: maximumPosition
        ) {
            defaults.set(cached, forKey: key)
        } else if let legacy = defaults.object(
            forKey: preferredPositionKey(for: legacyMainStatusItemAutosaveName)
        ), let legacyPosition = validPosition(
            legacy,
            maximumPosition: maximumPosition
        ) {
            defaults.set(legacyPosition, forKey: key)
        } else {
            defaults.set(defaultMainStatusItemPosition, forKey: key)
        }
        return mainStatusItemAutosaveName
    }

    /// Keeps the current AppKit position before hiding the item. AppKit removes
    /// the public key when `isVisible` becomes false.
    static func rememberCurrentPosition(
        defaults: UserDefaults = .standard,
        maximumPosition: Double = .greatestFiniteMagnitude
    ) {
        let key = preferredPositionKey(for: mainStatusItemAutosaveName)
        guard let value = defaults.object(forKey: key),
              let position = validPosition(
                  value,
                  maximumPosition: maximumPosition
              ) else { return }
        defaults.set(position, forKey: cachedPositionKey)
    }

    /// Restores the cached position if AppKit removed the public key while the
    /// item was hidden.
    static func restoreCachedPosition(
        defaults: UserDefaults = .standard,
        maximumPosition: Double = .greatestFiniteMagnitude
    ) {
        let key = preferredPositionKey(for: mainStatusItemAutosaveName)
        if let value = defaults.object(forKey: key),
           validPosition(value, maximumPosition: maximumPosition) != nil {
            return
        }
        guard let cached = cachedPosition(
            defaults: defaults,
            maximumPosition: maximumPosition
        ) else { return }
        defaults.set(cached, forKey: key)
    }

    /// A usable position is numeric, not a boolean, finite, positive, and not
    /// beyond the widest available screen. AppKit treats zero as the default
    /// unassigned value, so zero is not a user position.
    static func validPosition(
        _ value: Any?,
        maximumPosition: Double? = nil
    ) -> Double? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let position = number.doubleValue
        guard position.isFinite, position > 0 else { return nil }
        if let maximumPosition, position > maximumPosition {
            return nil
        }
        return position
    }

    /// The widest screen is a safe upper bound for a menu-bar position. It also
    /// rejects stale values written by menu-bar managers such as Ice (for
    /// example, five-digit hidden-section coordinates).
    static var currentScreenMaximumPosition: Double {
        let widths = NSScreen.screens
            .map { Double($0.frame.width) }
            .filter { $0 > 0 }
        return widths.max() ?? 10_000
    }

    private static func cachedPosition(
        defaults: UserDefaults,
        maximumPosition: Double
    ) -> Double? {
        validPosition(
            defaults.object(forKey: cachedPositionKey),
            maximumPosition: maximumPosition
        )
    }
}
