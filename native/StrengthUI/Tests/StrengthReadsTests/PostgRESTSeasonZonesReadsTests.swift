import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST season moves, conditions and running zones")
struct PostgRESTSeasonZonesReadsTests {
    func reads(_ server: StubServer, cache: ReadCacheStore = InMemoryReadCache()) -> PostgRESTAnalysisReads {
        makeReads(server, cache: cache, token: { subToken })
    }

    /// `evaluate_phase_gates` as Postgres answers it, with keys not read here.
    static func gates(_ id: String) -> String {
        #"{"phase_id":"\#(id)","found":true,"phase":"Base","kind":"base","modality":"running","in_phase":true,"started_on":"2026-10-05","evaluated_on":"2026-12-08","all":[{"gate":"sessions_done","status":"not_met","shown":"11 of 12 sessions","done":11,"of":12,"since":"2026-11-10"}],"any":[],"ready":false,"at_max":false,"proposal":"continue","gate_evidence":{"sessions_done":{"tag":"CONVENTION"}}}"#
    }

    func season(_ server: StubServer) {
        server.route("training_plans", 200, #"[{"id":"p1","objective":"O","starts_on":"2026-10-05","ends_on":"2027-03-28","confirmed_at":"2026-10-04T12:00:00+00:00","lead":"strength"}]"#)
        server.route("plan_phases", 200, #"[{"id":"ph1","position":0,"name":"Base","kind":"base","modality":"running","starts_on":"2026-10-05","ends_on":"2027-01-03","focus":null,"sessions_per_week":3,"block_lead":"endurance","exit_gates":{"all":[{"gate":"sessions_done","count":12,"window_weeks":4}],"any":[{"gate":"e1rm_gain","exercise_id":"Squat","min_gain_pct":7.5}]}}]"#)
        server.route("exercises", 200, #"[{"id":"Squat","name":"Barbell Squat"}]"#)
        server.route("phase_transitions", 200, """
        [{"id":"t2","kind":"advance","from_phase_id":"ph1","to_phase_id":"ph2","effective_on":"2026-12-14","revised_ends_on":null,"reason":"Ready.","proposed_by":"coach","created_at":"2026-12-07T19:00:00+00:00","confirmed_at":null,"snapshot":{"source":"coach_proposal","gates":\(Self.gates("ph1")),"guardrails":[]}},
         {"id":"t1","kind":"start","from_phase_id":null,"to_phase_id":"ph1","effective_on":"2026-10-05","revised_ends_on":null,"reason":null,"proposed_by":"athlete","created_at":"2026-10-05T07:00:00+00:00","confirmed_at":"2026-10-05T07:00:00+00:00","snapshot":{}},
         {"id":"t0","kind":"start","from_phase_id":null,"to_phase_id":"ph1","effective_on":"2026-10-05","revised_ends_on":null,"reason":null,"proposed_by":"athlete","created_at":"2026-10-05T07:00:00+00:00","confirmed_at":"2026-10-05T07:00:00+00:00","snapshot":{"gates":"an older shape"}}]
        """)
    }

    @Test("the season reads its moves, leaving dismissed ones out, and names only its conditions' lifts")
    func moves() async throws {
        let server = StubServer()
        season(server)
        let got = try #require(await reads(server).season())
        #expect(got.stale == nil)
        let phase = try #require(got.value.phases.first)
        #expect(phase.blockLead == "endurance" && phase.exitGates?.all == [GateDefinition(gate: "sessions_done", count: 12, windowWeeks: 4)])
        #expect(phase.exitGates?.any.first?.minGainPct == 7.5)
        #expect(got.value.exercises == [ExerciseName(id: "Squat", name: "Barbell Squat")])
        let t = try #require(got.value.transitions)
        #expect(t.map(\.id) == ["t2", "t1", "t0"] && t[0].confirmedAt == nil)
        #expect(t[0].snapshot?.gates?.all.first?.shown == "11 of 12 sessions")
        // An empty or unfamiliar snapshot has no evaluation, and does not cost the season.
        #expect(t[1].snapshot?.gates == nil && t[2].snapshot?.gates == nil)
        #expect(server.query("phase_transitions")["plan_id"] == ["eq.p1"])
        #expect(server.query("phase_transitions")["dismissed_at"] == ["is.null"])
        #expect(server.query("exercises")["id"] == [#"in.("Squat")"#])
        #expect(!server.tables.contains("evaluate_phase_gates"))
    }

    @Test("a season saved before the moves were read still opens offline")
    func oldCopy() async throws {
        let server = StubServer(), cache = InMemoryReadCache()
        try cache.put("mac:season", Data(#"{"plan":{"id":"p1","objective":"O","starts_on":"2026-10-05","ends_on":"2027-03-28"},"phases":[{"id":"ph1","position":0,"name":"Base","modality":"running","starts_on":"2026-10-05","ends_on":"2027-01-03"}],"state":[]}"#.utf8), at: Date(timeIntervalSince1970: 1))
        server.offline = true
        let got = try #require(await reads(server, cache: cache).season())
        #expect(got.stale == .offline && got.value.transitions == nil && got.value.phases.first?.exitGates == nil)
    }

    @Test("conditions are asked for the signed-in user, once per current phase")
    func phaseGates() async throws {
        let server = StubServer()
        server.route("v_phase_state", 200, #"[{"phase_id":"ph1"},{"phase_id":"ph1"}]"#)
        server.route("evaluate_phase_gates", 200, Self.gates("ph1"))
        let got = try #require(await reads(server).phaseGates())
        #expect(got.value == [PhaseGates(phaseId: "ph1", evaluatedOn: "2026-12-08", all: [GateResult(gate: "sessions_done", status: "not_met", shown: "11 of 12 sessions")], any: [], proposal: "continue")])
        #expect(server.query("evaluate_phase_gates") == ["p_user": ["user-1"], "p_phase_id": ["ph1"]])
        #expect(server.tables == ["v_phase_state", "evaluate_phase_gates"])
    }

    @Test("refused conditions leave the season alone; no current phase asks for none")
    func refusedGates() async throws {
        let server = StubServer()
        season(server)
        #expect(try #require(await reads(server).phaseGates()).value.isEmpty)
        server.route("v_phase_state", 500, #"{"message":"boom"}"#)
        #expect(await reads(server).phaseGates() == nil)
        server.route("v_phase_state", 200, "[]")
        server.route("evaluate_phase_gates", 500, #"{"message":"boom"}"#)
        #expect(await reads(server).season()?.stale == nil)
    }

    static let zones = #"{"power_source":null,"anchors":[],"hr":{"rule":"zones.aet_bands","tag":"CONVENTION","outcome":"ok","reason":"r","basis":"lthr_fractions","estimated":true,"lthr":168,"aet":null,"zones":[{"zone":1,"low":0,"high":143},{"zone":5,"low":168,"high":null}]},"speed":null,"power":null,"noise":{"hr_bpm":3,"cs_pct":2.5}}"#

    func zones(_ server: StubServer) {
        server.route("zone_set_zones", 200, Self.zones)
        server.route("threshold_opinions", 200, #"{"ours":{"value":168,"method":"race_effort","measured_on":"2026-11-01","in_use":true},"watch":{"value":174.000,"measured_on":"2026-12-07","zone_set_id":"w","in_use":false,"waiting":true},"agree":false}"#)
        server.route("zone_set_timeline", 200, #"[{"from":"2026-11-01","is_first":true,"hr":{"outcome":"ok","zones":[{"zone":1,"low":0,"high":143}]},"speed":null,"power":null,"changed":["z1"],"anchors":[{"zone_set_id":"z1","anchor":"lthr","method":"tt_30min","confidence":"high","value":168.000,"power_source":null,"in_use":true,"measured_on":"2026-11-01","zone_floor":null,"note":null,"proposed_by":"athlete","from":"2026-11-01"}]}]"#)
        server.route("v_zone_sets", 200, #"[{"zone_set_id":"z1","anchor":"lthr","method":"tt_30min","confidence":"high","value":168.000,"d_prime_m":null,"w_prime_j":null,"power_source":null,"in_use":true,"measured_on":"2026-11-01","age_days":37,"longest_gap_days":4,"stale":false,"stale_reason":null,"note":null,"proposed_by":"athlete","confirmed_at":"2026-11-01T18:00:00+00:00"}]"#)
        server.route("v_zone_set_proposals", 200, #"[{"zone_set_id":"z2","anchor":"critical_speed","method":"training_bests","confidence":"medium","value":"4.012","d_prime_m":190.5,"w_prime_j":null,"power_source":null,"measured_on":"2026-12-05","note":null,"proposed_by":"engine","proposed_at":"2026-12-06T04:10:00+00:00","current_value":null,"current_measured_on":null}]"#)
    }

    @Test("zones, thresholds and proposals come from three reads, and the zones are the signed-in user's")
    func runningZones() async throws {
        let server = StubServer()
        zones(server)
        let got = try #require(await reads(server).runningZones())
        #expect(got.value.zones.hr?.estimated == true && got.value.zones.hr?.zones?.last == ZoneBand(zone: 5, low: 168, high: nil))
        #expect(got.value.zones.speed == nil && got.value.zones.noise == ZoneNoise(hrBpm: 3, csPct: 2.5))
        #expect(got.value.anchors.first?.value == 168 && got.value.anchors.first?.longestGapDays == 4)
        #expect(got.value.proposals.first?.value == 4.012 && got.value.proposals.first?.currentValue == nil)
        #expect(server.query("zone_set_zones") == ["p_user": ["user-1"]] && server.query("zone_set_timeline") == ["p_user": ["user-1"]])
        #expect(got.value.opinions?.watch?.value == 174 && got.value.opinions?.ours?.inUse == true)
        #expect(got.value.timeline?.first?.isFirst == true && got.value.timeline?.first?.anchors.first?.value == 168)
        #expect(Set(server.tables) == ["zone_set_zones", "threshold_opinions", "zone_set_timeline", "v_zone_sets", "v_zone_set_proposals"])
        #expect(server.requests.allSatisfy { ($0.httpMethod ?? "GET") == "GET" })
    }

    @Test("one refused part serves the whole saved answer; offline does too")
    func saved() async throws {
        let server = StubServer(), cache = InMemoryReadCache()
        zones(server)
        let first = try #require(await reads(server, cache: cache).runningZones())
        server.route("v_zone_set_proposals", 500, #"{"message":"boom"}"#)
        let refused = try #require(await reads(server, cache: cache).runningZones())
        #expect(refused.stale == .refused("boom") && refused.value == first.value)
        server.offline = true
        #expect(await reads(server, cache: cache).runningZones()?.stale == .offline)
    }
}
