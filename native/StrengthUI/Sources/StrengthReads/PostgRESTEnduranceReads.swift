// `EnduranceReads` over PostgREST: the same client, token, cache and error
// rules as the strength reads. `scripts/check-selects.mjs` checks every
// select list here against the migrated schema.

import Foundation

extension PostgRESTAnalysisReads: EnduranceReads {
    public func activities(limit: Int) async -> Cached<ActivityPage>? {
        await cached("activities", "mac:activities:\(limit)") {
            // One more than asked for says whether there are older ones.
            var found: [Activity] = []
            while found.count <= limit {
                // The server gives at most 1000 rows to a request.
                let part = min(1_000, limit + 1 - found.count)
                let rows = try await get([Activity].self, "v_live_activities", [
                    ("select", "id,sport,sport_raw,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,max_hr,avg_power_w,power_source,perceived_rpe,rpe_recorded_at,source,origin,source_device"),
                    ("order", "started_at.desc,id.desc"), ("limit", String(part)),
                ] + (found.isEmpty ? [] : [("offset", String(found.count))]))
                found += rows
                if rows.count < part { break }
            }
            let rows = Array(found.prefix(limit))
            guard !rows.isEmpty else { return ActivityPage(activities: [], copies: [], weeks: []) }
            async let copies = copies(of: rows.map(\.id))
            async let skied = withSkiDays(rows)
            // One week per row at most, so this always covers the page.
            async let weeks = get([EnduranceWeek].self, "v_weekly_endurance", [
                ("select", "week_start,activities,runs,moving_s,distance_m,ascent_m,descent_m,activities_without_distance,activities_without_ascent,activities_without_descent"),
                ("order", "week_start.desc"), ("limit", String(limit)),
            ])
            return try await ActivityPage(activities: skied, copies: copies, weeks: weeks, hasOlder: found.count > limit)
        }
    }

    public func activity(id: String) async -> Cached<ActivityDetail>? {
        await cached("activity", "mac:activity:\(id)") {
            let found = try await get([Activity].self, "v_live_activities", [
                ("select", "id,sport,sport_raw,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,max_hr,avg_power_w,power_source,perceived_rpe,rpe_recorded_at,source,origin,source_device"),
                ("id", "eq.\(id)"), ("limit", "1"),
            ])
            guard let activity = found.first else { return ActivityDetail(activity: nil) }
            let of = ("activity_id", "eq.\(id)")
            async let copies = copies(of: [id])
            async let laps = get([ActivityLap].self, "activity_laps", [
                ("select", "lap_index,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,avg_speed_mps,lap_trigger,intensity"),
                of, ("order", "lap_index.asc"),
            ])
            async let streams = get([ActivityStream].self, "activity_streams", [
                ("select", "channel,samples,power_source"),
                of, ("channel", "in.(time,distance,heart_rate,speed,altitude,power)"),
            ])
            async let descent = get([ActivityDescent].self, "v_activity_descent", [
                ("select", "computed_ascent_m,computed_descent_m"), of,
            ])
            async let domains = get([RunDomainTime].self, "v_run_domain_time", [
                ("select", "moderate_s,heavy_s,severe_s,not_evaluable_s,lower_basis,upper_basis"), of,
            ])
            async let hrZones = get([HRZoneTime].self, "rpc/activity_hr_zone_time", [
                ("select", "outcome,total_s,uncovered_s,zones,boundary_estimated,aet_bpm,aet_method,aet_measured_on,lthr_bpm,lthr_measured_on"),
                ("p_activity", id),
            ])
            async let notes = get([ActivityNote].self, "v_activity_annotations", [
                ("select", "carbs_g,carbs_g_per_h,sodium_mg,fluid_ml,gi_symptoms,gear_id,gear_name,hr_source,note"), of,
            ])
            async let routes = get([ActivityRoute].self, "activity_routes", [
                ("select", "segments,km_markers,trim_radius_m"), of,
            ])
            async let legs = skiLegs(of: activity)
            async let skied = withSkiDays([activity])
            let note = try await notes.first
            var gear: GearMileage?
            if let gearId = note?.gearId {
                gear = try await get([GearMileage].self, "v_gear_mileage", [
                    ("select", "distance_km,activities_without_distance"), ("gear_id", "eq.\(gearId)"),
                ]).first
            }
            return try await ActivityDetail(
                activity: skied.first, copies: copies, laps: laps, streams: streams, descent: descent.first,
                domains: domains.first, hrZones: hrZones.first, note: note, gear: gear, route: routes.first, skiLegs: legs
            )
        }
    }

