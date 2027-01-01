import Foundation

/// Finds processes that submit GPU work without pause.
///
/// One look only says whether a process submitted work within the last few
/// frames, which a single repaint also satisfies. The verdict therefore uses
/// the last ten looks, and is harder to gain than to lose so it does not flicker.
struct GPUDrawingTracker: Sendable {
    static let recentSubmissionNanoseconds: UInt64 = 50_000_000
    static let historyLength = 10
    static let markCount = 6
    static let releaseCount = 2

    private struct History: Sendable {
        var looks: [Bool] = []
        var isDrawing = false
    }

    private var histories: [ProcessIdentity: History] = [:]

    var drawing: Set<ProcessIdentity> {
        Set(histories.lazy.filter { $0.value.isDrawing }.map(\.key))
    }

    mutating func reset() { histories.removeAll() }

    /// `uptimeNanoseconds` must be taken before `clients` was read, so that work
    /// submitted during the read counts as recent.
    mutating func record(_ clients: [GPUClientCounter], at uptimeNanoseconds: UInt64) {
        var recent: [ProcessIdentity: Bool] = [:]
        for client in clients {
            let isRecent = client.lastSubmittedTime.map {
                $0 >= uptimeNanoseconds || uptimeNanoseconds - $0 < Self.recentSubmissionNanoseconds
            } ?? false
            recent[client.metadata.identity, default: false] = recent[client.metadata.identity] == true || isRecent
        }
        // Building from the current clients drops processes that are gone.
        var next: [ProcessIdentity: History] = [:]
        for (identity, isRecent) in recent {
            var history = histories[identity] ?? History()
            history.looks = (history.looks + [isRecent]).suffix(Self.historyLength)
            let count = history.looks.lazy.filter { $0 }.count
            history.isDrawing = count >= Self.markCount || (history.isDrawing && count > Self.releaseCount)
            next[identity] = history
        }
        histories = next
    }
}
