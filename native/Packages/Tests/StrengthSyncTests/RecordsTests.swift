import CoreBridge
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import StrengthPresentation
import StrengthStore
@testable import StrengthSync

// History paging, records and goals (ST-155). pwa/src/lib/record.ts and data.ts are the reference.

private let config = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")

private func reads(_ s: Script) throws -> SupabaseReads {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("records-\(UUID().uuidString)")
    return SupabaseReads(config: config, cache: try ReadCache(directory: dir, ownerId: "o"), token: { "t" },
                         load: { try await s.load($0) }, wait: { _ in })
}

private func query(_ r: URLRequest) -> [String: String] {
    let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!.queryItems ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
}

private func session(_ id: String, _ at: String) -> SessionSummary {
    SessionSummary(id: id, plannedWorkoutId: nil, startedAt: at, endedAt: at, sessionRpe: nil)
}

private func page(_ prefix: String, _ n: Int) -> [SessionSummary] {
    (0..<n).map { session("\(prefix)\($0)", "2026-01-01T00:00:00+00:00") }
}

private func setRow(_ id: String, _ ex: String, _ s: String, _ at: String) -> SetRow {
    SetRow(id: id, sessionId: s, exerciseId: ex, prescriptionId: nil, setIndex: 0, setType: .working, loadKg: 100, reps: 5,
           performedAt: at, restSecondsActual: nil, loadEntry: "total", enteredLoad: 100, enteredUnit: "kg", rpe: nil,
           durationSeconds: nil)
}

@Suite struct SessionHistoryTests {
    @Test func pagesUntilAShortOne() {
        var h = SessionHistory()
        h.refresh(page("a", 60))
        #expect(!h.complete)
        h.append(page("b", 60), after: h.cursor!)
        #expect(!h.complete)
        h.append(page("c", 3), after: h.cursor!)
        #expect(h.complete)
        #expect(h.sessions.count == 123)
    }

    @Test func aRefreshKeepsOlderPagesOnlyWhileTheyStillMeetIt() {
        var h = SessionHistory()
        let first = page("a", 60)
        h.refresh(first)
        h.append(page("b", 3), after: h.cursor!)
        h.refresh(first)
        #expect(h.sessions.count == 63 && h.complete)
        // A new workout pushes the old last row off the page: nothing may fall between.
        h.refresh([session("new", "2026-02-01T00:00:00+00:00")] + first.dropLast())
        #expect(h.sessions.count == 60 && !h.complete)
        #expect(h.cursor?.id == "a58")
    }

    @Test func aPageReadForAnOldEdgeIsDropped() {
        var h = SessionHistory()
        h.refresh(page("a", 60))
        h.append(page("b", 60), after: session("gone", "2025-01-01T00:00:00+00:00"))
        #expect(h.sessions.count == 60)
    }

    @Test func theNextPageIsCutOnStartAndId() async throws {
        let s = Script([(200, "[]")])
        _ = await try reads(s).sessions(before: session("id-9", "2026-01-02T03:04:05.123456+00:00"))
        let r = try #require(s.requests.last), q = query(r)
        #expect(q["or"] == "(started_at.lt.\"2026-01-02T03:04:05.123456+00:00\",and(started_at.eq.\"2026-01-02T03:04:05.123456+00:00\",id.lt.id-9))")
        #expect(q["order"] == "started_at.desc,id.desc")
        #expect(q["discarded_at"] == "is.null")
        // A bare + in a query is a space to the server.
        #expect(!r.url!.absoluteString.contains("+"))
    }

