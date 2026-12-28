import Foundation
import Testing
import StrengthStore
@testable import StrengthSync

private let config = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")
private let owner = "00000000-0000-4000-8000-0000000000a1"
private let t0 = ISOTime.date("2026-12-08T10:00:00.000Z")!

private final class Identity: @unchecked Sendable {
    var id: String?
    init(_ id: String?) { self.id = id }
}

private func sync(_ store: ExercisePrefStore, _ who: Identity, rows: [ExercisePrefRow] = [],
                  fail: Bool = false, during: (@Sendable () -> Void)? = nil) -> ExercisePrefsSync {
    ExercisePrefsSync(store: store, fetch: {
        during?()
        if fail { throw URLError(.notConnectedToInternet) }
        return rows
    }, currentUserId: { who.id })
}

@Suite struct ExercisePrefsSyncTests {
    @Test func adoptsNewerRowsAndQueuesWhatTheServerIsBehindOn() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let store = ExercisePrefStore(log: log)
        try store.update("mine", now: t0) { $0.loadEntry = "per_side" }
        // Already queued by the change itself: the reconcile must not queue it twice.
        let rows = [ExercisePrefRow(exerciseId: "theirs", barKg: 20, updatedAt: "2026-12-08T09:00:00.000Z"),
                    ExercisePrefRow(exerciseId: "mine", loadEntry: "total", updatedAt: "2026-12-08T09:00:00.000Z")]
        let outcome = await sync(store, Identity(owner), rows: rows).reconcile(now: { t0 })
        #expect(outcome == .merged(queued: 0))
        #expect(store.pref("theirs") == ExercisePref(barKg: 20))
        #expect(store.pref("mine") == ExercisePref(loadEntry: "per_side"))
        #expect(try log.all().count == 1)
    }

    @Test func aPrefThatPredatesItsUploadIsQueuedOnce() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let store = ExercisePrefStore(log: log)
        try store.update("a", now: t0) { $0.barKg = 15 }
        try log.markAcked(try log.all()[0].mutationId)
        // The server lost it (or it never landed): it goes again, once.
        let s = sync(store, Identity(owner))
        #expect(await s.reconcile(now: { t0 }) == .merged(queued: 1))
        #expect(await s.reconcile(now: { t0 }) == .merged(queued: 0))
    }

    @Test func nothingHappensUnlessTheLiveIdentityOwnsTheLog() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let store = ExercisePrefStore(log: log)
        let rows = [ExercisePrefRow(exerciseId: "a", barKg: 20, updatedAt: "2026-12-08T09:00:00.000Z")]
        #expect(await sync(store, Identity(nil), rows: rows).reconcile(now: { t0 }) == .notOwner)
        #expect(await sync(store, Identity("someone-else"), rows: rows).reconcile(now: { t0 }) == .notOwner)
        #expect(store.state() == ExercisePrefsState())
    }

    @Test func rowsReadAcrossAnIdentityChangeAreThrownAway() async throws {
        let store = ExercisePrefStore(log: try MutationLog.inMemory(ownerId: owner))
        let who = Identity(owner)
        let rows = [ExercisePrefRow(exerciseId: "a", barKg: 20, updatedAt: "2026-12-08T09:00:00.000Z")]
        let s = sync(store, who, rows: rows, during: { who.id = "someone-else" })
        #expect(await s.reconcile(now: { t0 }) == .notOwner)
        #expect(store.state() == ExercisePrefsState())
    }

    @Test func anUnreadServerChangesNothingAndDoesNotThrottle() async throws {
        let store = ExercisePrefStore(log: try MutationLog.inMemory(ownerId: owner))
        let s = sync(store, Identity(owner), fail: true)
        #expect(await s.reconcile(now: { t0 }) == .unread)
        #expect(await s.reconcileIfDue(now: { t0 }) == .unread)
    }

    @Test func theForegroundTriggerWaitsOutTheInterval() async throws {
        let store = ExercisePrefStore(log: try MutationLog.inMemory(ownerId: owner))
        let s = sync(store, Identity(owner))
        #expect(await s.reconcileIfDue(now: { t0 }) == .merged(queued: 0))
        #expect(await s.reconcileIfDue(now: { t0.addingTimeInterval(60) }) == nil)
        #expect(await s.reconcileIfDue(now: { t0.addingTimeInterval(301) }) == .merged(queued: 0))
    }

    @Test func withMutationsOffItMergesIntoExercisePrefs() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let store = ExercisePrefStore(log: log)
        try store.update("a", now: t0) { $0.barKg = 20 }
        let s = Script([(201, "")])
        let direct = PostgRESTTransport(config: config, token: { "t" }, refresh: {}, load: { try await s.load($0) },
                                        wait: { _ in })
        let contract = MutationContractTransport(direct: direct, log: log, build: "9", enabled: { false })
        #expect(await contract.send(try log.all()[0]) == nil)
        let req = try #require(s.requests.last)
        #expect(req.url?.path == "/rest/v1/exercise_prefs")
        #expect(req.url?.query == "on_conflict=user_id,exercise_id")
        #expect(req.value(forHTTPHeaderField: "Prefer") == "resolution=merge-duplicates,return=minimal")
    }

    @Test func withMutationsOnItIsSentAsSetExercisePref() async throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try ExercisePrefStore(log: log).update("a", now: t0) { $0.loadStyle = "stack" }
        let m = try log.all()[0]
        let s = Script([(200, #"{"status":"accepted","mutation_id":"\#(m.envelopeId)","data":{"state":"current"},"replayed":false}"#)])
        let direct = PostgRESTTransport(config: config, token: { "t" }, refresh: {}, load: { try await s.load($0) },
                                        wait: { _ in })
        let contract = MutationContractTransport(direct: direct, log: log, build: "9", enabled: { true })
        #expect(await contract.send(m) == nil)
        #expect(s.requests.last?.url?.path == "/rest/v1/rpc/apply_mutation")
        let body = try JSONSerialization.jsonObject(with: s.requests.last!.httpBody!) as! [String: Any]
        let env = body["p_envelope"] as! [String: Any]
        #expect(env["name"] as? String == "set_exercise_pref")
    }
}