    /// nil inside the answer: not a counted run, none this week, or a server
    /// older than the app.
    public func runStatus(id: String?) async -> Cached<RunStatus?>? {
        await cached("run status", "mac:run-status:\(id ?? "latest")") {
            do {
                return try await get(RunStatus?.self, "rpc/run_status", id.map { [("p_activity", $0)] } ?? [])
            } catch let error where Self.isMissing(error) {
                return nil
            }
        }
    }

    /// A ski day's runs and lifts, or nil when the server does not have the view
    /// yet: the app can be newer than the server, and the rest of the day is
    /// still true. Any other failure is one, as for every part of an activity.
    /// nil for anything but skiing. Chosen in here, not beside the `async let` (see `trainingWeek`).
    private func skiLegs(of activity: Activity) async throws -> [SkiLeg]? {
        guard activity.sport == "ski" else { return nil }
        return try await skiLegs(of: activity.id)
    }

    func skiLegs(of id: String) async throws -> [SkiLeg]? {
        do {
            return try await get([SkiLeg].self, "v_ski_legs", [
                ("select", "leg_index,kind,started_at,ended_at,vertical_m,distance_m,max_speed_mps,start_fraction,end_fraction"),
                ("activity_id", "eq.\(id)"), ("order", "leg_index.asc"),
            ])
        } catch let error where Self.isMissing(error) {
            return nil
        }
    }

    /// The ski days among them with the server's own figures, which know a climb
    /// from a lift. From a server without the view they stay as they are.
    func withSkiDays(_ activities: [Activity]) async throws -> [Activity] {
        let ids = activities.filter { $0.sport == "ski" }.map(\.id)
        guard !ids.isEmpty else { return activities }
        do {
            let rows = try await getByIds(ids) { ids in
                try await self.get([SkiTotals].self, "v_ski_days", [
                    ("select", "activity_id,descent_m,descent_source,ascent_m,ascent_source,runs,lifts,climbs,ski_s,lift_s,climb_s,max_speed_mps"),
                    ("activity_id", ids),
                ])
            }
            let days = Dictionary(rows.map { ($0.activityId, $0) }, uniquingKeysWith: { a, _ in a })
            return activities.map { a in
                var a = a
                a.ski = days[a.id]
                return a
            }
        } catch let error where Self.isMissing(error) {
            return activities
        }
    }

    /// The server has no such view or function: it is older than the app.
    static func isMissing(_ error: Error) -> Bool {
        guard case ReadError.refused(_, _, let code, _) = error else { return false }
        return code == "PGRST205" || code == "PGRST202" || code == "42P01"
    }

    public func wellness(since: String, weighedSince: String) async -> Cached<WellnessSnapshot>? {
        await cached("wellness", "mac:wellness") {
            async let signals = get([WellnessSignal].self, "v_wellness_signals", [
                ("select", "item,source,origin,attribution,today,recent_mean,recent_n,baseline_n,band_low,band_high,history_days,evaluable,position"),
            ])
            async let nights = get([WellnessNight].self, "wellness_daily", [
                ("select", "day,source,origin,resting_hr,hrv_overnight_ms,sleep_s"),
                ("day", "gte.\(since)"), ("order", "day.asc"),
            ])
            async let weighIns = get([WeighIn].self, "v_bodyweight", [
                ("select", "measured_at,weight_kg,origin"),
                // Newest first: a server's row limit may cut the oldest, never the latest.
                ("measured_at", "gte.\(weighedSince)"), ("order", "measured_at.desc"),
            ])
            return try await WellnessSnapshot(signals: signals, nights: nights, weighIns: weighIns)
        }
    }

    public func bodyContext(since: String) async -> Cached<BodyContext>? {
        await cached("body_context", "mac:body-context") {
            async let checkIns = pages([DayTags].self, "v_checkins_local", [
                ("select", "local_date,tags"), ("local_date", "gte.\(since)"), ("order", "recorded_at.asc,id.asc"),
            ])
            async let load = pages([DayLoad].self, "v_daily_session_load", [
                ("select", "local_date,sessions,rated_sessions,estimated_sessions,withheld_sessions,load_au,load_au_est"),
                ("local_date", "gte.\(since)"), ("order", "local_date.asc,modality.asc"),
            ])
            return try await BodyContext(checkIns: checkIns, load: load)
        }
    }

    /// The copies that do not count, of the activities that do.
    func copies(of ids: [String]) async throws -> [ActivityCopy] {
        try await getByIds(ids) { ids in
            try await self.get([ActivityCopy].self, "activities", [
                ("select", "id,duplicate_of,source,origin"), ("duplicate_of", ids), ("discarded_at", "is.null"),
            ])
        }
    }
}
