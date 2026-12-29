// `RunningZonesReads` over PostgREST: the same client, token, cache and error
// rules as the other reads. One part refused serves the whole saved answer, so
// zones are never shown beside thresholds from another day.

import ErrorReports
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
            return try await RunningZones(zones: zones, anchors: anchors, proposals: proposals)
        }
    }

    /// The row's guard decides: only its own athlete, only once (20261208161000).
    public func answerZoneProposal(id: String, isConfirmed: Bool) async throws(ZoneAnswerError) {
        var req = request("zone_sets", [("select", "id"), ("id", "eq.\(id)"), ("confirmed_at", "is.null"), ("dismissed_at", "is.null")])
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let data: Data, status: Int
        do {
            req.httpBody = try JSONEncoder().encode([isConfirmed ? "confirmed_at" : "dismissed_at": Self.iso(now())])
            (data, status) = try await planPost(req, method: "PATCH")
        } catch RunningPlanError.offline {
            throw ZoneAnswerError("No connection. Try again when you are online.")
        } catch RunningPlanError.signedOut {
            throw ZoneAnswerError("You are signed out. Sign in again, then answer.")
        } catch {
            throw ZoneAnswerError(Self.planServerFault)
        }
        guard (200..<300).contains(status) else {
            let code = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["code"] as? String
            reporter.report(ErrorEvents.deadMutation(name: "answer_zone_proposal", code: code, status: status))
            throw ZoneAnswerError(Self.planServerFault)
        }
        guard ((try? JSONSerialization.jsonObject(with: data)) as? [Any])?.isEmpty == false else {
            throw ZoneAnswerError("This proposal was already answered, or taken back.")
        }
    }
}
