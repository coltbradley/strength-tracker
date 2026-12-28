// `TrainingWeekReads` over PostgREST: the same client, token, cache and error
// rules as the other reads. A part that fails throws, so the screen gets the
// whole saved week, never half of a new one.

import Foundation

extension PostgRESTAnalysisReads: TrainingWeekReads {
    public func picture() async -> Cached<TrainingPicture>? {
        await cached("picture", "phone:picture") { try await freshPicture() }
    }

    private func freshPicture() async throws -> TrainingPicture {
        try await get(TrainingPicture.self, "rpc/training_picture_today", [("p_user", try await userId())])
    }

    public func today() async -> Cached<TrainingWeek>? {
        await cached("today", "mac:today") { try await trainingWeek(offset: 0, glance: true) }
    }

    public func week(offset: Int) async -> Cached<TrainingWeek>? {
        await cached("week", "mac:week:\(offset)") { try await trainingWeek(offset: offset, glance: false) }
    }

    private func weekTotals(_ monday: String, unless glance: Bool) async throws -> WeekTotals? {
        if glance { return nil }
        return try await weekTotals(monday)
    }

    func trainingWeek(offset: Int, glance: Bool) async throws -> TrainingWeek {
        // First, alone: it says which day and week it is for this account.
        let picture = try await freshPicture()
        guard let monday = Self.day(picture.lines.load.weekStart, plus: 7 * offset),
              let sunday = Self.day(monday, plus: 6), let before = Self.day(monday, plus: -1), let after = Self.day(monday, plus: 8)
        else { throw ReadError.refused("unreadable week") }
        // A day either side in UTC covers the local week in every zone.
        let window = [("started_at", "gte.\(before)T00:00:00Z"), ("started_at", "lt.\(after)T00:00:00Z")]
        let localWeek = [("local_date", "gte.\(monday)"), ("local_date", "lte.\(sunday)")]

        async let confirmed = seasonConfirmed(picture.season?.planId)
        async let days = confirmedDays(from: monday, to: sunday)
        async let inWindow = get([HistorySession].self, "sessions", [
            ("select", "id,planned_workout_id,started_at,ended_at,session_rpe"), ("discarded_at", "is.null"),
        ] + window + [("order", "started_at.asc,id.asc")])
        async let activities = get([Activity].self, "v_live_activities", [
            ("select", "id,sport,sport_raw,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,max_hr,avg_power_w,power_source,perceived_rpe,rpe_recorded_at,source,origin,source_device"),
        ] + window + [("order", "started_at.asc,id.asc")])
        async let lifting = get([SessionLoad].self, "v_strength_session_load", [
            ("select", "source_id,duration_min,duration_over_4h,load_au,load_au_est"),
        ] + localWeek)
        async let endurance = get([SessionLoad].self, "v_endurance_session_load", [
            ("select", "source_id,duration_min,duration_over_4h,load_au,load_au_est"),
        ] + localWeek)
        async let counts = get([WeekCounts].self, "v_weekly_continuity", [
            ("select", "lifts,runs,walks_hikes,min_lifts,min_runs,disruption_kinds"), ("week_start", "eq.\(monday)"),
        ])
        // A choice inside an `async let` itself has crashed the task's allocator
        // ("freed pointer was not the last allocation"): it is made in the call.
        async let totals = weekTotals(monday, unless: glance)

        let planned = try await days
        var sessions = try await inWindow
        let seen = Set(sessions.map(\.id))
        // A planned day may have been done on another date.
        sessions += try await getByIds(planned.map(\.id)) { ids in
            try await self.get([HistorySession].self, "sessions", [
                ("select", "id,planned_workout_id,started_at,ended_at,session_rpe"), ("discarded_at", "is.null"),
                ("planned_workout_id", ids), ("order", "started_at.asc,id.asc"),
            ])
        }.filter { !seen.contains($0.id) }
        let elsewhere = Set(sessions.compactMap(\.plannedWorkoutId)).subtracting(planned.map(\.id)).sorted()
        let otherDays = try await getByIds(elsewhere) { ids in
            try await self.get([PlannedDay].self, "v_plan_workouts", [("select", Self.dayColumns), ("id", ids)])
        }
        let setCounts = try await getByIds(sessions.map(\.id)) { ids in
            try await self.get([SessionSetCount].self, "v_session_set_counts", [
                ("select", "session_id,total_sets,working_sets"), ("session_id", ids),
            ])
        }
        // In position order within a day, which is how a screen reads them.
        let todays = glance ? planned.filter { $0.scheduledDate == picture.asOf }.map(\.id) : []
        let lifts = try await getByIds(todays) { ids in
            try await self.get([PlannedLift].self, "prescriptions", [
                ("select", "planned_workout_id,exercise_id,position"), ("planned_workout_id", ids), ("order", "position.asc"),
            ])
        }
        let names = try await getByIds(Set(lifts.map(\.exerciseId)).sorted()) { ids in
            try await self.get([ExerciseName].self, "exercises", [("select", "id,name"), ("id", ids)])
        }
        let done = try await withSkiDays(try await activities)
        return try await TrainingWeek(
            picture: picture, seasonConfirmed: confirmed, weekStart: monday, days: planned, otherDays: otherDays, sessions: sessions,
            setCounts: setCounts, activities: done, loads: lifting + endurance, lifts: lifts, exercises: names,
            counts: counts.first, totals: totals
        )
    }

