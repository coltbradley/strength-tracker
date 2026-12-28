import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let denver = TimeZone(identifier: "America/Denver")!

private func plan(confirmed: Bool = true, lead: String? = "strength") -> TrainingPlan {
    TrainingPlan(id: "tp", objective: "Get strong", startsOn: "2026-10-01", endsOn: "2027-03-31",
                 confirmedAt: confirmed ? "2026-09-30T12:00:00Z" : nil, lead: lead)
}

private func phase(_ id: String, _ modality: String = "strength", _ from: String = "2026-10-01", _ to: String = "2026-11-30",
                   lead: String? = nil, gates: ExitGates? = ExitGates(all: [GateDefinition(gate: "sessions_done", count: 12)])) -> PlanPhase {
    PlanPhase(id: id, position: 0, name: id.uppercased(), kind: nil, modality: modality, startsOn: from, endsOn: to,
              focus: nil, sessionsPerWeek: nil, blockLead: lead, exitGates: gates)
}

private func here(_ id: String, _ track: String = "strength", ends: String? = "2026-11-30") -> PhaseState {
    PhaseState(track: track, phaseId: id, phaseName: id.uppercased(), phaseStartedOn: "2026-10-01", currentEndsOn: ends, daysInPhase: 30)
}

private func move(_ id: String, _ kind: String = "advance", from: String? = "a", to: String = "b", on: String = "2026-11-01",
                  by: String = "coach", confirmed: String? = "2026-11-02T03:00:00+00:00", reason: String? = "Because.",
                  gates: PhaseGates? = nil, ends: String? = nil) -> PhaseTransition {
    PhaseTransition(id: id, kind: kind, fromPhaseId: from, toPhaseId: to, effectiveOn: on, revisedEndsOn: ends, reason: reason,
                    proposedBy: by, createdAt: "2026-10-31T18:00:00+00:00", confirmedAt: confirmed, snapshot: TransitionSnapshot(gates: gates))
}

private func build(_ s: SeasonSnapshot, _ gates: GateCheck = .loaded([]), unit: LoadUnit = .kg, today: String = "2026-11-10") throws -> SeasonDetail {
    try #require(SeasonDetail.build(s, gates: gates, today: today, unit: unit, timeZone: denver))
}

@Suite("Season detail")
struct SeasonDetailTests {
    @Test("no season has no detail")
    func noSeason() {
        #expect(SeasonDetail.build(SeasonSnapshot(plan: nil, phases: [], state: []), gates: .loaded([]), today: "2026-11-10", unit: .kg, timeZone: denver) == nil)
    }

    @Test("a phase that has started leads to its report, by the newest move into it")
    func block() throws {
        let d = try build(SeasonSnapshot(plan: plan(), phases: [phase("a"), phase("b"), phase("c"), phase("r", "running")], state: [], transitions: [
            move("1", "start", from: nil, to: "a", on: "2026-10-01"), move("2", "extend", to: "a", on: "2026-10-20"), move("3", to: "b", on: "2026-11-01"),
            move("4", "restart", to: "a", on: "2026-11-05"), move("5", to: "c", on: "2026-12-01"), move("6", to: "c", on: "2026-11-02", confirmed: nil), move("7", to: "r"),
        ]))
        #expect(d.phases.map { $0.block?.choice } == [.run(phaseId: "a", startedOn: "2026-11-05"), .run(phaseId: "b", startedOn: "2026-11-01"), nil, nil])
        #expect(d.phases[0].block?.name == "A")
    }

    @Test("a draft season says so; its phases are the draft's and no condition is claimed checked")
    func draft() throws {
        let d = try build(SeasonSnapshot(plan: plan(confirmed: false), phases: [phase("a")], state: []))
        #expect(d.draftNote == "This season is a draft. Nothing in it is in effect until you confirm it.")
        #expect(d.phases[0].status == "Part of the draft." && !d.phases[0].isCurrent)
        #expect(d.phases[0].conditions[0].rows.map(\.state) == [.notChecked])
        #expect(d.phases[0].conditionsNote.contains("once the season is confirmed"))
        #expect(d.moves.isEmpty && d.movesNote == "No move between phases has been confirmed yet.")
    }

    @Test("overlapping phases with different leads read as balanced and say so; the season's lead is inherited")
    func leads() throws {
        let d = try build(SeasonSnapshot(plan: plan(lead: "strength"), phases: [
            phase("a"), phase("r", "running", "2026-11-30", "2026-12-31", lead: "endurance"), phase("z", "running", "2027-01-01", "2027-03-31", lead: "endurance"),
        ], state: []))
        let (a, r, z) = (d.phases[0], d.phases[1], d.phases[2])
        // One shared day is enough to be one block.
        #expect(a.lead == "Balanced" && a.leadNote?.contains("overlaps R") == true)
        #expect(r.lead == "Balanced" && r.leadNote?.contains("overlaps A") == true)
        #expect(z.lead == "Running leads" && z.leadNote == nil)
        let alone = try build(SeasonSnapshot(plan: plan(), phases: [phase("a"), phase("r", "running")], state: []))
        #expect(alone.phases.map(\.lead) == ["Strength leads, as in the season", "Strength leads, as in the season"])
        let none = try build(SeasonSnapshot(plan: plan(lead: nil), phases: [phase("a"), phase("r", "running", lead: "endurance")], state: []))
        #expect(none.phases.map(\.lead) == ["No lead named", "Running leads"])
    }

