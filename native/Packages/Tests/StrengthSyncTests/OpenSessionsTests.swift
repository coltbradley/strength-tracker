import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import StrengthStore
@testable import StrengthSync

// The overnight sweep, the orphan and the midnight gate (ST-148, audit A-6),
// as a table over a fake port: the same matrix as the PWA's syncOpenSessions.

/// A scripted server plus this device's queue, recording every write.
final class FakeOpenSessions: OpenSessionPort, @unchecked Sendable {
    var open: [OpenSessionRow]
    var lastSet: [String: String] = [:]
    /// newest set of any kind, voided included (`sets`)
    var anyLastSet: [String: String] = [:]
    var queued: [String: Int] = [:]
    var closed: [String: SessionClosedState] = [:]
    var discardApplies = true
    var discardError: Error?
    private(set) var completed: [(id: String, endedAt: String)] = []
    private(set) var discarded: [String] = []

    init(_ open: [OpenSessionRow]) { self.open = open }

    func listOpen() async throws -> [OpenSessionRow] { open }
    func lastSetAt(_ sessionId: String) async throws -> String? { lastSet[sessionId] }
    func lastAnySetAt(_ sessionId: String) async throws -> String? { anyLastSet[sessionId] }
    func complete(_ sessionId: String, endedAt: String) async throws { completed.append((sessionId, endedAt)) }
    func discard(_ sessionId: String, discardedAt: String) async throws -> Bool {
        if let discardError { throw discardError }
        discarded.append(sessionId)
        return discardApplies
    }
    func closedState(_ sessionId: String) async throws -> SessionClosedState? { closed[sessionId] }
    func queuedSetCount(_ sessionId: String) async throws -> Int { queued[sessionId] ?? 0 }
}

/// Calendar days in a fixed zone, so 23:50 and 00:10 are unambiguous.
private let zone = TimeZone(identifier: "America/Chicago")!
private func day(_ iso: String) -> String? { OpenSessions.localDay(of: iso, timeZone: zone) }

private let yesterday = "2026-12-07T18:00:00.000-06:00"
private let today = "2026-12-08"

private func row(_ id: String, _ startedAt: String) -> OpenSessionRow {
    OpenSessionRow(id: id, plannedWorkoutId: "pw-\(id)", startedAt: startedAt)
}

@Suite struct OpenSessionsTests {
    @Test func aWorkoutStartedDuringTheSweepIsNeverAnOrphan() {
        let row = OpenSessionRow(id: "s", plannedWorkoutId: nil, startedAt: "2026-12-08T18:00:00.000Z")
        func left(active: String? = nil, since: Set<String> = [], pending: Set<String> = []) -> String? {
            OpenSessions.unclaimed(row, activeId: active, startedSince: since, pendingUpdateIds: pending)?.id
        }
        #expect(left(active: "s") == nil, "it is the one in hand")
        #expect(left(since: ["s"]) == nil, "begun and already closed here")
        #expect(left(pending: ["s"]) == nil)
        #expect(left(active: "other", since: ["other"]) == "s")
        #expect(left() == "s", "begun here before, its pointer lost: the card is the way back")
    }

