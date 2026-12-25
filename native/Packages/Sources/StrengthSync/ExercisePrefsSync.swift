// Cross-device sync for the per-exercise preference record, the loop half of
// pwa/src/lib/exercisePrefsSync.ts. The record, its merge and its store are in
// StrengthStore/ExercisePrefs.swift.
//
// WRITE: a local change is queued by ExercisePrefStore.update as a
// `set_exercise_pref` mutation in the same transaction as the change. The
// upload worker sends it like any queued write (through `apply_mutation`,
// held on `unsupported`; direct only with mutations off in Settings).
//
// READ: on sign-in, on foreground (at most every few minutes) and on demand,
// the account's rows are fetched FRESH and merged last-write-wins by
// `updated_at`. Local entries that are newer, or that the server has never
// seen, are queued in the same pass.
//
// IDENTITY: the prefs live in the account's own log, so another account never
// sees them. Nothing is merged or queued unless the live identity is this
// log's owner, and rows fetched while identity changed are thrown away.

import Foundation
import StrengthStore

public actor ExercisePrefsSync {
    public enum Outcome: Equatable, Sendable {
        /// Merged; `queued` uploads went into the log.
        case merged(queued: Int)
        /// The server could not be read (offline or refused). Nothing changed.
        case unread
        /// The live identity is not this log's owner (signed out, unknown, or another account).
        case notOwner
    }

    let store: ExercisePrefStore
    let fetch: @Sendable () async throws -> [ExercisePrefRow]
    let currentUserId: @Sendable () -> String?
    let interval: TimeInterval
    var lastRun: Date?

    public init(store: ExercisePrefStore, fetch: @escaping @Sendable () async throws -> [ExercisePrefRow],
                currentUserId: @escaping @Sendable () -> String?, interval: TimeInterval = 5 * 60) {
        self.store = store
        self.fetch = fetch
        self.currentUserId = currentUserId
        self.interval = interval
    }

    /// Pull, merge, and queue what the server is behind on. Actor-serialized.
    @discardableResult
    public func reconcile(now: @Sendable () -> Date = { Date() }) async -> Outcome {
        let owner = store.ownerId
        guard currentUserId() == owner else { return .notOwner }
        // A pref the server refused for good is forgotten before anything is
        // compared, or this pass would queue it again.
        try? store.dropRefused()
        let rows: [ExercisePrefRow]
        do {
            rows = try await fetch()
        } catch {
            return .unread
        }
        lastRun = now()
        // Identity may have changed while we waited: these rows are then not
        // this log's owner's, and are not merged.
        guard currentUserId() == owner else { return .notOwner }
        let merged = ExercisePrefs.merge(store.state(), remote: rows, now: now())
        let pending = (try? store.pendingKeys()) ?? []
        let uploads = merged.uploads.filter { !pending.contains(ExercisePrefs.pendingKey($0.exerciseId, $0.updatedAt)) }
        do {
            try store.commitMerge(merged.state, uploads: uploads, now: now())
        } catch {
            return .unread
        }
        return .merged(queued: uploads.count)
    }

    /// The foreground trigger: a reconcile unless one landed within `interval`.
    @discardableResult
    public func reconcileIfDue(now: @Sendable () -> Date = { Date() }) async -> Outcome? {
        if let lastRun, now().timeIntervalSince(lastRun) < interval { return nil }
        return await reconcile(now: now)
    }
}
