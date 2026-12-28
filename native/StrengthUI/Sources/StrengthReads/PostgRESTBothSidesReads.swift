// `BothSidesReads` over PostgREST: the same client, token, cache and error
// rules as the other reads. `scripts/check-selects.mjs` checks every select
// list here against the migrated schema.

import Foundation

extension PostgRESTAnalysisReads: BothSidesReads {
    public func bothSides(_ window: TrendWindow) async -> Cached<BothSidesData>? {
        await cached("both_sides", "mac:both-sides:\(window.weeks)") {
            struct SetRow: Decodable, Sendable { var session_id: String; var exercise_id: String }
            // A day early on an instant, so no zone's first day is cut.
            let since = Self.day(window.since, minus: 1) + "T00:00:00Z"
            // What is usual for a day is taken from the four weeks before it.
            let before = Self.day(window.since, minus: 28)
            async let sessions = pages([HistorySession].self, "sessions", [
                ("select", "id,planned_workout_id,started_at,ended_at,session_rpe"), ("started_at", "gte.\(since)"),
                ("ended_at", "not.is.null"), ("discarded_at", "is.null"), ("order", "started_at.asc,id.asc"),
            ])
            async let sets = pages([SetRow].self, "v_live_sets", [
                ("select", "session_id,exercise_id"), ("performed_at", "gte.\(since)"), ("set_type", "eq.working"), ("reps", "gt.0"),
                ("order", "performed_at.asc,id.asc"),
            ])
            async let bests = pages([BestE1rmPoint].self, "v_session_best_e1rm", [
                ("select", "exercise_id,session_id,performed_at,best_e1rm_kg"), ("performed_at", "gte.\(since)"),
                ("order", "performed_at.asc,session_id.asc,exercise_id.asc"),
            ])
            async let activities = pages([Activity].self, "v_live_activities", [
                ("select", "id,sport,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,perceived_rpe,source,origin"),
                ("started_at", "gte.\(since)"), ("order", "started_at.asc,id.asc"),
            ])
            async let anchors = get([RunAnchor].self, "v_zone_sets", [
                ("select", "anchor,method,confidence,value,power_source,in_use,measured_on,stale,stale_reason"),
            ])
            async let nights = pages([WellnessNight].self, "wellness_daily", [
                ("select", "day,source,origin,resting_hr,hrv_overnight_ms,sleep_s"), ("day", "gte.\(before)"),
                ("order", "day.asc,source.asc,origin.asc"),
            ])
            async let energy = pages([EnergyAnswer].self, "v_checkins_local", [
                ("select", "recorded_at,bucket,energy"), ("energy", "not.is.null"), ("local_date", "gte.\(before)"),
                ("order", "recorded_at.asc,id.asc"),
            ])
            var counts: [LiftedSets: Int] = [:]
            for row in try await sets { counts[LiftedSets(sessionId: row.session_id, exerciseId: row.exercise_id, sets: 0), default: 0] += 1 }
            let lifted = counts.map { LiftedSets(sessionId: $0.key.sessionId, exerciseId: $0.key.exerciseId, sets: $0.value) }
                .sorted { ($0.sessionId, $0.exerciseId) < ($1.sessionId, $1.exerciseId) }
            let muscles = try await getByIds(Set(lifted.map(\.exerciseId)).sorted()) { ids in
                try await self.get([LiftMuscles].self, "exercises", [("select", "id,primary_muscles"), ("id", ids)])
            }
            return try await BothSidesData(window: window, sessions: sessions, sets: lifted, muscles: muscles, bests: bests,
                                           activities: activities, anchors: anchors, nights: nights, energy: energy)
        }
    }
}
