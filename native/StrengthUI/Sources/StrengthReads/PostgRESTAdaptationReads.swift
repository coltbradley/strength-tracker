// `AdaptationReads` over PostgREST: the view, and the owner's own answer as
// pwa/src/lib/adaptationProposals.ts gives it. The database stamps the time,
// takes the answer from nobody else, and refuses a yes to a window that is over.

import ErrorReports
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension PostgRESTAnalysisReads: AdaptationReads {
    public func adaptations() async -> Cached<[Adaptation]>? {
        await cached("adaptations", "phone:adaptations") {
            try await get([Adaptation].self, "v_adaptation_proposals", [
                ("select", "proposal_id,kind,modality,exercise_id,starts_on,ends_on,change,explanation,evidence,guardrail"),
                ("user_id", "eq.\(try await userId())"), ("stale", "is.false"), ("order", "starts_on.asc,proposal_id.asc"),
            ])
        }
    }

    public func decideAdaptation(id: String, accept: Bool) async throws {
        var req = request("adaptation_proposals", [
            ("select", "id"), ("id", "eq.\(id)"), ("confirmed_at", "is.null"), ("dismissed_at", "is.null"),
        ])
        req.httpBody = try JSONEncoder().encode([accept ? "confirmed_at" : "dismissed_at": Self.iso(now())])
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let (data, status) = try await planPost(req, method: "PATCH")
        guard (200..<300).contains(status) else {
            let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            reporter.report(ErrorEvents.deadMutation(name: "decide_adaptation", code: said?["code"] as? String, status: status))
            throw RunningPlanError.refused(Self.planRefusal(said?["message"] as? String))
        }
        // Not theirs, or answered already, is no rows and not an error.
        guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [Any], !rows.isEmpty else {
            throw RunningPlanError.refused("This no longer waits for an answer.")
        }
    }
}
