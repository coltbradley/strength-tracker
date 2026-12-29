// `RaceReads` over PostgREST: the same client, token, cache and error rules as
// the other reads. `scripts/check-selects.mjs` checks every select list here
// against the migrated schema.

import ErrorReports
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension PostgRESTAnalysisReads: RaceReads {
    public func races() async -> Cached<[RaceEntry]>? {
        await cached("races", "races") {
            async let written = pages([RaceDebrief].self, "v_race_debriefs", [
                ("select", "event_id,outcome,finish_s,place_overall,place_category,category,stopped_at_km,splits,conditions,temperature_c,problems,lessons"),
                ("order", "event_on.desc,event_id.asc"),
            ])
            let events = try await pages([RaceEvent].self, "events", [
                ("select", "id,name,event_on,priority,distance_km,ascent_m,descent_m,terrain,notes,goal_time_s,activity_id"),
                ("kind", "eq.race"), ("discarded_at", "is.null"), ("order", "event_on.asc,id.asc"),
            ])
            let runs = try await countedRuns(of: Set(events.compactMap(\.activityId)).sorted())
            let debriefs = Dictionary(try await written.map { ($0.eventId, $0) }, uniquingKeysWith: { a, _ in a })
            return events.map { RaceEntry(event: $0, debrief: debriefs[$0.id], run: $0.activityId.flatMap { runs[$0] }) }
        }
    }

    /// The run that counts for each linked one. A better copy may have replaced
    /// it since, which is how the server's own race views read the link.
    private func countedRuns(of linked: [String]) async throws -> [String: Activity] {
        struct Link: Decodable {
            var id: String
            var duplicate_of: String?
        }
        let links = try await getByIds(linked) { ids in
            try await self.get([Link].self, "activities", [("select", "id,duplicate_of"), ("id", ids)])
        }
        let runs = try await getByIds(Set(links.map { $0.duplicate_of ?? $0.id }).sorted()) { ids in
            try await self.get([Activity].self, "v_live_activities", [
                ("select", "id,sport,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,source,origin"), ("id", ids),
            ])
        }
        let counted = Dictionary(runs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(links.compactMap { l in counted[l.duplicate_of ?? l.id].map { (l.id, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    public func raceRecord(id: String) async -> Cached<RaceRecord>? {
        await cached("race_record", "race:\(id)") {
            async let plans = get([RacePlan].self, "race_plans", [
                ("select", "pacing,notes"), ("event_id", "eq.\(id)"), ("superseded_at", "is.null"), ("limit", "1"),
            ])
            async let laps = pages([RaceLap].self, "v_race_lap_splits", [
                ("select", "lap_index,lap_elapsed_s,lap_distance_m,lap_ascent_m,lap_descent_m,lap_avg_hr,cumulative_elapsed_s,cumulative_distance_m"),
                ("event_id", "eq.\(id)"), ("order", "lap_index.asc"),
            ])
            return try await RaceRecord(plan: plans.first, laps: laps)
        }
    }

    public func raceRunInQuestion(id: String) async -> Cached<RaceBuild?>? {
        await cached("race_run", "race-run:\(id)") {
            let rows = try await get([Activity].self, "v_live_activities", [
                ("select", "id,sport,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,source,origin"), ("id", "eq.\(id)"), ("limit", "1"),
            ])
            guard let run = rows.first else { return nil }
            let day = String(run.startedAt.prefix(10))
            let near = try await runs(before: day, to: day)
            return RaceBuild(day: day, run: run, before: near.filter { $0.startedAt < run.startedAt })
        }
    }

    /// The runs that started before `end` (UTC), as far back as a build reaches from `day`.
    private func runs(before end: String, to day: String) async throws -> [Activity] {
        // A day over at each end, so a zone away from UTC loses none.
        try await pages([Activity].self, "v_live_activities", [
            ("select", "id,sport,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,source,origin"),
            ("sport", "in.(run,trail_run,treadmill_run,track)"), ("started_at", "gte.\(Self.day(day, minus: 7 * RaceBuild.weeks))T00:00:00Z"),
            ("started_at", "lt.\(end)T23:59:59Z"), ("order", "started_at.desc,id.desc"),
        ])
    }

    public func longestRuns() async -> Cached<[Activity]>? {
        await cached("longest_runs", "longest-runs") {
            try await get([Activity].self, "v_live_activities", [
                ("select", "id,sport,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,source,origin"),
                ("sport", "in.(run,trail_run,track)"), ("distance_m", "not.is.null"), ("order", "distance_m.desc,id.asc"), ("limit", "3"),
            ])
        }
    }

    /// Kept with the plan's other answers: a plan confirmed or withdrawn since
    /// leaves this one behind (`planEpoch`).
    public func raceRuns(from: String, to: String) async -> Cached<[PlannedRun]>? {
        await cached("race_runs", "race-runs:\(planEpoch()):\(to)") { try await plannedRuns(from: from, to: to) }
    }
}

extension PostgRESTAnalysisReads: RaceWrites {
    /// The table's own rules decide whose it is: it is the signed-in
    /// athlete's by default, and no other's row can be reached.
    private struct NewRace: Encodable {
        var race: RaceEvent
        func encode(to encoder: Encoder) throws {
            enum Key: String, CodingKey { case kind }
            try race.encode(to: encoder)
            var c = encoder.container(keyedBy: Key.self)
            try c.encode("race", forKey: .kind)
        }
    }

    private struct ChangedRace: Encodable {
        var race: RaceEvent, was: RaceEvent?
        func encode(to encoder: Encoder) throws { try race.encode(to: encoder, unlike: was) }
    }

    public func saveRace(_ race: RaceEvent, was: RaceEvent?, isNew: Bool) async throws {
        var was = was
        if isNew {
            let made = try await writeRace([], "POST", JSONEncoder().encode(NewRace(race: race)), "resolution=ignore-duplicates,return=representation")
            if made { return }
            // An earlier try landed unseen. What was changed since goes on top.
            was = nil
        }
        if race == was { return }
        guard try await writeRace(Self.liveRace(race.id), "PATCH", JSONEncoder().encode(ChangedRace(race: race, was: was)), "return=representation") else {
            throw RaceWriteError("This race was taken away somewhere else.")
        }
    }

    public func removeRace(id: String) async throws {
        _ = try await writeRace(Self.liveRace(id), "PATCH", JSONEncoder().encode(["discarded_at": Self.iso(now())]), "return=representation")
    }

    private static func liveRace(_ id: String) -> [(String, String)] {
        [("id", "eq.\(id)"), ("kind", "eq.race"), ("discarded_at", "is.null")]
    }

    /// Whether a row was written. Not theirs, or not there, is none and not an error.
    private func writeRace(_ filters: [(String, String)], _ method: String, _ body: Data, _ prefer: String) async throws -> Bool {
        var req = request("events", [("select", "id")] + filters)
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(prefer, forHTTPHeaderField: "Prefer")
        let data: Data, status: Int
        do {
            (data, status) = try await planPost(req, method: method)
        } catch RunningPlanError.offline {
            throw RaceWriteError("No connection. Nothing you typed is lost: try again when you are online.")
        } catch RunningPlanError.signedOut {
            throw RaceWriteError("You are signed out. Sign in again, then save.")
        } catch RunningPlanError.refused(let why) {
            throw RaceWriteError(why)
        }
        guard (200..<300).contains(status) else {
            let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], code = said?["code"] as? String
            reporter.report(ErrorEvents.deadMutation(name: "save_race", code: code, status: status))
            throw RaceWriteError(["23514", "22003", "22P02", "22007", "22008"].contains(code) ? "The server does not take one of these values." : Self.planServerFault)
        }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [Any])?.isEmpty == false
    }
}
