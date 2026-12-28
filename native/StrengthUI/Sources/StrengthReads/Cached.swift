// A read's answer and how fresh it is, shared by both apps: the iPhone's
// StrengthStore re-exports these (its GRDB `ReadCache` is a `ReadCacheStore`),
// so there is ONE definition of "fresh", "offline" and "couldn't refresh".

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

/// "Only what is saved": a read made inside this answers from its saved copy,
/// or with nil, and never asks the server. For a first look while the real
/// read, which does say why it could not refresh, is on its way.
public enum SavedCopy {
    @TaskLocal static var only = false
    /// Inside such a read: a part that is missing may still be on its way.
    public static var isOn: Bool { only }
    public static func of<T: Sendable>(_ read: @Sendable () async -> Cached<T>?) async -> Cached<T>? {
        await $only.withValue(true) { await read() }
    }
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
