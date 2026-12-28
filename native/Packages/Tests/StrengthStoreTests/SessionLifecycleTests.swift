import Foundation
import Testing
@testable import StrengthStore

// Discard, its outcome, and the local facts the sweep reads (ST-148, audit A-6).

private let owner = "22222222-2222-2222-2222-222222222222"

private func started(_ id: String = "s1") throws -> MutationLog {
    let log = try MutationLog.inMemory(ownerId: owner)
    try SessionWrites.startSession(log, SessionInsert(id: id, plannedWorkoutId: nil, startedAt: "2026-12-08T18:00:00.000Z"))
    return log
}

@Suite struct SessionLifecycleTests {
    @Test func discardQueuesADiscardedAtPatchAloneBehindTheSessionInsert() throws {
        let log = try started()
        let m = try SessionWrites.discard(log, sessionId: "s1", at: ISOTime.date("2026-12-08T18:05:00.000Z")!)
        #expect(m.name == .patchSession)
        let patch = try m.decodeArgs(SessionPatch.self)
        #expect(patch.discardedAt == "2026-12-08T18:05:00.000Z")
        #expect(Set(patch.patchFields.keys) == ["discarded_at"])
        let insert = try log.all().first { $0.name == .insertSession }!
        #expect(m.dependencies == [insert.mutationId])
        // On the mutation contract it is discard_session, never a finish.
        #expect(MutationEnvelopes.mutation(for: m, replacementSetId: nil)?.name == "discard_session")
    }

    @Test func aDiscardIsQueuedUntilTheServerTakesIt() throws {
        let log = try started()
        let m = try SessionWrites.discard(log, sessionId: "s1")
        #expect(try SessionWrites.discardOutcome(log, mutationId: m.mutationId) == .queued)
        try log.markSending(m.mutationId)
        #expect(try SessionWrites.discardOutcome(log, mutationId: m.mutationId) == .queued)
        try log.markAcked(m.mutationId)
        #expect(try SessionWrites.discardOutcome(log, mutationId: m.mutationId) == .discarded)
    }

    @Test func aDiscardOfASessionWithSetsIsRefusedNeverClaimed() throws {
        // Postgres: 23514 "cannot discard a session that contains sets", final.
        let log = try started()
        let m = try SessionWrites.discard(log, sessionId: "s1")
        try log.markDead(m.mutationId, error: MutationError(
            message: "cannot discard a session that contains sets", code: "23514", status: 400))
        #expect(try SessionWrites.discardOutcome(log, mutationId: m.mutationId)
            == .refused(hasSets: true, message: "cannot discard a session that contains sets"))
        // Any other refusal is still a refusal, just not the "has sets" one.
        let other = try SessionWrites.discard(log, sessionId: "s1")
        try log.markDead(other.mutationId, error: MutationError(message: "permission denied", code: "42501", status: 403))
        #expect(try SessionWrites.discardOutcome(log, mutationId: other.mutationId)
            == .refused(hasSets: false, message: "permission denied"))
    }

    @Test func onlyAServerConfirmedZeroIsEmpty() {
        // A local zero the server has not confirmed is not empty.
        #expect(!SessionWrites.resolveSessionSetCount(local: 0, server: nil).confirmedEmpty)
        #expect(SessionWrites.resolveSessionSetCount(local: 0, server: nil).authoritative == false)
        #expect(SessionWrites.resolveSessionSetCount(local: 0, server: 0).confirmedEmpty)
        #expect(SessionWrites.resolveSessionSetCount(local: 0, server: 3) == SessionSetCount(count: 3, authoritative: true))
        #expect(SessionWrites.resolveSessionSetCount(local: 2, server: nil) == SessionSetCount(count: 2, authoritative: true))
        #expect(!SessionWrites.resolveSessionSetCount(local: 2, server: 0).confirmedEmpty)
    }

    @Test func queuedSetsAreEveryUnacknowledgedSetIncludingDead() throws {
        let log = try started()
        let a = try SessionWrites.logSet(log, try makeSet(session: "s1", index: 0))
        let b = try SessionWrites.logSet(log, try makeSet(session: "s1", index: 1))
        _ = try SessionWrites.logSet(log, try makeSet(session: "s1", index: 2))
        _ = try SessionWrites.logSet(log, try makeSet(session: "other", index: 0))
        try log.markAcked(a.mutationId)
        try log.markDead(b.mutationId, error: MutationError(message: "x", code: "23514", status: 400))
        #expect(try SessionWrites.queuedSetCount(log, sessionId: "s1") == 2)
        #expect(try SessionWrites.queuedSetCount(log, sessionId: "never") == 0)
    }

    @Test func pendingUpdatesAreSessionsWithAnUnacknowledgedPatch() throws {
        let log = try started()
        try SessionWrites.startSession(log, SessionInsert(id: "s2", plannedWorkoutId: nil, startedAt: "2026-12-08T19:00:00.000Z"))
        try SessionWrites.startSession(log, SessionInsert(id: "s3", plannedWorkoutId: nil, startedAt: "2026-12-08T20:00:00.000Z"))
        try SessionWrites.finish(log, sessionId: "s1", endedAt: Date(), sessionRpe: nil)
        let d = try SessionWrites.discard(log, sessionId: "s2")
        #expect(try SessionWrites.pendingUpdateSessionIds(log) == ["s1", "s2"])
        try log.markAcked(d.mutationId)
        #expect(try SessionWrites.pendingUpdateSessionIds(log) == ["s1"])
    }
}
