// `TrainingTrendsReads` over PostgREST: the same client, token, cache and
// error rules as the other reads. `scripts/check-selects.mjs` checks every
// select list here against the migrated schema.

import Foundation

extension PostgRESTAnalysisReads: TrainingTrendsReads {
    public func trendsLead() async -> Cached<LeadSnapshot>? {
        await cached("trends_lead", "mac:training-trends:lead") {
            struct Season: Decodable { var id: String; var lead: String? }
            struct Current: Decodable { var phase_id: String }
            let season = try await get([Season].self, "training_plans", [
                ("select", "id,lead"), ("superseded_at", "is.null"), ("confirmed_at", "not.is.null"), ("limit", "1"),
            ]).first
            guard let season else { return LeadSnapshot(seasonLead: nil, hasSeason: false, current: []) }
            let current = try await get([Current].self, "v_phase_state", [
                ("select", "phase_id"), ("plan_id", "eq.\(season.id)"),
            ])
            // At most one phase a side, so one batch and its order.
            let phases = try await getByIds(Array(Set(current.map(\.phase_id))).sorted()) { ids in
                try await self.get([PhaseLead].self, "plan_phases", [
                    ("select", "id,name,block_lead"), ("id", ids), ("order", "position.asc"),
                ])
            }
            return LeadSnapshot(seasonLead: season.lead, hasSeason: true, current: phases)
        }
    }

    public func loadTrend(_ window: TrendWindow) async -> Cached<LoadTrendData>? {
        await cached("load_trend", "mac:training-trends:load:\(window.weeks)") {
            async let weeks = pages([LoadWeek].self, "v_weekly_load_vs_usual", [
                ("select", "week_start,in_progress,sessions,rated_sessions,estimated_sessions,withheld_sessions,load_au,load_au_est,coverage_met,usual_weeks,usual_min_au,usual_median_au,usual_max_au"),
                ("week_start", "gte.\(window.since)"), ("order", "week_start.asc"),
            ])
            async let sides = pages([LoadSide].self, "v_weekly_session_load", [
                ("select", "week_start,modality,load_au,load_au_est"),
                ("week_start", "gte.\(window.since)"), ("order", "week_start.asc,modality.asc"),
            ])
            async let days = pages([LoadDay].self, "v_load_trend", [
                ("select", "local_date,au42_per_day,au7_per_day,sessions_7d,withheld_sessions_7d,coverage_42d_met,coverage_7d_met"),
                ("local_date", "gte.\(window.since)"), ("order", "local_date.asc"),
            ])
            return try await LoadTrendData(window: window, weeks: weeks, sides: sides, days: days)
        }
    }