    @Test func anEmptyStaleSessionThisDeviceHoldsIsDiscarded() async throws {
        let port = FakeOpenSessions([row("mine", yesterday)])
        let r = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: port)
        #expect(port.discarded == ["mine"])
        #expect(port.completed.isEmpty)
        #expect(r == OpenSessionSync(autoDiscarded: 1, clearedActive: true, orphan: nil))
    }

    @Test func aStaleSessionWithSetsIsCompletedAtItsLastSetAndNeverDiscarded() async throws {
        // Held here or not: any device may complete.
        let port = FakeOpenSessions([row("mine", yesterday), row("foreign", yesterday)])
        port.lastSet = ["mine": "2026-12-07T19:10:00.000-06:00", "foreign": "2026-12-07T20:00:00.000-06:00"]
        let r = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: port)
        #expect(port.discarded.isEmpty)
        #expect(port.completed.map(\.id) == ["mine", "foreign"])
        #expect(port.completed[0].endedAt == "2026-12-07T19:10:00.000-06:00")
        #expect(r.autoCompleted == 2)
        #expect(r.clearedActive)
    }

    @Test func endedAtIsClampedToStartedAt() async throws {
        let port = FakeOpenSessions([row("s", yesterday)])
        port.lastSet = ["s": "2026-12-07T17:59:00.000-06:00"] // a clock-skewed set before the start
        _ = try await OpenSessions.sync(activeId: nil, today: today, localDayOf: day, port: port)
        #expect(port.completed.first?.endedAt == yesterday)
    }

    @Test func aForeignStaleSessionThatLooksEmptyStaysOpen() async throws {
        // Another phone's session: its sets may still be waiting for signal.
        let port = FakeOpenSessions([row("foreign", yesterday)])
        let r = try await OpenSessions.sync(activeId: nil, today: today, localDayOf: day, port: port)
        #expect(port.discarded.isEmpty)
        #expect(port.completed.isEmpty)
        #expect(r == OpenSessionSync())
    }

    @Test func aForeignOpenSessionTodayIsTheOrphanAndIsNotDiscarded() async throws {
        let foreign = row("foreign", "2026-12-08T07:30:00.000-06:00")
        let port = FakeOpenSessions([foreign])
        let r = try await OpenSessions.sync(activeId: nil, today: today, localDayOf: day, port: port)
        #expect(r.orphan == foreign)
        #expect(port.discarded.isEmpty)
        #expect(port.completed.isEmpty)
        // Holding a different live session does not hide it.
        let both = FakeOpenSessions([row("mine", "2026-12-08T07:00:00.000-06:00"), foreign])
        let r2 = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: both)
        #expect(r2.orphan == foreign)
        #expect(both.discarded.isEmpty)
    }

    @Test func theSessionThisDeviceHoldsIsNeverItsOwnOrphan() async throws {
        let port = FakeOpenSessions([row("mine", "2026-12-08T07:00:00.000-06:00")])
        let r = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: port)
        #expect(r == OpenSessionSync())
    }

    @Test func setsStillQueuedHereLeaveTheSessionAlone() async throws {
        // The server says no sets, but two are still uploading from this phone.
        let port = FakeOpenSessions([row("mine", yesterday)])
        port.queued = ["mine": 2]
        let r = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: port)
        #expect(port.discarded.isEmpty)
        #expect(port.completed.isEmpty)
        #expect(!r.clearedActive)
    }

    @Test func aSessionWithAQueuedUpdateIsNeitherClosedNorSurfaced() async throws {
        let port = FakeOpenSessions([row("ended-offline", yesterday), row("discarded-offline", "2026-12-08T07:00:00.000-06:00")])
        let r = try await OpenSessions.sync(activeId: nil, today: today, localDayOf: day,
                                            pendingUpdateIds: ["ended-offline", "discarded-offline"], port: port)
        #expect(port.discarded.isEmpty)
        #expect(port.completed.isEmpty)
        #expect(r.orphan == nil)
    }

    @Test func aPointerAtASessionClosedElsewhereIsClearedButAMissingRowIsKept() async throws {
        let closed = FakeOpenSessions([])
        closed.closed = ["mine": SessionClosedState(endedAt: "2026-12-08T08:00:00Z", discardedAt: nil)]
        let r = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: closed)
        #expect(r.clearedActive)

        // Not on the server at all: its insert may still be in this phone's queue.
        let missing = FakeOpenSessions([])
        let kept = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: missing)
        #expect(!kept.clearedActive)
    }

    @Test func aDiscardThatLostTheRaceIsNotCountedButThePointerStillGoes() async throws {
        let port = FakeOpenSessions([row("mine", yesterday)])
        port.discardApplies = false // ended on another device after the listing
        let r = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: port)
        #expect(r.autoDiscarded == 0)
        #expect(r.clearedActive)
    }

    @Test func aSessionWhoseOnlySetsAreVoidedIsCompletedNotStuck() async throws {
        // #108: every set was voided, so `v_live_sets` (lastSetAt) says empty,
        // but the discard guard counts `sets` and refuses with 23514. The
        // sweep used to throw on every launch from then on.
        let today8am = row("foreign", "2026-12-08T07:30:00.000-06:00")
        let port = FakeOpenSessions([row("mine", yesterday), today8am])
        port.discardError = OpenSessionError("cannot discard a session that contains sets", code: "23514")
        port.anyLastSet = ["mine": "2026-12-07T19:05:00.000-06:00"]
        let r = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: port)
        #expect(port.completed.map(\.id) == ["mine"])
        #expect(port.completed.first?.endedAt == "2026-12-07T19:05:00.000-06:00")
        #expect(port.discarded.isEmpty)
        // Counted as completed, pointer cleared, and the sweep carried on to the orphan.
        #expect(r == OpenSessionSync(autoCompleted: 1, autoDiscarded: 0, clearedActive: true, orphan: today8am))
    }

    @Test func aRefusedDiscardCompletesAtTheStartWhenNoSetTimeIsBefore() async throws {
        let port = FakeOpenSessions([row("mine", yesterday)])
        port.discardError = OpenSessionError("cannot discard a session that contains sets", code: "23514")
        // a clock-skewed set before the start: clamped (ended_at >= started_at)
        port.anyLastSet = ["mine": "2026-12-07T17:00:00.000-06:00"]
        _ = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: port)
        #expect(port.completed.first?.endedAt == yesterday)
        // and when the set cannot be read back at all (a race), the start
        let unread = FakeOpenSessions([row("mine", yesterday)])
        unread.discardError = OpenSessionError("cannot discard a session that contains sets", code: "23514")
        _ = try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: unread)
        #expect(unread.completed.first?.endedAt == yesterday)
    }

    @Test func anyOtherDiscardFailureStillWaitsForTheNextRun() async throws {
        let port = FakeOpenSessions([row("mine", yesterday)])
        port.discardError = OpenSessionError("permission denied", code: "42501")
        await #expect(throws: OpenSessionError.self) {
            try await OpenSessions.sync(activeId: "mine", today: today, localDayOf: day, port: port)
        }
        #expect(port.completed.isEmpty)
    }

    @Test func aLiveSessionStartedAt2350IsNotAutoCompletedAtMidnight() async throws {
        let start = "2026-12-07T23:50:00.000-06:00"
        #expect(day(start) == "2026-12-07")
        let port = FakeOpenSessions([row("live", start)])
        port.lastSet = ["live": "2026-12-07T23:58:00.000-06:00"]

        var gate = SweepGate()
        // 23:40, the app opens with nothing in progress: the launch run goes.
        let launchRun = gate.shouldRun(holdingLiveSession: false)
        #expect(launchRun)
        // Before midnight the 23:50 session is today's business.
        _ = try await OpenSessions.sync(activeId: "live", today: "2026-12-07", localDayOf: day, port: port)
        #expect(port.completed.isEmpty)
        // 00:00: the day changes under the running app while this phone holds
        // the live session. The re-run stands down: the sweep never sees it.
        let midnightRun = gate.shouldRun(holdingLiveSession: true)
        #expect(!midnightRun)
        #expect(port.completed.isEmpty)
        // (Had it run, it would have closed the workout under the lifter.)
        let wouldHave = try await OpenSessions.sync(activeId: "live", today: "2026-12-08", localDayOf: day,
                                                    port: FakeOpenSessions(port.open).with(lastSet: port.lastSet))
        #expect(wouldHave.autoCompleted == 1 && wouldHave.clearedActive)
        // With no live session the day-change re-run goes again, and a fresh
        // launch always runs: an abandoned session is still caught.
        let idleRun = gate.shouldRun(holdingLiveSession: false)
        #expect(idleRun)
        var relaunch = SweepGate()
        let relaunchRun = relaunch.shouldRun(holdingLiveSession: true)
        #expect(relaunchRun)
    }

    @Test func localDayIsTheDeviceCalendarAndUnreadableTimesAreLeftAlone() async throws {
        #expect(OpenSessions.localDay(of: "2026-12-08T05:50:00Z", timeZone: zone) == "2026-12-07")
        #expect(OpenSessions.localDay(of: "2026-12-08 06:10:00.123+00", timeZone: zone) == "2026-12-08")
        let port = FakeOpenSessions([row("odd", "not a time")])
        let r = try await OpenSessions.sync(activeId: "odd", today: today, localDayOf: day, port: port)
        #expect(port.discarded.isEmpty && port.completed.isEmpty)
        #expect(!r.clearedActive)
    }
}

