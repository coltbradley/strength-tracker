// Counts what may have made an earlier read untrue or left it short: anything
// this device sent to be written, by any road, and any read without a fresh
// answer. Marked where requests are made, so no screen has to remember to.
// A screen that finds the count as it was, moments after it read, need not ask
// again (StrengthPresentation's `LastRead`).

import Foundation

public enum Unsettled {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func read() -> Int { lock.withLock { value } }
        func raise() { lock.withLock { value += 1 } }
    }

    private static let counter = Counter()

    public static var count: Int { counter.read() }

    /// For a write, both before it is sent and after its answer: a read made
    /// between the two may have missed it.
    public static func mark() { counter.raise() }
}
