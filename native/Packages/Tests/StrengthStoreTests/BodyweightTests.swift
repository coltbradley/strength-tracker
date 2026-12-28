import Foundation
import Testing
import CoreBridge
@testable import StrengthStore

// Bodyweight (ST-154): BodyweightRow.tsx and data.ts are the reference.

private let owner = "00000000-0000-4000-8000-0000000000a1"
private let t0 = ISOTime.date("2026-12-08T07:30:00.000Z")!

@Suite struct BodyweightTests {
    @Test func aWeighInIsQueuedAsLogBodyweightWithAClientId() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let p = try Bodyweight.record(log, weightKg: 81.4, measuredAt: t0, id: "bw1")
        #expect(p == BodyweightPoint(measuredAt: "2026-12-08T07:30:00.000Z", weightKg: 81.4, source: .log, sourceId: "bw1",
                                     pending: true))
        let m = try log.all()[0]
        #expect(m.name == .logBodyweight && m.entityId == "bw1" && m.sessionId == nil)
        let env = try #require(MutationEnvelopes.envelope(for: m, replacementSetId: nil, client: [:]))
        #expect(env["name"] as? String == "log_bodyweight")
        #expect(env["version"] as? Int == 1)
        // Exactly the keys the server's check_keys allows.
        let args = env["args"] as! [String: Any]
        #expect(Set(args.keys) == ["id", "measured_at", "weight_kg"])
        #expect(args["weight_kg"] as? Double == 81.4)
    }

    @Test func aTypedValueRoundTripsAndLbConvertsOnceToTwoDecimals() {
        #expect(Bodyweight.storedKg(typed: 81.4, unit: .kg) == 81.4)
        #expect(Bodyweight.storedKg(typed: 80.25, unit: .kg) == 80.25)
        // 180 lb is 81.6466... kg: stored to numeric(5,2), as toStoredKg does.
        #expect(Bodyweight.storedKg(typed: 180, unit: .lb) == 81.65)
        #expect(formatLoad(81.65, .lb) == "180")
    }

    @Test func outOfRangeIsRefusedBeforeItIsQueued() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        #expect(throws: SetWriteRefused.self) { try Bodyweight.record(log, weightKg: 700) }
        #expect(throws: SetWriteRefused.self) { try Bodyweight.record(log, weightKg: 0.5) }
        #expect(try log.all().isEmpty)
    }

    @Test func anEditOrRemovalOfAQueuedWeighInWaitsBehindIt() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try Bodyweight.record(log, weightKg: 700 / 10, measuredAt: t0, id: "bw1")
        try Bodyweight.edit(log, id: "bw1", weightKg: 71)
        try Bodyweight.remove(log, id: "bw1")
        let all = try log.all()
        #expect(all.map(\.name) == [.logBodyweight, .editBodyweight, .deleteBodyweight])
        #expect(all[1].dependencies == [all[0].mutationId])
        #expect(Set(all[2].dependencies) == [all[0].mutationId, all[1].mutationId])
        let edit = try #require(MutationEnvelopes.envelope(for: all[1], replacementSetId: nil, client: [:]))
        #expect(edit["name"] as? String == "edit_bodyweight")
        #expect(Set((edit["args"] as! [String: Any]).keys) == ["id", "weight_kg"])
        let del = try #require(MutationEnvelopes.envelope(for: all[2], replacementSetId: nil, client: [:]))
        #expect(del["name"] as? String == "delete_bodyweight")
        #expect(Set((del["args"] as! [String: Any]).keys) == ["id"])
    }

    @Test func anEditOfALandedWeighInWaitsOnNothing() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try Bodyweight.record(log, weightKg: 80, measuredAt: t0, id: "bw1")
        try log.markAcked(try log.all()[0].mutationId)
        try Bodyweight.edit(log, id: "bw1", weightKg: 79.5)
        #expect(try log.all().last!.dependencies.isEmpty)
    }

    @Test func theSeriesIsBothHomesWithThisPhonesQueueApplied() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let server = [
            BodyweightPoint(measuredAt: "2026-12-07T07:00:00.000Z", weightKg: 82, source: .log, sourceId: "old"),
            BodyweightPoint(measuredAt: "2026-12-06T17:00:00.000Z", weightKg: 81.5, source: .session, sourceId: "s1"),
            BodyweightPoint(measuredAt: "2026-12-05T07:00:00.000Z", weightKg: 900, source: .log, sourceId: "typo"),
        ]
        try Bodyweight.record(log, weightKg: 81.2, measuredAt: t0, id: "new")
        try Bodyweight.edit(log, id: "old", weightKg: 81.8)
        try Bodyweight.remove(log, id: "typo")
        let s = try Bodyweight.series(server: server, serverFresh: true, log: log)
        #expect(s.map(\.sourceId) == ["new", "old", "s1"])
        #expect(s[0].pending && s[1].pending && !s[2].pending)
        #expect(s[1].weightKg == 81.8)
    }

    @Test func aDeadWeighInIsNotShownAsTaken() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try Bodyweight.record(log, weightKg: 80, measuredAt: t0, id: "bw1")
        try log.markDead(try log.all()[0].mutationId, error: MutationError(message: "x", code: "MRREJ", status: 200))
        #expect(try Bodyweight.series(server: [], serverFresh: true, log: log).isEmpty)
    }

    @Test func aLandedWeighInShowsUntilAFreshReadCarriesIt() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try Bodyweight.record(log, weightKg: 80, measuredAt: t0, id: "bw1")
        try log.markAcked(try log.all()[0].mutationId)
        #expect(try Bodyweight.series(server: [], serverFresh: false, log: log).map(\.sourceId) == ["bw1"])
        // A fresh read without it is the truth (removed on another device).
        #expect(try Bodyweight.series(server: [], serverFresh: true, log: log).isEmpty)
    }

    @Test func agoIsByCalendarDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Denver")!
        let now = ISOTime.date("2026-12-08T15:00:00.000Z")! // 08:00 local
        #expect(Bodyweight.agoLabel(measuredAt: "2026-12-08T14:00:00.000Z", now: now, calendar: cal) == "today")
        // 07:00 local yesterday is yesterday, not "23 hours ago".
        #expect(Bodyweight.agoLabel(measuredAt: "2026-12-07T14:00:00.000Z", now: now, calendar: cal) == "yesterday")
        #expect(Bodyweight.agoLabel(measuredAt: "2026-12-05T14:00:00.000Z", now: now, calendar: cal) == "3 days ago")
        #expect(Bodyweight.agoLabel(measuredAt: "2026-11-29T14:00:00.000Z", now: now, calendar: cal) == "last week")
        #expect(Bodyweight.agoLabel(measuredAt: "2026-11-10T14:00:00.000Z", now: now, calendar: cal) == "4 weeks ago")
    }

    @Test func aViewRowDecodesNumericStrings() throws {
        let data = Data(#"[{"measured_at":"2026-12-08T07:30:00+00:00","weight_kg":"81.40","source":"session","source_id":"s1","user_id":"u"}]"#.utf8)
        let p = try JSONDecoder().decode([BodyweightPoint].self, from: data)
        #expect(p[0].weightKg == 81.4 && p[0].source == .session && p[0].sourceId == "s1")
    }

    @Test func aSessionWeighInRidesOnItsFinish() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try SessionWrites.startSession(log, SessionInsert(id: "s1", plannedWorkoutId: nil, startedAt: "2026-12-08T07:00:00.000Z"))
        try SessionWrites.finish(log, sessionId: "s1", endedAt: t0, sessionRpe: nil, bodyweightKg: 81.65)
        let finish = try log.all().last!
        let env = try #require(MutationEnvelopes.envelope(for: finish, replacementSetId: nil, client: [:]))
        #expect(env["name"] as? String == "finish_session")
        let patch = (env["args"] as! [String: Any])["patch"] as! [String: Any]
        #expect(patch["bodyweight_kg"] as? Double == 81.65)
        #expect(patch["session_rpe"] == nil)
        #expect(patch["notes"] == nil)
    }

    @Test func aSessionNoteRidesOnItsFinish() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try SessionWrites.startSession(log, SessionInsert(id: "s1", plannedWorkoutId: nil, startedAt: "2026-12-08T07:00:00.000Z"))
        try SessionWrites.finish(log, sessionId: "s1", endedAt: t0, sessionRpe: 7, note: "  Bar speed good \n")
        let env = try #require(MutationEnvelopes.envelope(for: try log.all().last!, replacementSetId: nil, client: [:]))
        #expect(env["name"] as? String == "finish_session")
        let patch = (env["args"] as! [String: Any])["patch"] as! [String: Any]
        #expect(patch["notes"] as? String == "Bar speed good")
    }
}