    @Test("where the athlete stands comes from the server's state and confirmed moves, never from dates")
    func standing() throws {
        let s = SeasonSnapshot(plan: plan(), phases: [phase("a"), phase("b", "strength", "2026-12-01", "2027-01-31"), phase("c", "strength", "2027-02-01", "2027-03-31")],
                               state: [here("b", ends: "2027-02-07")],
                               transitions: [move("t2", "advance", from: "b", to: "c", on: "2027-02-08"), move("t1"), move("t0", "start", from: nil, to: "a", on: "2026-10-01")])
        let d = try build(s)
        #expect(d.phases.map(\.isCurrent) == [false, true, false])
        #expect(d.phases[0].status == "You have left this phase.")
        #expect(d.phases[1].status == "You are in this phase, since Thu 1 Oct. It ends Sun 7 Feb. The plan said Sun 31 Jan.")
        #expect(d.phases[2].status == "Confirmed to start Mon 8 Feb.")
        let late = try build(SeasonSnapshot(plan: plan(), phases: [phase("a"), phase("n")], state: [here("a", ends: "2026-11-30")]), today: "2026-12-05")
        #expect(late.phases[0].status.contains("you stay in it until you confirm a move"))
        #expect(late.phases[1].status == "Not started.")
    }

    @Test("a phase for both sides that is current on one says which")
    func oneSide() throws {
        let d = try build(SeasonSnapshot(plan: plan(), phases: [phase("a", "both")], state: [here("a", "running")]))
        #expect(d.phases[0].status.hasPrefix("You are in this phase for running,"))
    }

    @Test("each condition has its own state and the server's count; none that can't be checked is failed or zero")
    func conditions() throws {
        let gates = ExitGates(all: [
            GateDefinition(gate: "sessions_done", count: 12, windowWeeks: 4), GateDefinition(gate: "stage_completed"),
            GateDefinition(gate: "no_reported_pain", maxPain: 3, days: 14), GateDefinition(gate: "key_session_done", label: "Tune-up race"),
        ], any: [GateDefinition(gate: "rpe_drop_at_load", exerciseId: "sq", loadKg: 100, reps: 5), GateDefinition(gate: "e1rm_gain", exerciseId: "sq", minGainPct: 5)])
        let result = PhaseGates(phaseId: "a", evaluatedOn: "2026-11-10", all: [
            GateResult(gate: "sessions_done", status: "not_met", shown: "11 of 12 sessions"),
            GateResult(gate: "stage_completed", status: "not_evaluable", shown: "athlete confirms in app"),
            GateResult(gate: "no_reported_pain", status: "blocked", shown: "pain above 3/10"),
            GateResult(gate: "key_session_done", status: "waiting", shown: "no event is linked"),
        ], any: [
            GateResult(gate: "rpe_drop_at_load", status: "not_evaluable", shown: "RPE missing"),
            GateResult(gate: "e1rm_gain", status: "pass", shown: "best-of-3 e1RM 100 to 110 kg (10.0%; needs 5%)"),
        ], proposal: "continue")
        let s = SeasonSnapshot(plan: plan(), phases: [phase("a", "both", gates: gates)], state: [here("a")], exercises: [ExerciseName(id: "sq", name: "Squat")])
        let p = try build(s, .loaded([result]), unit: .lb).phases[0]
        #expect(p.conditions.map(\.title) == ["All of these are needed", "And at least one of these"])
        let all = p.conditions[0].rows, any = p.conditions[1].rows
        #expect(all.map(\.state) == [.notMet, .notEvaluable, .blocked, .waiting])
        #expect(all[0].title == "12 sessions done in the last 4 weeks" && all[0].detail == "11 of 12 sessions")
        #expect(all[1].state.label == "Can't be checked" && all[1].detail?.contains("yours to judge") == true)
        #expect(all[2].title == "No reported pain above 3/10 in the last 14 days")
        #expect(any[0].title == "Squat at 220.5 lb × 5 feeling easier" && any[0].detail?.contains("never counts as failed") == true)
        // The server's kg reads in the athlete's unit.
        #expect(any[1].state == .met && any[1].detail == "Best-of-3 e1RM 220.5 to 242.5 lb (10.0%; needs 5%)")
        #expect(p.conditionsNote == "Checked for Tue 10 Nov. Not ready to move on yet.")
    }

