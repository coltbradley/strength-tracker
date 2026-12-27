// `PlannedRunReads` over PostgREST.

import Foundation

extension PostgRESTAnalysisReads: PlannedRunReads {
    public func finishedRun(for id: String) async -> Cached<FinishedRun>? {
        await cached("planned_run_match", "mac:planned-run:\(planEpoch()):\(id)") {
            struct Match: Decodable, Sendable { var activity_id: String; var matched_by: String }
            let match = try await get([Match].self, "v_planned_run_matches", [
                ("select", "activity_id,matched_by"), ("planned_effort_id", "eq.\(id)"), ("limit", "1"),
            ])
            guard let match = match.first else { return FinishedRun() }
            let run = try await get([Activity].self, "v_live_activities", [
                ("select", "id,sport,name,started_at,elapsed_s,moving_s,distance_m,ascent_m,descent_m,avg_hr,max_hr,avg_power_w,power_source,perceived_rpe,rpe_recorded_at,source,origin,source_device"),
                ("id", "eq.\(match.activity_id)"), ("limit", "1"),
            ])
            return run.first.map { FinishedRun(activity: $0, matchedBy: match.matched_by) } ?? FinishedRun()
        }
    }
}