    @Test func aDaysOwnSessionsAreAskedForByTheDay() async throws {
        let row = #"[{"id":"s1","planned_workout_id":"day","started_at":"2025-03-02T08:00:00+00:00","ended_at":"2025-03-02T09:00:00+00:00","session_rpe":null,"notes":null}]"#
        let s = Script([(200, row)])
        let got = await try reads(s).sessions(plannedWorkoutId: "day")
        #expect(SessionHistory.finished("day", in: got?.value ?? [])?.id == "s1")
        let q = query(try #require(s.requests.last))
        #expect(q["planned_workout_id"] == "eq.day" && q["discarded_at"] == "is.null" && q["order"] == "started_at.desc,id.desc")
        #expect(await try reads(Script([(-1, "")])).sessions(plannedWorkoutId: "day") == nil, "no answer is not none")
    }

    @Test func mergesUnsentSessionsAndDropsDiscardedOnes() throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try SessionWrites.startSession(log, SessionInsert(id: "mine", plannedWorkoutId: nil, startedAt: "2026-03-02T10:00:00.000Z"))
        try log.append([NewMutation(name: .patchSession, payload: SessionPatch(sessionId: "gone", discardedAt: "2026-03-02T10:00:00.000Z"),
                                    sessionId: "gone", entityId: "gone")])
        let server = [session("gone", "2026-03-03T10:00:00+00:00"), session("old", "2026-03-01T10:00:00+00:00")]
        #expect(SessionHistory.merged(server, log: try log.all(), readAt: Date()).map(\.id) == ["mine", "old"])
    }

    /// Finished and sent, then offline: the saved list predates the session.
    @Test func aSessionSentAfterTheSavedListWasReadStaysInHistory() throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try SessionWrites.startSession(log, SessionInsert(id: "mine", plannedWorkoutId: nil, startedAt: "2026-03-02T10:00:00.000Z"))
        let acked = Date()
        for m in try log.all() { try log.markAcked(m.mutationId, now: acked) }
        let server = [session("old", "2026-03-01T10:00:00+00:00")]
        func ids(_ readAt: Date?) throws -> [String] { SessionHistory.merged(server, log: try log.all(), readAt: readAt).map(\.id) }
        #expect(try ids(acked.addingTimeInterval(-3600)) == ["mine", "old"])
        #expect(try ids(nil) == ["mine", "old"])
        // A later read that lacks it is right: it was discarded somewhere else.
        #expect(try ids(acked.addingTimeInterval(3600)) == ["old"])
    }

    @Test func aDayIsFinishedHereUntilTheServerCanSaySo() throws {
        func log(_ id: String) throws -> MutationLog {
            let log = try MutationLog.inMemory(ownerId: "o")
            try SessionWrites.startSession(log, SessionInsert(id: id, plannedWorkoutId: "day", startedAt: "2026-03-02T10:00:00.000Z"))
            return log
        }
        let end = ISOTime.date("2026-03-02T10:52:30.000Z")!
        let mine = try log("mine")
        #expect(SessionHistory.finishedDays(try mine.all(), readAt: nil).isEmpty, "an open session is not finished")
        try SessionWrites.finish(mine, sessionId: "mine", endedAt: end, sessionRpe: nil)
        #expect(SessionHistory.finishedDays(try mine.all(), readAt: end.addingTimeInterval(3600)) == ["day"], "not sent: only this phone knows")
        for m in try mine.all() { try mine.markAcked(m.mutationId, now: end) }
        #expect(SessionHistory.finishedDays(try mine.all(), readAt: end.addingTimeInterval(-60)) == ["day"])
        #expect(SessionHistory.finishedDays(try mine.all(), readAt: end.addingTimeInterval(3600)).isEmpty, "a later read answers for itself")

        let refused = try log("refused")
        try SessionWrites.finish(refused, sessionId: "refused", endedAt: end, sessionRpe: nil)
        let patch = try refused.all().first { $0.name == .patchSession }!
        try refused.markDead(patch.mutationId, error: MutationError(message: "no", code: "42501", status: 403))
        #expect(SessionHistory.finishedDays(try refused.all(), readAt: nil).isEmpty)

        let gone = try log("gone")
        try SessionWrites.finish(gone, sessionId: "gone", endedAt: end, sessionRpe: nil)
        try SessionWrites.discard(gone, sessionId: "gone")
        #expect(SessionHistory.finishedDays(try gone.all(), readAt: nil).isEmpty)
    }

    @Test func aDoneDayOpensItsNewestFinishedSession() {
        func one(_ id: String, _ start: String, _ end: String?) -> SessionSummary {
            SessionSummary(id: id, plannedWorkoutId: "day", startedAt: start, endedAt: end, sessionRpe: nil)
        }
        let first = one("first", "2026-03-02T08:00:00+00:00", "2026-03-02T08:52:30+00:00")
        let again = one("again", "2026-03-02T10:00:00.000Z", "2026-03-02T10:20:00.000Z")
        let open = one("open", "2026-03-02T12:00:00.000Z", nil)
        #expect(SessionHistory.finished("day", in: [first, open, again])?.id == "again")
        #expect(SessionHistory.finished("other", in: [first]) == nil)
        #expect(first.minutes == 52 && open.minutes == nil)
    }

    @Test func noFreshAnswerIsNotAnEmptyPage() async throws {
        #expect(await try reads(Script([(-1, "")])).sessions(before: session("x", "2026-01-01T00:00:00+00:00")) == nil)
        #expect(await try reads(Script([(500, "{}")])).skips(sessionId: "x") == nil)
    }
}

