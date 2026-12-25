// The last few reported errors, kept in memory for "Report a problem"
// (errors.ts recentErrorLog). Everything still goes on to the real reporter.

import Foundation

public final class RecentErrors: ErrorReporter, @unchecked Sendable {
    static let cap = 5
    private let next: any ErrorReporter
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var lines: [String] = []

    public init(_ next: any ErrorReporter, now: @escaping @Sendable () -> Date = { Date() }) {
        self.next = next
        self.now = now
    }

    public func report(_ event: ErrorEvent) {
        let codes = ["code", "status"].compactMap { k in event.tags[k].map { "\(k) \($0)" } }
        let line = ([now().ISO8601Format(), event.title] + codes).joined(separator: " ")
        lock.withLock { lines = Array((lines + [line]).suffix(Self.cap)) }
        next.report(event)
    }

    /// Oldest first, one per line; "none" when nothing went wrong.
    public var log: String {
        lock.withLock { lines.isEmpty ? "none" : lines.joined(separator: "\n") }
    }
}
