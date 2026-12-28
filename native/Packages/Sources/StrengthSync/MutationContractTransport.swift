// The upload worker's wire on the mutation contract (pwa/src/lib/
// mutationTransport.ts, ST-88 M2 step 5). The log does not change what it
// means: same order, same holding of another account's rows, same void held
// behind its replacement, same `classify` / `deadKind`. Only the wire does.
// Each entry becomes one envelope to `apply_mutation` under its wire id, and
// the server's answer becomes the `TransportError` the worker already reads:
//
//   accepted (or replayed)    -> nil (acked). A `log_set` whose prescription
//                                the server dropped (`prescription_dropped`)
//                                is rewritten locally with no prescription.
//   rejected(SQLSTATE)        -> that code, with PostgREST's status for it
//   rejected(mutation_id_reused) -> that code: dead, 'blocked'; Retry rotates
//                                the wire id (MutationLog.requeue)
//   rejected(named code)      -> that code, 422
//   retry(parent_missing)     -> that code: dead, 'blocked'; Retry once the
//                                parent lands. (The worker never sends a
//                                void before its replacement is acked, so a
//                                correction does not normally see this.)
//   retry(server fault)       -> that SQLSTATE, 500: dead, 'unknown'
//   retry(anything else)      -> retryable: stays pending, flush stops
//   unsupported, or no apply_mutation (PGRST202 / bare 404)
//                             -> HELD (TransportError.held): never dead, never
//                                a direct write. The worker keeps it in the log
//                                and asks again under the same wire id.
//   a transport error         -> passed through untouched (401 still refreshes)
//
// Native HOLDS `unsupported` (docs/rules/offline.md, "unsupported: the PWA
// falls back, native holds"; ST-184): the PWA's direct-write fallback is not
// ported, because native's table path is the one M5 revokes and it skips the
// checks a mutation function exists for. With nothing around it, the kill
// switch (docs/deploy.md, "A bad mutation") means "stop and wait" here.
//
// Writes with no mutation at all (check-ins, symptom episodes), and every
// write while this phone's Settings toggle has mutations off, go direct as
// they always have: that is the path, not a fallback from an answer. A plan
// edit or a rename never goes direct.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthStore

public final class MutationContractTransport: MutationTransport, @unchecked Sendable {
    let direct: PostgRESTTransport
    let log: MutationLog
    let enabled: @Sendable () -> Bool
    let client: [String: String]

    public init(direct: PostgRESTTransport, log: MutationLog, build: String, enabled: @escaping @Sendable () -> Bool) {
        self.direct = direct
        self.log = log
        self.enabled = enabled
        self.client = ["platform": "ios", "build": build]
    }

    public func refreshAuth() async throws -> Bool { try await direct.refreshAuth() }

    public func send(_ m: Mutation) async -> TransportError? {
        // A plan edit or a rename is sent only as a mutation, whatever the toggle says.
        guard enabled() || m.name.isMutationOnly,
              let envelope = MutationEnvelopes.envelope(for: m, replacementSetId: MutationEnvelopes.replacementSetId(for: m, in: log),
                                                        client: client),
              let body = try? JSONSerialization.data(withJSONObject: ["p_envelope": envelope], options: [.sortedKeys])
        else {
            if m.name.isMutationOnly {
                return TransportError(message: "This change could not be read back to send.", code: "invalid_args", status: 422)
            }
            return await direct.send(m)
        }

        var req = URLRequest(url: direct.config.url.appendingPathComponent("rest/v1/rpc/apply_mutation"))
        req.httpMethod = "POST"
        req.httpBody = body
        let (data, err) = await direct.perform(req, owner: m.ownerId)
        if let err {
            if err.code == "PGRST202" || (err.status == 404 && err.code == nil) { return .held(HeldAnswer(code: "no_contract")) }
            return err
        }
        guard let data, let r = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let status = r["status"] as? String
        else { return TransportError(message: "The server gave an answer this build can’t read", code: nil, status: nil) }
        if let id = r["mutation_id"] as? String, id.lowercased() != m.envelopeId.lowercased() {
            return TransportError(message: "The server answered about a different write", code: nil, status: nil)
        }
        return answer(m, status: status, code: r["code"] as? String, message: r["message"] as? String,
                      data: r["data"] as? [String: Any],
                      minVersion: (r["min_version"] as? NSNumber)?.intValue, maxVersion: (r["max_version"] as? NSNumber)?.intValue)
    }

    func answer(_ m: Mutation, status: String, code: String?, message: String?, data: [String: Any]?,
                minVersion: Int? = nil, maxVersion: Int? = nil) -> TransportError? {
        switch status {
        case "accepted":
            if m.name == .logSet, data?["prescription_dropped"] as? Bool == true, var s = try? m.decodeArgs(SetRow.self) {
                // As the direct path's fk-prescription repair: keep the set, drop the link.
                s.prescriptionId = nil
                if let bytes = try? jsonEncoder.encode(s) { try? log.replaceLandedArgs(m.mutationId, args: bytes) }
            }
            return nil
        case "unsupported":
            return .held(HeldAnswer(code: code ?? "unsupported", minVersion: minVersion, maxVersion: maxVersion))
        case "retry":
            if code == parentMissingCode {
                return TransportError(message: "This write’s session or set is not on the server yet", code: parentMissingCode, status: nil)
            }
            if isServerFaultCode(code) {
                return TransportError(message: message ?? "The server could not apply this write (\(code!))", code: code, status: 500)
            }
            return TransportError(message: message ?? "Try again later (\(code ?? "retry"))", code: nil, status: nil)
        default:
            let c = code ?? "rejected"
            if c == mutationIdReusedCode { return TransportError(message: message ?? c, code: c, status: nil) }
            return TransportError(message: message ?? c, code: c, status: statusForRejection(c))
        }
    }

}

/// PostgREST's HTTP status for a Postgres error class, so `deadKind` reads a
/// mutation's refusal the way it read the same refusal from a direct write.
public func statusForRejection(_ code: String) -> Int {
    if isServerFaultCode(code) { return 500 }
    if code == "42501" { return 403 }
    if code == "23503" || code == "23505" { return 409 }
    if code.range(of: #"^2[23][0-9A-Z]{3}$"#, options: .regularExpression) != nil { return 400 }
    return 422
}
