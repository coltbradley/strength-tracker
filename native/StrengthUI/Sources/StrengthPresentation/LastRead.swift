// When a page that is kept, but out of sight, last read what it shows. Coming
// back to it a moment later, with nothing changed, asks nothing again.

import Foundation

public struct LastRead: Equatable, Sendable {
    /// As long as the app may be away before it reads everything again.
    public static let holdsFor: TimeInterval = 60

    private var key: String?
    private var at = Date.distantPast

    public init() {}

    /// Everything on the page was asked for. `key` is all that would make it
    /// read again, as it was BEFORE the read: what changed meanwhile does.
    public mutating func keep(_ key: String, now: Date = Date()) {
        self.key = key
        at = now
    }

    public func holds(_ key: String, now: Date = Date()) -> Bool {
        self.key == key && (0..<Self.holdsFor).contains(now.timeIntervalSince(at))
    }
}
