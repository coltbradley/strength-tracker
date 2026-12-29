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
            guard let run = run.first else { return FinishedRun() }
            // How hard it was is more than was asked: without it the match still stands.
            struct Channel: Decodable, Sendable { var channel: String; var sample_count: Int }
            struct Said: Decodable, Sendable { var hr_source: String? }
            async let zones = get([HRZoneTime].self, "rpc/activity_hr_zone_time", [("p_activity", run.id)])
            async let channels = get([Channel].self, "activity_streams", [("select", "channel,sample_count"), ("activity_id", "eq.\(run.id)"), ("channel", "in.(rr,gct_balance)")])
            async let said = get([Said].self, "v_activity_annotations", [("select", "hr_source"), ("activity_id", "eq.\(run.id)"), ("limit", "1")])
            var out = FinishedRun(activity: run, matchedBy: match.matched_by)
            guard let time = try? await zones, let has = try? await channels, let source = try? await said else { return out }
            out.zones = time.first
            out.hrSource = source.first?.hr_source
            out.hasBeats = has.contains { $0.channel == "rr" && $0.sample_count > 0 }
            out.hasBalance = has.contains { $0.channel == "gct_balance" && $0.sample_count > 0 }
            return out
        }
    }
}