extension FakeOpenSessions {
    func with(lastSet: [String: String]) -> FakeOpenSessions {
        self.lastSet = lastSet
        return self
    }
}

// The real port's wire: conditional writes on the mutation contract, never a
// direct write in answer to `unsupported`; the Settings toggle's direct patch
// keeps the same precondition.
@Suite struct SupabaseOpenSessionsWireTests {
    private func port(_ s: Script, contract: Bool = true) throws -> SupabaseOpenSessions {
        SupabaseOpenSessions(config: SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon"),
                             log: try MutationLog.inMemory(ownerId: "o"), build: "test", useContract: { contract },
                             token: { "t" }, load: { try await s.load($0) }, newId: { "mid-1" })
    }

    private func body(_ r: URLRequest) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: r.httpBody ?? Data())) as? [String: Any] ?? [:]
    }

    @Test func discardIsDiscardSessionPreconditionOpenAndReportsApplied() async throws {
        let s = Script([(200, #"{"status":"accepted","mutation_id":"mid-1","data":{"session_id":"s1","applied":false,"reason":"precondition_failed"}}"#)])
        let applied = try await port(s).discard("s1", discardedAt: "2026-12-08T10:00:00.000Z")
        #expect(applied == false)
        #expect(s.requests.first?.url?.path == "/rest/v1/rpc/apply_mutation")
        let env = body(s.requests[0])["p_envelope"] as? [String: Any]
        #expect(env?["name"] as? String == "discard_session")
        let args = env?["args"] as? [String: Any]
        #expect(args?["precondition"] as? String == "open")
        #expect((args?["patch"] as? [String: String]) == ["discarded_at": "2026-12-08T10:00:00.000Z"])
    }

    @Test func completeIsFinishSessionPreconditionEndedAtNull() async throws {
        let s = Script([(200, #"{"status":"accepted","mutation_id":"mid-1","data":{"applied":true}}"#)])
        try await port(s).complete("s1", endedAt: "2026-12-07T19:10:00.000Z")
        let env = body(s.requests[0])["p_envelope"] as? [String: Any]
        #expect(env?["name"] as? String == "finish_session")
        #expect((env?["args"] as? [String: Any])?["precondition"] as? String == "ended_at_null")
    }

    @Test func unsupportedOrNoContractThrowsAndIsNeverWrittenDirect() async throws {
        for answer in [(404, #"{"code":"PGRST202","message":"Could not find the function"}"#), (404, ""),
                       (200, #"{"status":"unsupported","mutation_id":"mid-1","code":"unknown_mutation"}"#)] {
            // A second answer is on offer: a direct write would have taken it.
            let s = Script([answer, (200, "true")])
            await #expect(throws: OpenSessionError.self) { try await port(s).discard("s1", discardedAt: "2026-12-08T10:00:00.000Z") }
            #expect(s.requests.map { $0.url?.path } == ["/rest/v1/rpc/apply_mutation"])
        }
    }

    @Test func theSettingsToggleSendsTheDirectPatchWithTheSamePrecondition() async throws {
        let off = Script([(200, "false")])
        #expect(try await port(off, contract: false).discard("s1", discardedAt: "2026-12-08T10:00:00.000Z") == false)
        #expect(off.requests.map { $0.url?.path } == ["/rest/v1/rpc/apply_session_patch"])
        #expect(body(off.requests[0])["p_precondition"] as? String == "open")
    }

    @Test func aRefusedDiscardThrowsWithItsCode() async throws {
        let s = Script([(200, #"{"status":"rejected","mutation_id":"mid-1","code":"23514","message":"cannot discard a session that contains sets"}"#)])
        await #expect(throws: OpenSessionError("cannot discard a session that contains sets", code: "23514")) {
            try await port(s).discard("s1", discardedAt: "2026-12-08T10:00:00.000Z")
        }
    }

    @Test func noAnswerThrowsSoTheSweepWaitsForTheNextRun() async throws {
        let s = Script([(-1, "")])
        await #expect(throws: OpenSessionError.self) { try await port(s).listOpen() }
    }
}