@Suite struct RecordIndexTests {
    let now = ISOTime.date("2026-12-08T12:00:00Z")!
    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    func index() -> [RecordIndexEntry] {
        Records.buildIndex(sets: [
            RecordSetRow(id: "s1", exerciseId: "squat", sessionId: "A", performedAt: "2026-12-07T10:00:00+00:00"),
            RecordSetRow(id: "s2", exerciseId: "squat", sessionId: "A", performedAt: "2026-12-07T10:05:00+00:00"),
            RecordSetRow(id: "s3", exerciseId: "squat", sessionId: "B", performedAt: "2026-06-01T10:00:00+00:00"),
            RecordSetRow(id: "b1", exerciseId: "bench", sessionId: "A", performedAt: "2026-12-07T11:00:00+00:00"),
            RecordSetRow(id: "b2", exerciseId: "bench", sessionId: "C", performedAt: "2026-12-01T11:00:00+00:00"),
        ], e1rms: [
            SessionE1rm(exerciseId: "squat", sessionId: "B", performedAt: "2026-06-01T10:00:00+00:00", bestE1rmKg: 150),
            SessionE1rm(exerciseId: "squat", sessionId: "A", performedAt: "2026-12-07T10:00:00+00:00", bestE1rmKg: 140),
        ])
    }

    func lists(_ i: [RecordIndexEntry], goals: [GoalProgress] = [], search: String = "") -> (pinned: [RecordRow], recent: [RecordRow]) {
        Records.lists(i, goals: goals, names: ["squat": "Back Squat", "bench": "Bench Press"], search: search, now: now, calendar: utc)
    }

    @Test func sameDayTiesGoToTheLiftTrainedMoreOften() {
        // Bench has two sessions in 90 days, squat one: both were trained on the 7th.
        #expect(lists(index()).recent.map(\.exerciseId) == ["bench", "squat"])
        #expect(lists(index()).recent.last?.recentSessions == 1)
        // The newest session's e1RM, not the best one.
        #expect(lists(index()).recent.last?.e1rmKg == 140)
    }

    @Test func aGoalPinsALiftAndShowsItOnce() {
        let goals = [GoalProgress(goalId: "g", exerciseId: "squat", targetE1rmKg: 160),
                     GoalProgress(goalId: "h", exerciseId: "dead", exerciseName: "Deadlift", targetE1rmKg: 200)]
        let l = lists(index(), goals: goals)
        #expect(l.pinned.map(\.name) == ["Back Squat", "Deadlift"])
        #expect(l.recent.map(\.exerciseId) == ["bench"])
        #expect(l.pinned.last?.lastAt == "")
    }

    @Test func searchNeedsEveryWordInAnyOrder() {
        #expect(lists(index(), search: "press BÉN").recent.map(\.exerciseId) == ["bench"])
        #expect(lists(index(), search: "press squat").recent.isEmpty)
    }

