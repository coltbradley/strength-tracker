// Where an account's local store is reached. It opens after the account does,
// and may never open, so what must not be missed meanwhile is kept here.

import Foundation

public final class LocalLink: @unchecked Sendable {
    private let lock = NSLock()
    private var held: LocalSync?
    /// Written before there was a store to mark.
    private var missed: Set<SyncedPart> = []

    public init() {}

    /// nil: read as the app did before there was a local store.
    public var sync: LocalSync? { lock.withLock { held } }

    /// The store is used only once it knows of every write made before it opened.
    public func attach(_ sync: LocalSync) async {
        while true {
            let parts = lock.withLock { () -> Set<SyncedPart> in
                defer { missed = [] }
                if missed.isEmpty { held = sync }
                return missed
            }
            if parts.isEmpty { return }
            await sync.mark(Array(parts))
        }
    }

    public func detach() -> LocalSync? {
        lock.withLock {
            defer { held = nil }
            return held
        }
    }

    /// Runs a write that goes straight to the server. Until a pull has brought
    /// it back, the local rows of `parts` are not shown. Marked before it is
    /// sent, because the app can be killed before the answer; and after it
    /// whatever the answer was, because one that got lost may have landed.
    public func write<T>(_ parts: [SyncedPart], _ op: () async throws -> T) async rethrows -> T {
        let before = sync
        if let before { await before.began(parts) } else { miss(parts) }
        do {
            let answer = try await op()
            await done(parts, before)
            return answer
        } catch {
            await done(parts, before)
            throw error
        }
    }

    private func done(_ parts: [SyncedPart], _ before: LocalSync?) async {
        await before?.ended(parts)
        let sync = self.sync
        guard sync !== before else {
            if sync == nil { miss(parts) }
            return
        }
        // Another store opened while the write was out.
        guard let sync else { return miss(parts) }
        await sync.mark(parts)
        Task { await sync.pull() }
    }

    private func miss(_ parts: [SyncedPart]) { lock.withLock { missed.formUnion(parts) } }
}

/// The overnight sweep closes sessions on the server directly.
public struct MarkedOpenSessions: OpenSessionPort {
    let base: OpenSessionPort
    let link: LocalLink
    public init(_ base: OpenSessionPort, _ link: LocalLink) {
        self.base = base
        self.link = link
    }
    public func listOpen() async throws -> [OpenSessionRow] { try await base.listOpen() }
    public func lastSetAt(_ sessionId: String) async throws -> String? { try await base.lastSetAt(sessionId) }
    public func lastAnySetAt(_ sessionId: String) async throws -> String? { try await base.lastAnySetAt(sessionId) }
    public func complete(_ sessionId: String, endedAt: String) async throws {
        try await link.write([.training]) { try await base.complete(sessionId, endedAt: endedAt) }
    }
    public func discard(_ sessionId: String, discardedAt: String) async throws -> Bool {
        try await link.write([.training]) { try await base.discard(sessionId, discardedAt: discardedAt) }
    }
    public func closedState(_ sessionId: String) async throws -> SessionClosedState? { try await base.closedState(sessionId) }
    public func queuedSetCount(_ sessionId: String) async throws -> Int { try await base.queuedSetCount(sessionId) }
}