    func weekTotals(_ monday: String) async throws -> WeekTotals {
        let week = ("week_start", "eq.\(monday)")
        async let load = get([WeekLoad].self, "v_weekly_load_vs_usual", [
            ("select", "week_start,load_au,load_au_est,sessions,rated_sessions,estimated_sessions,withheld_sessions,coverage_met,usual_min_au,usual_max_au,usual_weeks"), week,
        ])
        async let legs = get([WeekLegs].self, "v_legs_weekly", [
            ("select", "runs,run_moving_min,run_km,runs_without_distance,ascent_m,runs_without_ascent,descent_m,runs_without_descent,quadriceps_sets,glutes_sets,hamstrings_sets,calves_sets,adductors_sets"), week,
        ])
        async let plan = get([WeekPlan].self, "v_weekly_summary", [("select", "sessions,working_sets,tonnage_kg,planned_days,planned_days_done"), week])
        return try await WeekTotals(load: load.first, legs: legs.first, plan: plan.first)
    }

    func seasonConfirmed(_ plan: String?) async throws -> Bool {
        guard let plan else { return false }
        struct Row: Decodable { var confirmed_at: String? }
        return try await get([Row].self, "training_plans", [("select", "confirmed_at"), ("id", "eq.\(plan)")]).first?.confirmed_at != nil
    }

    /// Dated days of confirmed programs, by date, then day, then id.
    func confirmedDays(from: String, to: String) async throws -> [PlannedDay] {
        struct ProgramId: Decodable { var id: String }
        let programs = try await get([ProgramId].self, "programs", [
            ("select", "id"), ("confirmed_at", "not.is.null"), ("discarded_at", "is.null"),
        ])
        let days = try await getByIds(programs.map(\.id)) { ids in
            try await self.get([PlannedDay].self, "v_plan_workouts", [
                ("select", Self.dayColumns), ("program_id", ids),
                ("scheduled_date", "gte.\(from)"), ("scheduled_date", "lte.\(to)"), ("order", "scheduled_date.asc,day_index.asc,id.asc"),
            ])
        }
        // Each batch is in order, but a later program can have an earlier day.
        func key(_ d: PlannedDay) -> (String, Int, String) { (d.scheduledDate ?? "", d.dayIndex ?? .max, d.id) }
        return days.sorted { key($0) < key($1) }
    }

    /// The signed-in user, from the token's `sub`. It only fills in the
    /// function's argument: the server refuses any id but the caller's own.
    func userId() async throws -> String {
        guard let id = Self.subject(ofToken: try await currentToken()) else { throw ReadError.refused("not signed in") }
        return id
    }

    public static func subject(ofToken token: String) -> String? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var body = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        body += String(repeating: "=", count: (4 - body.count % 4) % 4)
        struct Claims: Decodable { var sub: String }
        return Data(base64Encoded: body).flatMap { try? JSONDecoder().decode(Claims.self, from: $0) }?.sub
    }

    /// A calendar day `n` days on. UTC throughout, so no clock change moves it.
    static func day(_ day: String, plus n: Int) -> String? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f.date(from: day).map { f.string(from: $0.addingTimeInterval(Double(n) * 86_400)) }
    }
}
