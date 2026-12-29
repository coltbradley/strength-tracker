// `RunningZonesWrites` over PostgREST, with the running plan's own rules for a
// refusal. `scripts/check-selects.mjs` checks the arguments.

import ErrorReports
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension PostgRESTAnalysisReads: RunningZonesWrites {
    private struct NewZones: Encodable {
        var sets: [ZoneEdit]
        var from: String
        enum CodingKeys: String, CodingKey { case sets = "p_sets", from = "p_starts_on" }
    }

    public func setZones(_ edits: [ZoneEdit], from day: String) async throws {
        try await writeZones(request("rpc/set_zone_sets", []), "POST", JSONEncoder().encode(NewZones(sets: edits, from: day)), name: "set_zone_sets")
    }

    private struct Answer: Encodable {
        var id: String
        var takes: Bool
        enum CodingKeys: String, CodingKey { case id = "p_id", takes = "p_takes" }
    }

    public func answerZoneProposal(id: String, takes: Bool) async throws {
        // The server's check: a suggestion that would leave no zones is refused with what to change.
        try await writeZones(request("rpc/answer_zone_proposal", []), "POST", JSONEncoder().encode(Answer(id: id, takes: takes)), name: "answer_zone_proposal")
    }

    private func writeZones(_ request: URLRequest, _ method: String, _ body: Data, name: String) async throws {
        var req = request
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let data: Data, status: Int
        do {
            (data, status) = try await planPost(req, method: method)
        } catch RunningPlanError.offline {
            throw ZoneWriteError("No connection. Your zones are as they were: try again when you are online.")
        } catch RunningPlanError.signedOut {
            throw ZoneWriteError("You are signed out. Sign in again, then save.")
        } catch RunningPlanError.refused(let why) {
            throw ZoneWriteError(why)
        }
        guard (200..<300).contains(status) else {
            let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], code = said?["code"] as? String
            reporter.report(ErrorEvents.deadMutation(name: name, code: code, status: status))
            throw ZoneWriteError(code == "23514" ? Self.planRefusal(said?["message"] as? String) : Self.planServerFault)
        }
    }
}
