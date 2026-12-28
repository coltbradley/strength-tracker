// What a screen says about the age of what it shows. Offline and "the server
// said no" are different sentences (AGENTS.md, Offline: cached reads).

import Foundation
import StrengthReads

public extension SavedCopy {
    /// `of`, for a page that says "this week" and "last week": only a copy
    /// saved earlier today, whose weeks are still these. An older one is not
    /// a first look but an answer about other weeks.
    static func ofToday<T: Sendable>(_ zone: TimeZone, now: Date = Date(), _ read: @Sendable () async -> Cached<T>?) async -> Cached<T>? {
        guard let saved = await of(read), Dates.localDate(saved.fetchedAt, zone) == Dates.localDate(now, zone) else { return nil }
        return saved
    }
}

public enum Freshness {
    /// nil when the answer is fresh; otherwise one line for a banner.
    public static func banner(stale: StaleReason?, fetchedAt: Date, timeZone: TimeZone) -> String? {
        guard let stale else { return nil }
        let day = Dates.shortDay(Dates.localDate(fetchedAt, timeZone))
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        let t = c.dateComponents([.hour, .minute], from: fetchedAt)
        let asOf = "\(day) \(String(format: "%02d:%02d", t.hour ?? 0, t.minute ?? 0))"
        switch stale {
        case .offline:
            return "Offline. Showing what was saved \(asOf)."
        case .refused(let message):
            return "Couldn't refresh (\(message)). Showing what was saved \(asOf)."
        }
    }

    /// When a read has no answer at all (`Cached` is nil). `Cached?` does not
    /// say whether the server was unreachable or refused, so neither is claimed.
    public static let nothingYet = "Nothing is saved on this device yet, and nothing could be loaded."
}
