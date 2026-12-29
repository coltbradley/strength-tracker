// `RunningZonesReads` over PostgREST: the same client, token, cache and error
// rules as the other reads. One part refused serves the whole saved answer, so
// zones are never shown beside thresholds from another day.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension PostgRESTAnalysisReads: RunningZonesReads {
    public func runningZones() async -> Cached<RunningZones>? {
        await cached("running_zones", "mac:running-zones") {
            let user = try await userId()
            async let zones = get(AthleteZones.self, "rpc/zone_set_zones", [("p_user", user)])
            async let anchors = get([ZoneAnchor].self, "v_zone_sets", [
                ("select", "zone_set_id,anchor,method,confidence,value,d_prime_m,w_prime_j,power_source,in_use,measured_on,age_days,longest_gap_days,stale,stale_reason,note,proposed_by,confirmed_at"),
            ])
            async let proposals = get([ZoneProposal].self, "v_zone_set_proposals", [
                ("select", "zone_set_id,anchor,method,confidence,value,d_prime_m,w_prime_j,power_source,measured_on,note,proposed_by,proposed_at,current_value,current_measured_on"),
                ("order", "proposed_at.desc,zone_set_id.asc"),
            ])
            async let timeline = get([ZoneChange].self, "rpc/zone_set_timeline", [("p_user", user)])
            async let opinions = get(ThresholdOpinions.self, "rpc/threshold_opinions", [("p_user", user)])
            return try await RunningZones(zones: zones, anchors: anchors, proposals: proposals, timeline: timeline, opinions: opinions)
        }
    }
}