    public func strengthPanel(_ window: TrendWindow) async -> Cached<StrengthPanelData>? {
        await cached("strength_panel", "mac:training-trends:strength:\(window.weeks)") {
            async let panel = get([PrimaryLift].self, "v_primary_lifts", [
                ("select", "exercise_id,exercise_name,slot,pinned,chart,fixed_kind,fixed_load_kg"),
                ("order", "slot.asc.nullslast,exercise_name.asc"),
            ])
            async let weeks = pages([PrimaryLiftWeek].self, "v_primary_lift_trend", [
                ("select", "exercise_id,week_start,best_e1rm_kg,e1rm_sets,sessions,rep_prs,median_e1rm_kg,median_points,band_low_kg,band_high_kg,compare_week_start,status"),
                ("week_start", "gte.\(window.since)"), ("order", "week_start.asc,exercise_id.asc"),
            ])
            // Twelve weeks for the benchmarks, whatever the window (spec 3.5).
            async let benchmarks = pages([BenchmarkPoint].self, "v_strength_benchmark_points", [
                ("select", "exercise_id,kind,load_kg,measure,session_id,local_date,best_value"),
                ("kind", "in.(hold_time,unilateral,hop_test)"), ("local_date", "gte.\(Self.day(window.today, minus: 83))"),
                ("order", "local_date.asc,session_id.asc,exercise_id.asc,kind.asc,load_kg.asc"),
            ])
            let lifts = try await panel
            // In date order within each batch of lifts, which is all a card
            // needs: every point of a lift comes from one batch.
            let fixed = try await getByIds(lifts.filter { $0.chart == "fixed_load" }.map(\.exerciseId)) { ids in
                try await self.pages([BenchmarkPoint].self, "v_strength_benchmark_points", [
                    ("select", "exercise_id,kind,load_kg,measure,session_id,local_date,best_value"),
                    ("exercise_id", ids), ("local_date", "gte.\(window.since)"),
                    ("order", "local_date.asc,session_id.asc,exercise_id.asc,kind.asc,load_kg.asc"),
                ])
            }
            let names = try await getByIds(Array(Set(try await benchmarks.map(\.exerciseId))).sorted()) { ids in
                try await self.get([ExerciseName].self, "exercises", [("select", "id,name"), ("id", ids)])
            }
            let estimated = Set(lifts.filter { $0.chart == "e1rm" }.map(\.exerciseId))
            let lastWeeks = Dictionary(grouping: try await weeks.filter { estimated.contains($0.exerciseId) }, by: \.exerciseId).compactMapValues { $0.map(\.weekStart).max() }
            // A day early in UTC is every zone's.
            let since = lastWeeks.values.min().map { Self.day($0, minus: 1) } ?? window.today
            let newest = try await getByIds(lastWeeks.keys.sorted()) { ids in
                try await self.pages([BestE1rmPoint].self, "v_session_best_e1rm", [
                    ("select", "exercise_id,session_id,performed_at,best_e1rm_kg"), ("exercise_id", ids), ("performed_at", "gte.\(since)T00:00:00Z"),
                    ("order", "performed_at.asc,session_id.asc,exercise_id.asc"),
                ])
            }
            return try await StrengthPanelData(window: window, lifts: lifts, weeks: weeks, fixed: fixed,
                                               benchmarks: benchmarks, names: names, newest: newest)
        }
    }

    public func legsTrend(_ window: TrendWindow) async -> Cached<LegsTrendData>? {
        await cached("legs_trend", "mac:training-trends:legs:\(window.weeks)") {
            let weeks = try await pages([LegsWeek].self, "v_legs_weekly", [
                ("select", "week_start,in_progress,runs,event_runs,run_moving_min,run_km,runs_without_distance,long_run_elapsed_min,long_run_elapsed_min_cap,ascent_m,runs_without_ascent,ascent_usual_min,ascent_usual_max,ascent_usual_weeks,descent_m,runs_without_descent,descent_usual_min,descent_usual_max,descent_usual_weeks,quadriceps_sets,glutes_sets,hamstrings_sets,calves_sets,adductors_sets,min_dose_sets"),
                ("week_start", "gte.\(window.since)"), ("order", "week_start.asc"),
            ])
            return LegsTrendData(window: window, weeks: weeks)
        }
    }

    public func runIntensity(_ window: TrendWindow) async -> Cached<RunIntensityData>? {
        await cached("run_intensity", "mac:training-trends:run") {
            async let runs = pages([RunDomains].self, "v_run_domain_time_zones", [
                ("select", "zones_of,activity_id,started_at,sport,moderate_s,heavy_s,severe_s,not_evaluable_s,lower_basis,upper_basis"),
                ("order", "started_at.asc,activity_id.asc,zones_of.asc"),
            ])
            async let anchors = get([RunAnchor].self, "v_zone_sets", [
                ("select", "anchor,method,confidence,value,power_source,in_use,measured_on,stale,stale_reason"),
            ])
            let all = try await runs
            return try await RunIntensityData(window: window, runs: all.filter { $0.zonesOf != "now" }, anchors: anchors, inTodays: all.filter { $0.zonesOf == "now" })
        }
    }