    @Test("a check that is loading, refused or about another phase is not checked, never failed",
          arguments: [(GateCheck.loading, ""), (.unavailable, "These could not be checked just now."), (.loaded([]), "These could not be checked just now."),
                      (.loaded([PhaseGates(phaseId: "a", found: false, evaluatedOn: nil, all: [], any: [], proposal: nil)]), "These could not be checked just now.")])
    func unchecked(gates: GateCheck, note: String) throws {
        let p = try build(SeasonSnapshot(plan: plan(), phases: [phase("a")], state: [here("a")]), gates).phases[0]
        #expect(p.conditions[0].rows.map(\.state) == [.notChecked] && p.conditions[0].rows[0].detail == nil && p.conditions[0].rows[0].state.label == nil)
        #expect(p.conditionsNote == note)
    }

    @Test("no conditions set is its own answer, even where the server would let the athlete move on")
    func noConditions() throws {
        let r = PhaseGates(phaseId: "a", evaluatedOn: "2026-11-10", all: [], any: [], proposal: "advance")
        let p = try build(SeasonSnapshot(plan: plan(), phases: [phase("a", gates: ExitGates())], state: [here("a")]), .loaded([r])).phases[0]
        #expect(p.conditions.isEmpty && p.conditionsNote == "No conditions were set for leaving this phase.")
    }

    @Test("results that do not line up with the plan are shown under their own names")
    func changedPlan() throws {
        let r = PhaseGates(phaseId: "a", evaluatedOn: "2026-11-10", all: [GateResult(gate: "no_red_flags", status: "new_word", shown: nil)], any: [], proposal: "continue")
        let row = try build(SeasonSnapshot(plan: plan(), phases: [phase("a")], state: [here("a")]), .loaded([r])).phases[0].conditions[0].rows[0]
        #expect(row.title == "No open red flag" && row.state == .unknown)
    }

    @Test("a proposal is kept apart from the moves, labelled, and moves nothing")
    func proposal() throws {
        let s = SeasonSnapshot(plan: plan(), phases: [phase("a"), phase("b", "strength", "2026-12-01", "2027-01-31")], state: [here("a")],
                               transitions: [move("p", confirmed: nil), move("t0", "start", from: nil, to: "a", on: "2026-10-01", by: "athlete", reason: nil)])
        let d = try build(s)
        #expect(d.proposals.map(\.title) == ["Move from A to B"] && d.moves.map(\.id) == ["t0"])
        #expect(d.proposals[0].when == "Would take effect Sun 1 Nov 2026")
        #expect(d.proposals[0].byline == "Proposed Sat 31 Oct 2026. Proposed by the coach and waiting for you. Your phase has not changed.")
        #expect(d.phases.map(\.isCurrent) == [true, false] && d.phases[1].status == "Not started.")
    }

    @Test("a move has its reason, who recorded it, and the day in the account's zone")
    func moves() throws {
        let then = PhaseGates(phaseId: "a", evaluatedOn: "2026-10-31", all: [GateResult(gate: "sessions_done", status: "pass", shown: "12 of 12 sessions")], any: [], proposal: "advance")
        let s = SeasonSnapshot(plan: plan(), phases: [phase("a"), phase("b")], state: [here("b")], transitions: [
            move("t2", "extend", from: "b", to: "b", on: "2026-11-05", ends: "2026-12-20"), move("t1", gates: then),
            move("t0", "start", from: nil, to: "a", on: "2026-10-01", by: "athlete", reason: nil),
        ])
        let m = try build(s).moves
        #expect(m.map(\.title) == ["Extended B, to end Sun 20 Dec", "Moved from A to B", "Started A"])
        // 03:00 UTC on 2 Nov is still 1 Nov in Denver.
        #expect(m[1].byline == "Proposed by the coach, confirmed by you Sun 1 Nov 2026.")
        #expect(m[1].reason == "The coach’s reason: Because." && m[2].reason == "No reason was recorded.")
        #expect(m[1].conditionsTitle == "What the conditions said when it was proposed, Sat 31 Oct 2026")
        #expect(m[1].conditionsThen[0].rows[0].detail == "12 of 12 sessions")
        #expect(m[2].conditionsThen.isEmpty && m[2].conditionsTitle == nil)
    }

    @Test("a saved copy from before these were read says so instead of claiming none")
    func oldCopy() throws {
        let d = try build(SeasonSnapshot(plan: plan(), phases: [phase("a", gates: nil)], state: [here("a")], transitions: nil, exercises: nil))
        #expect(d.movesNote?.contains("Not in this saved copy") == true)
        #expect(d.phases[0].conditionsNote.contains("not in this saved copy"))
    }

    @Test("the fixture season shows a proposal, moves and both current phases' conditions")
    func fixture() async throws {
        let season = try #require(await FixtureReads().season()), gates = try #require(await FixtureReads().phaseGates())
        let d = try build(season.value, .loaded(gates.value), today: "2026-12-08")
        #expect(d.proposals.count == 1 && d.moves.count == 3 && d.phases.contains { $0.block != nil })
        #expect(d.phases.filter(\.isCurrent).allSatisfy { !$0.conditions.isEmpty && $0.conditionsNote.hasPrefix("Checked for Tue 8 Dec.") })
    }
}
