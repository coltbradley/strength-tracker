import Foundation
import Testing
@testable import StrengthReads

/// Every number here is made up.
@Suite("The reads of the Strength page")
struct PostgRESTStrengthPageReadsTests {
    static let window = TrendWindow(weeks: 13, since: "2026-09-14", today: "2026-12-08")

    @Test("the sets by movement are the server's counts")
    func patterns() async throws {
        let s = StubServer()
        s.route("v_weekly_pattern_sets", 200, #"[{"week_start":"2026-11-30","pattern":"push","working_sets":12}]"#)
        let got = try #require(await makeReads(s).patternSets(Self.window))
        #expect(got.value.weeks == [PatternWeek(weekStart: "2026-11-30", pattern: "push", workingSets: 12)])
        #expect(s.query("v_weekly_pattern_sets")["week_start"] == ["gte.2026-09-14"])
    }

    @Test("only live working sets with reps, and an unrated one stays unrated")
    func pacing() async throws {
        let s = StubServer()
        s.route("v_live_sets", 200, #"[{"id":"a","session_id":"s","exercise_id":"squat","prescription_id":"p","load_kg":"100","reps":5,"performed_at":"2026-12-01T18:00:00+00:00","rpe":null,"rest_seconds_actual":null}]"#)
        s.route("prescriptions", 200, #"[{"id":"p","rest_seconds":180,"superset_group":null}]"#)
        s.route("v_strength_session_load", 200, #"[{"source_id":"s","local_date":"2026-12-01","duration_min":"61.5","duration_over_4h":false}]"#)
        s.route("exercises", 200, #"[{"id":"squat","name":"Back Squat"}]"#)
        let got = try #require(await makeReads(s).pacing(Self.window)).value, set = try #require(got.sets.first)
        #expect(set.loadKg == 100 && set.rpe == nil && set.restSeconds == nil)
        #expect(got.planned == [PlannedRest(id: "p", restSeconds: 180)] && got.lengths.map(\.minutes) == [61.5] && got.names.map(\.name) == ["Back Squat"])
        #expect(s.query("v_live_sets")["set_type"] == ["eq.working"] && s.query("v_live_sets")["reps"] == ["gt.0"])
        #expect(s.query("v_live_sets")["performed_at"] == ["gte.2026-09-13T00:00:00Z"])
        #expect(!s.tables.contains("sets"))
    }

    @Test("runs of a phase: confirmed, not running ones, one a day")
    func blocks() async throws {
        let s = StubServer()
        s.route("phase_transitions", 200, #"""
        [{"id":"t4","to_phase_id":"r","effective_on":"2026-12-07"},{"id":"t3","to_phase_id":"b","effective_on":"2026-11-02"},
         {"id":"t2","to_phase_id":"a","effective_on":"2026-11-02"},{"id":"t1","to_phase_id":"a","effective_on":"2026-10-05"}]
        """#)
        s.route("plan_phases", 200, #"[{"id":"a","name":"Base","modality":"strength"},{"id":"b","name":"Peak","modality":"both"},{"id":"r","name":"Hills","modality":"running"}]"#)
        let got = try #require(await makeReads(s).strengthBlocks()).value
        #expect(got.map(\.name) == ["Peak", "Base"] && got.map(\.nextOn) == [nil, "2026-11-02"])
        #expect(s.query("phase_transitions")["confirmed_at"] == ["not.is.null"] && s.query("phase_transitions")["kind"] == ["neq.extend"])
    }

    @Test("a block is the server's account, where a lift without data has no level")
    func report() async throws {
        let s = StubServer()
        s.route("block_review_evidence", 200, #"""
        {"window":{"from":"2026-10-05","to":"2026-11-01","days":28,"in_progress":false,"phase":{"name":"Base"}},
         "plan":{"weeks":[{"week_start":"2026-10-05","planned":4,"planned_done":3,"sessions":4}],"skipped":[],"disruptions":[]},
         "strength":{"lifts":[{"exercise_id":"squat","lift":"Back Squat","phase_primary":true,"exposures":4,"e1rm_start":{"median_kg":140.0,"n":2,"band_kg":3.5},"e1rm_end":"not_enough_data","benchmarks":[]},
          {"exercise_id":"plank","lift":"Plank","phase_primary":false,"exposures":0,"e1rm_start":"no_data","e1rm_end":"not_enough_data","benchmarks":[]}],"more_lifts":2}}
        """#)
        s.route("v_strength_session_load", 200, #"[{"source_id":"s1"}]"#)
        s.route("v_live_sets", 200, #"[{"session_id":"s1","exercise_id":"squat"},{"session_id":"s1","exercise_id":"squat"}]"#)
        s.route("v_session_best_e1rm", 200, #"[{"exercise_id":"squat","session_id":"s1","performed_at":"2026-10-06T18:10:00+00:00","best_e1rm_kg":"140"}]"#)
        s.route("v_bodyweight", 200, #"[{"measured_at":"2026-10-06T07:00:00+00:00","weight_kg":"78.2","origin":"manual"}]"#)
        let got = try #require(await makeReads(s, token: { subToken }).blockReport(.run(phaseId: "ph", startedOn: "2026-10-05"))).value, lifts = got.evidence.strength.lifts
        #expect(lifts[0].start?.medianKg == 140 && lifts[0].start?.n == 2 && lifts[0].end == nil && lifts[1].start == nil)
        #expect(got.sets == [LiftedSets(sessionId: "s1", exerciseId: "squat", sets: 2)] && got.weighIns.map(\.weightKg) == [78.2])
        #expect(s.query("block_review_evidence")["p_phase_id"] == ["ph"] && s.query("block_review_evidence")["p_from"] == ["2026-10-05"])
        #expect(s.query("v_strength_session_load")["local_date"] == ["gte.2026-10-05", "lte.2026-11-01"])
        #expect(s.query("v_session_best_e1rm")["performed_at"] == ["gte.2026-07-13T00:00:00Z", "lt.2026-11-03T00:00:00Z"])
    }

    @Test("an outcome is read as it was frozen")
    func changes() async throws {
        let s = StubServer()
        s.route("adaptation_proposals", 200, #"[{"id":"p","kind":"deload","modality":"strength","exercise_id":null,"starts_on":"2026-11-02","ends_on":"2026-11-08","change":{"volume_pct":-40},"check_back_on":"2026-11-15"}]"#)
        s.route("adaptation_outcomes", 200, #"""
        [{"proposal_id":"p","evaluated_on":"2026-11-15","outcome":{"version":1,"kind":"deload",
          "windows":{"before":{"from":"2026-10-05","to":"2026-11-01","days":28},"during":{"from":"2026-11-02","to":"2026-11-08","days":7},"after":{"from":"2026-11-09","to":"2026-11-15","days":7}},
          "measures":{"lifting_sessions":{"before":14,"during":3,"after":4},"e1rm":[{"exercise_id":"squat","before_best_kg":140,"after_best_kg":147.5,"band_kg":3.5,"vs_band":"above"}],
           "rpe_at_load":[{"exercise_id":"squat","not_evaluable":"no rated set at one load"}]},"not_evaluable":[]}}]
        """#)
        s.route("exercises", 200, #"[{"id":"squat","name":"Back Squat"}]"#)
        let got = try #require(await makeReads(s).strengthChanges()).value, measured = try #require(got.outcomes.first?.outcome)
        #expect(got.changes.first?.change.volumePct == -40 && measured.measures.e1rm?.first?.vsBand == "above" && measured.windows.before.days == 28)
        #expect(measured.measures.rpeAtLoad?.first?.loadKg == nil && got.names.map(\.name) == ["Back Squat"])
        #expect(s.query("adaptation_proposals")["confirmed_at"] == ["not.is.null"] && s.query("adaptation_proposals")["modality"] == ["neq.running"])
    }

    @Test("offline shows the last answer, said to be old")
    func offline() async throws {
        let s = StubServer()
        s.route("v_weekly_pattern_sets", 200, "[]")
        let reads = makeReads(s)
        #expect(await reads.patternSets(Self.window)?.stale == nil)
        s.offline = true
        #expect(await reads.patternSets(Self.window)?.stale == .offline)
    }
}
