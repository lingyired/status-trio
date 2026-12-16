import AppKit

/// Resolves SF Symbols against the running macOS release.
///
/// Several symbols used by the app were introduced after Ventura. A missing
/// symbol is not a rendering failure on a newer host, so every call site that
/// can draw a dynamic or versioned glyph goes through this resolver.
enum SymbolFallback {
    static func name(_ preferred: String, _ fallbacks: String...) -> String {
        name(preferred, fallbacks)
    }

    static func name(_ preferred: String, _ fallbacks: [String]) -> String {
        name(preferred, fallbacks, isAvailable: isAvailable)
    }

    static func name(
        _ preferred: String,
        _ fallbacks: [String],
        isAvailable: (String) -> Bool
    ) -> String {
        let candidates = [preferred] + fallbacks
        return candidates.first(where: isAvailable) ?? candidates.last ?? "questionmark.circle"
    }

    /// SF Symbol availability is fixed for the lifetime of the process, but
    /// resolving a name creates an `NSImage` and parses its symbol data. The
    /// icon pipeline asks the same handful of names on every presentation, so
    /// the answer is memoized. `NSCache` keeps the cache thread-safe because
    /// renderers and settings previews can both reach it.
    /// `NSCache` is documented as thread-safe; the compiler cannot infer that
    /// for a static stored property, so the safety annotation is explicit.
    nonisolated(unsafe) private static let availabilityCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 256
        return cache
    }()

    static func isAvailable(_ name: String) -> Bool {
        let key = name as NSString
        if let cached = availabilityCache.object(forKey: key) {
            return cached.boolValue
        }
        let available = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        availabilityCache.setObject(NSNumber(value: available), forKey: key)
        return available
    }
}