    @Test func thisPhonesLogIsLaidOver() throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try log.append([NewMutation(name: .voidSet, payload: SetVoidInsert(setId: "b1"), sessionId: "A", entityId: "b1"),
                        NewMutation(name: .patchSession, payload: SessionPatch(sessionId: "B", discardedAt: "2026-12-08T00:00:00.000Z"),
                                    sessionId: "B", entityId: "B")])
        try SessionWrites.logSet(log, setRow("new", "row", "D", "2026-12-08T09:00:00.000Z"))
        let out = Dictionary(uniqueKeysWithValues: Records.overlay(index(), log: try log.all(), readAt: now).map { ($0.exerciseId, $0) })
        #expect(out["bench"]?.sessions.map(\.id) == ["C"])
        #expect(out["squat"]?.sessions.map(\.id) == ["A"])
        #expect(out["squat"]?.e1rms.map(\.sessionId) == ["A"])
        #expect(out["row"]?.onPhone == true)
        // An unsent set never gets an e1RM worked out here.
        #expect(out["row"]?.e1rmKg == nil)
    }

    @Test func aSetSentAfterTheIndexWasReadStillMovesItsLift() throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try SessionWrites.logSet(log, setRow("new", "row", "D", "2026-12-08T09:00:00.000Z"))
        for m in try log.all() { try log.markAcked(m.mutationId, now: now) }
        func row(_ readAt: Date) throws -> RecordIndexEntry? {
            Records.overlay(index(), log: try log.all(), readAt: readAt).first { $0.exerciseId == "row" }
        }
        #expect(try row(now.addingTimeInterval(-3600))?.sessions.map(\.id) == ["D"])
        #expect(try row(now.addingTimeInterval(-3600))?.onPhone == false)
        #expect(try row(now.addingTimeInterval(3600)) == nil)
    }

    @Test func theScanKeepsRowsTiedAtAPageEdge() async throws {
        let all = [("a", "3"), ("b", "2"), ("c", "2"), ("d", "1")]
        let r = try await RecordService.scan(page: 2, at: { $0.1 }, key: { $0.0 }) { cursor, strict in
            Array(all.filter { row in cursor.map { strict ? row.1 < $0 : row.1 <= $0 } ?? true }.prefix(2))
        }
        // b and c fill a page at one instant, so the scan steps past it and says so.
        #expect(r.rows.map(\.0) == ["a", "b", "c", "d"])
        #expect(r.truncated)
        let capped = try await RecordService.scan(page: 1, maxPages: 2, at: { $0.1 }, key: { $0.0 }) { _, _ in [("x", "9")] }
        #expect(capped.truncated)
    }

    @Test func aRecordIsTheMostRepsAtEachLoadAndTheFirstTimeItWasDone() {
        func p(_ kg: Double, _ n: Double, _ at: String, kind: String = "rep_capacity") -> RepRecord {
            RepRecord(kind: kind, loadKg: kg, measure: "reps", sessionId: at, performedAt: at, bestValue: n)
        }
        let best = Records.best([p(100, 5, "3"), p(100, 6, "2"), p(100, 6, "1"), p(120, 3, "1")])
        #expect(best.map(\.loadKg) == [120, 100])
        #expect(best.last?.performedAt == "1" && best.last?.bestValue == 6)
    }

    @Test func aLiftWithNoNameYetIsNeverItsId() {
        let goals = [GoalProgress(goalId: "h", exerciseId: "dead", targetE1rmKg: 200)]
        let l = Records.lists(index(), goals: goals, names: [:], search: "", now: now, calendar: utc)
        #expect((l.pinned + l.recent).map(\.name) == ["Exercise", "Exercise", "Exercise"])
    }

    @Test func aSessionIsItsLiftsAndAllTheirSets() {
        let c = Records.contents(index())
        #expect(c["A"]?.lifts == ["squat", "bench"] && c["A"]?.sets == 3)
        #expect(c["C"]?.lifts == ["bench"] && c["gone"] == nil)
    }

    @Test func aLiftsSetsHaveThisPhonesLogOverThem() throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try log.append([NewMutation(name: .voidSet, payload: SetVoidInsert(setId: "s1"), sessionId: "A", entityId: "s1")])
        try SessionWrites.logSet(log, setRow("new", "squat", "D", "2026-12-08T09:00:00.000Z"))
        try SessionWrites.logSet(log, setRow("other", "bench", "D", "2026-12-08T09:05:00.000Z"))
        let rows = [setRow("s1", "squat", "A", "2026-12-07T10:00:00+00:00"), setRow("s2", "squat", "A", "2026-12-07T10:05:00+00:00")]
        let sets = Records.overlaySets(rows, exerciseId: "squat", log: try log.all(), readAt: now)
        #expect(sets.map(\.id) == ["s2", "new"])
    }

    @Test func aLiftSavedBeforeThereWerePointsStillOpens() throws {
        let old = #"{"recentE1rms":[],"reps":[],"truncated":false}"#
        #expect(try JSONDecoder().decode(LiftRecords.self, from: Data(old.utf8)).points.isEmpty)
    }

    @Test func weeksAreCountedByTheServer() async throws {
        let s = Script([(200, #"[{"week_start":"2026-12-07","working_sets":9}]"#)])
        let weeks = await RecordService(reads: try reads(s), ownerId: "o").liftWeeks(exerciseId: "squat", from: "2026-10-12")
        #expect(weeks?.value == ["2026-12-07": 9])
        #expect(s.requests[0].url!.path.hasSuffix("v_weekly_volume") && query(s.requests[0])["week_start"] == "gte.2026-10-12")
    }

    @Test func whatWasPlannedIsTheDaysOwnRow() async throws {
        let row = #"{"prescription_id":"p","exercise_id":"squat","reps_min":3,"reps_max":5,"prescribed_load_kg":112.5,"prescribed_load_entry":null,"prescribed_entered_load":null,"prescribed_entered_unit":null,"actual_load_entry":"per_side"}"#
        let s = Script([(200, "[\(row),\(row)]"), (200, #"[{"id":"p","sets":3,"tracking":"reps"}]"#)])
        let planned = try #require(await try reads(s).planned(sessionId: "A")?.value)
        #expect(planned.count == 1 && planned[0].sets == 3 && planned[0].load?.kg == 112.5)
        // The plan does not say whether its number is one hand's; the log does.
        #expect(planned[0].isLoadUnclear)
        #expect(query(s.requests[0])["session_id"] == "eq.A" && query(s.requests[1])["id"] == "in.(p)")
    }
}

/// What a best is read against: all of a lift's past, or nothing.
@Suite struct LiftHistoryTests {
    private func rows(_ n: Int) -> String {
        "[" + (0..<n).map { i in
            #"{"id":"s\#(i)","session_id":"A","exercise_id":"squat","set_index":\#(i),"set_type":"working","load_kg":100,"reps":5,"performed_at":"2026-12-07T10:00:00+00:00","load_entry":"total","entered_load":null,"rpe":null}"#
        }.joined(separator: ",") + "]"
    }
    private func source(_ answers: [(Int, String)], byView: [String: (Int, String)] = [:]) throws -> RecordService {
        let script = Script(answers)
        script.byView = byView
        return RecordService(reads: try reads(script), ownerId: "o")
    }

    @Test func oneReadIsAllOfAShortLogWithThisPhonesOverIt() async throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try SessionWrites.logSet(log, setRow("new", "squat", "D", "2026-12-08T09:00:00.000Z"))
        let h = try #require(await try source([(200, rows(2))]).history(of: "squat", besides: "D", log: try log.all()))
        #expect(h.sets.map(\.id) == ["s0", "s1", "new"] && h.older.isEmpty)
        #expect(h.sets[0].set.kg == 100 && h.sets[0].set.entry == "total")
    }

    @Test func aLongLogAddsTheRecordsItsSetsDoNotHold() async throws {
        func point(_ kg: Int, _ reps: Int, _ session: String) -> String {
            #"{"kind":"rep_capacity","load_kg":\#(kg),"measure":"reps","session_id":"\#(session)","performed_at":"2026-01-01T00:00:00+00:00","best_value":\#(reps)}"#
        }
        let points = "[\(point(120, 3, "old")),\(point(100, 5, "A")),\(point(130, 1, "now"))]"
        let h = try #require(await try source([(200, rows(400))], byView: [
            "v_session_best_e1rm": (200, "[]"), "v_strength_benchmark_points": (200, points),
        ]).history(of: "squat", besides: "now", log: []))
        #expect(h.sets.count == 400 && h.older == [.init(kg: 120, reps: 3)])
    }

    @Test func halfAPastIsNone() async throws {
        #expect(await try source([(-1, "")]).history(of: "squat", besides: "D", log: []) == nil)
        #expect(await try source([(200, rows(400)), (-1, "")]).history(of: "squat", besides: "D", log: []) == nil)
        // A saved copy may lack what another device has logged since.
        let s = try source([(200, rows(1)), (-1, "")])
        #expect(await s.history(of: "squat", besides: "D", log: []) != nil)
        #expect(await s.history(of: "squat", besides: "D", log: []) == nil)
    }

    /// The first look at a page: what was saved, without a request.
    @Test func aSavedCopyAsksNothing() async throws {
        let script = Script([(200, rows(1))]), s = RecordService(reads: try reads(script), ownerId: "o")
        #expect(await SavedCopy.of { await s.liftSets(exerciseId: "squat") } == nil)
        #expect(script.requests.isEmpty)
        #expect(await s.liftSets(exerciseId: "squat") != nil)
        let saved = await SavedCopy.of { await s.liftSets(exerciseId: "squat") }
        #expect(saved?.value.rows.count == 1 && saved?.stale == nil && script.requests.count == 1)
    }

    // Three reads made together: one that fails still means there is no answer.
    @Test func aLiftsRecordsAreWholeOrNotThere() async throws {
        let e1rm = #"[{"exercise_id":"squat","session_id":"A","performed_at":"2026-12-07T10:00:00+00:00","best_e1rm_kg":140}]"#
        let point = #"[{"kind":"rep_capacity","load_kg":120,"measure":"reps","session_id":"A","performed_at":"2026-12-07T10:00:00+00:00","best_value":5}]"#
        let whole = try await source([], byView: ["v_session_best_e1rm": (200, e1rm), "v_strength_benchmark_points": (200, point)]).lift(exerciseId: "squat")
        #expect(whole?.stale == nil && whole?.value.bestE1rm?.bestE1rmKg == 140 && whole?.value.recentE1rms.count == 1 && whole?.value.reps.count == 1)
        #expect(try await source([], byView: ["v_session_best_e1rm": (200, e1rm), "v_strength_benchmark_points": (-1, "")]).lift(exerciseId: "squat") == nil)
    }

    // What a finished lift is read against may be a saved copy, and then says so.
    @Test func aPastSaysWhatItMayLack() async throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try SessionWrites.logSet(log, setRow("new", "squat", "D", "2026-12-08T09:00:00.000Z"))
        let s = try source([(200, rows(1)), (-1, ""), (200, rows(400))])
        func past() async throws -> LiftPast {
            LiftPast(try #require(await s.liftSets(exerciseId: "squat")), exerciseId: "squat", log: try log.all())
        }
        let fresh = try await past()
        #expect(fresh.sets.map(\.id) == ["s0", "new"] && !fresh.isPartial && !fresh.isCutOff)
        #expect(try await past().isPartial)
        #expect(try await past().isCutOff)
    }
}

@Suite struct SameWorkoutTests {
    private func day(_ id: String, _ label: String?, program: String = "p") throws -> PlannedWorkout {
        let o: [String: Any] = ["id": id, "program_id": program, "label": label ?? NSNull()]
        return try JSONDecoder().decode(PlannedWorkout.self, from: JSONSerialization.data(withJSONObject: o))
    }
    private func done(_ id: String, _ day: String?) -> SessionSummary {
        SessionSummary(id: id, plannedWorkoutId: day, startedAt: "2026-12-01T09:00:00Z", endedAt: nil, sessionRpe: nil)
    }

    @Test func aWeekEarlierIsTheSameWorkoutAndAnotherProgramsIsNot() throws {
        let days = [try day("now", "Lower A"), try day("week", " lower a"), try day("b", "Lower B"), try day("old", "Lower A", program: "q")]
        let sessions = [done("1", "now"), done("2", "week"), done("3", "b"), done("4", "old"), done("5", nil)]
        #expect(SessionHistory.sameWorkout(as: "now", in: sessions, days: days) == ["1", "2"])
        // With no answer about the days, only the very same one.
        #expect(SessionHistory.sameWorkout(as: "now", in: sessions, days: []) == ["1"])
    }

    @Test func aDayWithNoNameIsLikeNoOther() throws {
        let days = [try day("now", nil), try day("week", nil), try day("b", " ")]
        #expect(SessionHistory.sameWorkout(as: "now", in: [done("2", "week"), done("3", "b")], days: days).isEmpty)
    }
}

@Suite struct GoalTests {
    @Test func targetsStepInTheUnitTheLifterReads() {
        #expect(Records.stepGoalKg(140, up: true, unit: .kg) == 142.5)
        #expect(Records.stepGoalKg(2.5, up: false, unit: .kg) == 2.5)
        #expect(Records.stepGoalKg(142.88, up: true, unit: .lb) == 145.15) // 315 lb -> 320 lb
        #expect(Records.defaultGoalKg(e1rmKg: 100, unit: .kg) == 105)
        #expect(Records.defaultGoalKg(e1rmKg: 10, unit: .kg) == 12.5)
        #expect(Records.optimisticPct(recentBestKg: 100, targetKg: 105) == 95.2)
        #expect(Records.optimisticPct(recentBestKg: nil, targetKg: 105) == nil)
    }

    private func body(_ s: Script) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: try #require(s.requests.last?.httpBody)) as! [String: Any]
    }

    @Test func movingATargetNeverTouchesTheCoachsDate() async throws {
        let s = Script([(201, "")])
        try await RecordService(reads: try reads(s), ownerId: "o").setGoal(exerciseId: "squat", targetKg: 142.5)
        #expect(Set(try body(s).keys) == ["exercise_id", "target_e1rm_kg"])
        #expect(query(s.requests[0])["on_conflict"] == "user_id,exercise_id")
        #expect(s.requests[0].value(forHTTPHeaderField: "Prefer") == "resolution=merge-duplicates,return=minimal")
    }

    @Test func undoPutsTheExactRowBack() async throws {
        let s = Script([(201, ""), (201, "")])
        let service = RecordService(reads: try reads(s), ownerId: "o")
        try await service.restoreGoal(GoalProgress(goalId: "g1", exerciseId: "squat", targetE1rmKg: 160, targetDate: "2027-01-01"))
        #expect(try body(s)["id"] as? String == "g1")
        #expect(try body(s)["target_date"] as? String == "2027-01-01")
        try await service.restoreGoal(GoalProgress(goalId: nil, exerciseId: "squat", targetE1rmKg: 160))
        #expect(try body(s)["target_date"] is NSNull)
        #expect(try body(s)["id"] == nil)
    }

    @Test func unpinDeletesOneLiftsGoal() async throws {
        let s = Script([(204, "")])
        try await RecordService(reads: try reads(s), ownerId: "o").removeGoal(exerciseId: "squat")
        #expect(s.requests[0].httpMethod == "DELETE")
        #expect(query(s.requests[0]) == ["exercise_id": "eq.squat"])
    }

    @Test func offlineAndRefusedAreToldApart() async throws {
        await #expect(throws: GoalError.offline) {
            try await RecordService(reads: try reads(Script([(-1, "")])), ownerId: "o").setGoal(exerciseId: "x", targetKg: 1)
        }
        await #expect(throws: GoalError.failed("no")) {
            try await RecordService(reads: try reads(Script([(403, #"{"message":"no"}"#)])), ownerId: "o").removeGoal(exerciseId: "x")
        }
    }

    @Test func aGoalIsNotWrittenWithAnotherAccountsToken() async throws {
        let s = Script([(201, "")])
        let claims = Data(#"{"sub":"owner-b"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("records-\(UUID().uuidString)")
        let r = SupabaseReads(config: config, cache: try ReadCache(directory: dir, ownerId: "o"), token: { "e30.\(claims).x" },
                              load: { try await s.load($0) })
        await #expect(throws: GoalError.self) {
            try await RecordService(reads: r, ownerId: "owner-a").setGoal(exerciseId: "x", targetKg: 1)
        }
        #expect(s.requests.isEmpty)
    }
}

/// History.decimals.test.tsx: a load shows one decimal at most, except a quarter-kilo plate total (21.25 kg).
@Suite struct RecordDecimalsTests {
    @Test(arguments: [LoadUnit.kg, .lb], [102.06, 142.88, 61.24, 21.25, 117.333333, 58.97, 0, 100])
    func everyLoadOnTheRecordScreens(_ unit: LoadUnit, _ kg: Double) {
        let goal = GoalProgress(goalId: "g", exerciseId: "x", targetE1rmKg: kg, recentBestE1rmKg: kg / 1.07, pctOfTarget: 93.5)
        let texts = [RecordText.e1rm(kg, unit), RecordText.goal(goal, unit)]
        for t in texts { #expect(t.firstMatch(of: #/\d\.(?!(25|75)\b)\d{2,}/#) == nil, "\(t)") }
    }

    @Test func words() {
        #expect(RecordText.load(102.06, .lb) == "225 lb")
        #expect(RecordText.e1rm(nil, .kg) == "—")
    }
}
