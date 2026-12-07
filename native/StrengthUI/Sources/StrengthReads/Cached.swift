// A read's answer and how fresh it is. Same definitions as `Cached` and
// `StaleReason` in the iPhone v0 branch (native/Packages/Sources/StrengthStore/
// ReadCache.swift on claude/native-iphone-v0-b453d2), which is not on main.
// They live here, with no dependencies, so both apps can import ONE copy: the
// proposal in native/README.md is that the iPhone's `StrengthSync` protocol
// imports these from StrengthReads instead of defining its own.

import Foundation

public struct Cached<T: Sendable>: Sendable {
    public var value: T
    public var fetchedAt: Date
    /// nil: fresh from the server. Otherwise why the cache was served.
    public var stale: StaleReason?
    public init(value: T, fetchedAt: Date, stale: StaleReason?) {
        self.value = value
        self.fetchedAt = fetchedAt
        self.stale = stale
    }
}

/// "The server never answered" is not "the server said no" (AGENTS.md,
/// Offline: cached reads).
public enum StaleReason: Equatable, Sendable {
    case offline
    case refused(String)
}

/// Where a read keeps its last good answer. The iPhone's GRDB `ReadCache`
/// (one SQLite file per account) has exactly this `put`/`get` pair, so it
/// conforms without changes; `InMemoryReadCache` is for tests and previews.
public protocol ReadCacheStore: Sendable {
    func put(_ key: String, _ data: Data, at: Date) throws
    func get(_ key: String) throws -> (Data, Date)?
}

public final class InMemoryReadCache: ReadCacheStore, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: (Data, Date)] = [:]

    public init() {}

    public func put(_ key: String, _ data: Data, at: Date) throws {
        lock.lock()
        defer { lock.unlock() }
        entries[key] = (data, at)
    }

    public func get(_ key: String) throws -> (Data, Date)? {
        lock.lock()
        defer { lock.unlock() }
        return entries[key]
    }
}
