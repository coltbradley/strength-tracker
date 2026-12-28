// The Mac's saved reads on disk, belonging to one account at a time (audit
// B-3). The rule is the PWA's (docs/rules/offline.md, "Device cache owner"):
// ONE owner marker, and everything is deleted when it changes, so no read has
// to remember to put an owner in its key. Routes, heart rate and wellness go
// through the same store as everything else, so they are covered by it.
//
// A store handed out for one account goes dead when the account changes: a
// read still in flight for the first account can neither save into the second
// account's cache nor read from it.
//
// The iPhone's `ReadCache` is one SQLite file per account. Both are replaced
// by the ST-167 local store.

import Foundation

public final class AccountCache: @unchecked Sendable {
    /// Entries older than this are dropped when the cache is opened: some keys
    /// name a day or an activity, so without it the folder only ever grows.
    static let keepFor: TimeInterval = 90 * 86_400

    private let directory: URL
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    /// Counts opens and clears; a store from an earlier count is dead.
    private var generation = 0

    /// `directory` is this cache's alone: clearing deletes all of it.
    public init(directory: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.directory = directory
        self.now = now
    }

    /// The store for `owner`. Another account's entries, or entries whose
    /// owner cannot be read, are deleted first; if they cannot be, this throws
    /// and there is no store.
    public func open(owner: String) throws -> ReadCacheStore {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        let saved = try? String(contentsOf: ownerFile, encoding: .utf8)
        if saved != owner {
            try wipe()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            #if canImport(Darwin)
            // Not in Time Machine: it is a copy of what the server holds.
            var folder = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? folder.setResourceValues(values)
            #endif
            try Data(owner.utf8).write(to: ownerFile, options: .atomic)
        }
        prune()
        return Store(cache: self, generation: generation)
    }

    /// Sign-out: every entry and the marker go, and open stores go dead.
    public func clear() throws {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        try wipe()
    }

    /// Frees the room and stays open: the account's marker is kept, so the
    /// stores handed out go on saving for it.
    public func removeEntries() throws {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where file.pathExtension == "entry" {
            try FileManager.default.removeItem(at: file)
        }
    }

    // MARK: Files

    private struct Entry: Codable {
        var at: Date
        var data: Data
    }

    private var ownerFile: URL { directory.appendingPathComponent("owner") }

    /// Hex of the key, so no key can name a path outside the folder.
    private func file(_ key: String) -> URL {
        directory.appendingPathComponent(key.utf8.map { String(format: "%02x", $0) }.joined() + ".entry")
    }

    private func wipe() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    private func prune() {
        let cutoff = now().addingTimeInterval(-Self.keepFor)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "entry" {
            guard let entry = read(file), entry.at >= cutoff else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
        }
    }

    private func read(_ file: URL) -> Entry? {
        (try? Data(contentsOf: file)).flatMap { try? PropertyListDecoder().decode(Entry.self, from: $0) }
    }

    private struct Store: ReadCacheStore {
        let cache: AccountCache
        let generation: Int

        func put(_ key: String, _ data: Data, at: Date) throws {
            cache.lock.lock()
            defer { cache.lock.unlock() }
            guard generation == cache.generation else { return }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let file = cache.file(key)
            try encoder.encode(Entry(at: at, data: data)).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }

        func get(_ key: String) throws -> (Data, Date)? {
            cache.lock.lock()
            defer { cache.lock.unlock() }
            guard generation == cache.generation else { return nil }
            return cache.read(cache.file(key)).map { ($0.data, $0.at) }
        }
    }
}