    public func noticing(_ window: TrendWindow) async -> Cached<NoticingData>? {
        await cached("noticing", "mac:training-trends:noticing") {
            async let flags = get([FatigueFlag].self, "v_strength_fatigue_flags", [
                ("select", "exercise_id,flag,latest_performed_at"), ("latest_performed_at", "gte.\(window.since)T00:00:00Z"),
                ("order", "latest_performed_at.desc,exercise_id.asc,flag.asc"),
            ])
            async let records = get([RepRecords].self, "v_primary_lift_trend", [
                ("select", "exercise_id,week_start,rep_prs"), ("week_start", "gte.\(Self.day(window.today, minus: 6))"), ("rep_prs", "gt.0"),
                ("order", "exercise_id.asc"),
            ])
            let ids = try await Set(flags.map(\.exerciseId) + records.map(\.exerciseId)).sorted()
            let names = try await getByIds(ids) { ids in
                try await self.get([ExerciseName].self, "exercises", [("select", "id,name"), ("id", ids)])
            }
            return try await NoticingData(window: window, flags: flags, records: records, names: names)
        }
    }

    public func muscleSets(_ window: TrendWindow) async -> Cached<MuscleData>? {
        await cached("muscle_sets", "mac:training-trends:muscles:\(window.weeks)") {
            let weeks = try await pages([MuscleWeek].self, "v_weekly_fractional_sets", [
                ("select", "week_start,muscle,fractional_sets,below_minimum_dose"),
                ("week_start", "gte.\(window.since)"), ("order", "week_start.asc,muscle.asc"),
            ])
            return MuscleData(window: window, weeks: weeks)
        }
    }

    public func lifting(_ window: TrendWindow) async -> Cached<LiftingData>? {
        await cached("lifting_weeks", "mac:training-trends:lifting:\(window.weeks)") {
            let weeks = try await get([LiftingWeek].self, "v_weekly_summary", [
                ("select", "week_start,working_sets,tonnage_kg"), ("week_start", "gte.\(window.since)"), ("order", "week_start.asc"),
            ])
            return LiftingData(window: window, weeks: weeks)
        }
    }

    public func body(_ window: TrendWindow) async -> Cached<BodyData>? {
        await cached("body_signals", "mac:training-trends:body") {
            // A day over the 28 drawn, so a zone ahead of UTC loses none.
            let since = Self.day(window.today, minus: 28)
            async let energy = get([EnergySignal].self, "v_wellbeing_signals", [
                ("select", "item,recent_mean,recent_n,baseline_n,lower"),
            ])
            async let checkIns = pages([EnergyCheckIn].self, "v_checkins_local", [
                ("select", "local_date,bucket,energy"), ("energy", "not.is.null"), ("local_date", "gte.\(since)"),
                ("order", "recorded_at.asc,id.asc"),
            ])
            async let signals = get([WellnessSignal].self, "v_wellness_signals", [
                ("select", "item,source,origin,attribution,today,recent_mean,recent_n,baseline_n,band_low,band_high,history_days,evaluable,position"),
            ])
            async let nights = get([WellnessNight].self, "wellness_daily", [
                ("select", "day,source,origin,resting_hr,hrv_overnight_ms,sleep_s"), ("day", "gte.\(since)"), ("order", "day.asc"),
            ])
            async let weighIns = get([WeighIn].self, "v_bodyweight", [
                ("select", "measured_at,weight_kg,origin"), ("measured_at", "gte.\(since)T00:00:00Z"), ("order", "measured_at.asc"),
            ])
            return try await BodyData(window: window, energy: energy, checkIns: checkIns, signals: signals, nights: nights, weighIns: weighIns)
        }
    }

    /// Every page in the order given, or nothing: a page that fails throws, so
    /// part of a window is never kept as the whole. Stops only on an empty
    /// page, because a server's max-rows can be below `pageSize`.
    func pages<T: Decodable>(_ type: [T].Type, _ path: String, _ query: [(String, String)]) async throws -> [T] {
        var rows: [T] = []
        while true {
            let page = try await get(type, path, query + [("limit", String(Self.pageSize)), ("offset", String(rows.count))])
            if page.isEmpty { return rows }
            rows += page
        }
    }

    /// The date `days` before a YYYY-MM-DD one.
    static func day(_ day: String, minus days: Int) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: day) else { return day }
        return f.string(from: date.addingTimeInterval(-Double(days) * 86_400))
    }
}
