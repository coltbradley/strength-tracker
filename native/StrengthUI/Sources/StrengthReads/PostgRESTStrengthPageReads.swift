// `StrengthPageReads` over PostgREST: the same client, token, cache and error
// rules as the other reads. `scripts/check-selects.mjs` checks every select
// list here against the migrated schema.

import Foundation

extension PostgRESTAnalysisReads: StrengthPageReads {
    public func patternSets(_ window: TrendWindow) async -> Cached<PatternSetsData>? {
        await cached("pattern_sets", "strength:patterns:\(window.weeks)") {
            let weeks = try await pages([PatternWeek].self, "v_weekly_pattern_sets", [
                ("select", "week_start,pattern,working_sets"), ("week_start", "gte.\(window.since)"), ("order", "week_start.asc,pattern.asc"),
            ])
            return PatternSetsData(window: window, weeks: weeks)
        }
    }

    public func pacing(_ window: TrendWindow) async -> Cached<PacingData>? {
        await cached("pacing", "strength:pacing:\(window.weeks)") {
            // A day early on an instant, so no zone's first day is cut.
            async let sets = pages([PacedSet].self, "v_live_sets", [
                ("select", "id,session_id,exercise_id,prescription_id,load_kg,reps,performed_at,rpe,rest_seconds_actual"),
                ("performed_at", "gte.\(Self.day(window.since, minus: 1))T00:00:00Z"), ("set_type", "eq.working"), ("reps", "gt.0"),
                ("order", "performed_at.asc,id.asc"),
            ])
            async let lengths = get([SessionLength].self, "v_strength_session_load", [
                ("select", "source_id,local_date,duration_min,duration_over_4h"), ("local_date", "gte.\(window.since)"),
                ("order", "local_date.asc,source_id.asc"),
            ])
            let done = try await sets
            let planned = try await getByIds(Set(done.compactMap(\.prescriptionId)).sorted()) { ids in
                try await self.get([PlannedRest].self, "prescriptions", [("select", "id,rest_seconds,superset_group"), ("id", ids)])
            }
            return PacingData(window: window, sets: done, planned: planned, lengths: try await lengths, names: try await names(Set(done.map(\.exerciseId))))
        }
    }

    public func strengthBlocks() async -> Cached<[BlockRun]>? {
        await cached("strength_blocks", "strength:blocks") {
            struct Move: Decodable, Sendable { var id: String; var to_phase_id: String; var effective_on: String }
            struct Phase: Decodable, Sendable { var id: String; var name: String; var modality: String }
            let moves = try await pages([Move].self, "phase_transitions", [
                ("select", "id,to_phase_id,effective_on"), ("confirmed_at", "not.is.null"), ("kind", "neq.extend"),
                // The server's own order: the later confirmation wins a day.
                ("order", "effective_on.desc,confirmed_at.desc,created_at.desc,id.desc"),
            ])
            let phases = try await getByIds(Set(moves.map(\.to_phase_id)).sorted()) { ids in
                try await self.get([Phase].self, "plan_phases", [("select", "id,name,modality"), ("id", ids)])
            }
            let by = Dictionary(phases.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var out: [BlockRun] = []
            for move in moves {
                guard let phase = by[move.to_phase_id], phase.modality != "running" else { continue }
                // Replaced the day it started: it lasted no days.
                if out.last?.startedOn == move.effective_on { continue }
                out.append(BlockRun(id: move.id, phaseId: phase.id, name: phase.name, startedOn: move.effective_on, nextOn: out.last?.startedOn))
            }
            return out
        }
    }

    public func blockReport(_ block: BlockChoice) async -> Cached<BlockReportData>? {
        await cached("block_report", "strength:block:\(block.key)") {
            var asked = [("p_user", try await userId())]
            switch block {
            case .run(let phase, let on): asked += [("p_phase_id", phase), ("p_from", on)]
            case .days(let from, let to): asked += [("p_from", from), ("p_to", to)]
            }
            let evidence = try await get(BlockEvidence.self, "rpc/block_review_evidence", asked)
            struct SetRow: Decodable, Sendable { var session_id: String; var exercise_id: String }
            // The sessions of its days, on the account's calendar: the view's own days.
            struct Day: Decodable, Sendable { var source_id: String }
            async let sessions = pages([Day].self, "v_strength_session_load", [
                ("select", "source_id"), ("local_date", "gte.\(evidence.window.from)"), ("local_date", "lte.\(evidence.window.to)"),
                ("order", "local_date.asc,source_id.asc"),
            ])
            async let bests = pages([BestE1rmPoint].self, "v_session_best_e1rm", [
                ("select", "exercise_id,session_id,performed_at,best_e1rm_kg"), ("exercise_id", Self.inList(evidence.strength.lifts.map(\.exerciseId))),
                ("performed_at", "gte.\(Self.day(evidence.window.from, minus: 84))T00:00:00Z"),
                ("performed_at", "lt.\(Self.day(evidence.window.to, minus: -2))T00:00:00Z"),
                ("order", "performed_at.asc,session_id.asc,exercise_id.asc"),
            ])
            async let weighIns = pages([WeighIn].self, "v_bodyweight", [
                ("select", "measured_at,weight_kg,origin"), ("measured_at", "gte.\(evidence.window.from)T00:00:00Z"),
                ("measured_at", "lt.\(Self.day(evidence.window.to, minus: -1))T00:00:00Z"), ("order", "measured_at.asc"),
            ])
            let sets = try await getByIds(try await sessions.map(\.source_id)) { ids in
                try await self.pages([SetRow].self, "v_live_sets", [
                    ("select", "session_id,exercise_id"), ("session_id", ids), ("set_type", "eq.working"), ("order", "performed_at.asc,id.asc"),
                ])
            }
            var counts: [LiftedSets: Int] = [:]
            for row in sets { counts[LiftedSets(sessionId: row.session_id, exerciseId: row.exercise_id, sets: 0), default: 0] += 1 }
            return try await BlockReportData(
                evidence: evidence,
                sets: counts.map { LiftedSets(sessionId: $0.key.sessionId, exerciseId: $0.key.exerciseId, sets: $0.value) }
                    .sorted { ($0.sessionId, $0.exerciseId) < ($1.sessionId, $1.exerciseId) },
                bests: bests, weighIns: weighIns)
        }
    }

    public func strengthChanges() async -> Cached<StrengthChangesData>? {
        await cached("strength_changes", "strength:changes") {
            let changes = try await pages([ConfirmedChange].self, "adaptation_proposals", [
                ("select", "id,kind,modality,exercise_id,starts_on,ends_on,change,check_back_on"), ("confirmed_at", "not.is.null"),
                ("modality", "neq.running"), ("order", "starts_on.desc,id.asc"),
            ])
            let outcomes = try await getByIds(changes.map(\.id)) { ids in
                try await self.get([ChangeOutcome].self, "adaptation_outcomes", [("select", "proposal_id,evaluated_on,outcome"), ("proposal_id", ids)])
            }
            let measured = outcomes.flatMap { ($0.outcome.measures.e1rm ?? []).map(\.exerciseId) + ($0.outcome.measures.rpeAtLoad ?? []).map(\.exerciseId) }
            return StrengthChangesData(changes: changes, outcomes: outcomes, names: try await names(Set(changes.compactMap(\.exerciseId) + measured)))
        }
    }

    private func names(_ ids: Set<String>) async throws -> [ExerciseName] {
        try await getByIds(ids.sorted()) { ids in
            try await self.get([ExerciseName].self, "exercises", [("select", "id,name"), ("id", ids)])
        }
    }
}
