// The owner's own endurance-sync, which reads, checks and stores everything
// this phone fetched. The Swift side of supabase/functions/endurance-sync/
// mac.ts, whose routes are named after the Mac that used them first.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The server could not use a file: hold Garmin's summary in its place. `nonFit`
/// when nothing is wrong with it, only it is not a FIT.
struct UnreadableFile: Error, Equatable {
    var message: String
    var nonFit: Bool
}

struct IngestServer: Sendable {
    /// https://<project>/functions/v1/endurance-sync
    let url: URL
    let send: GarminHTTP

    /// Tell the server this phone is the one that syncs, as the signed-in
    /// person. It gets the token's SHA-256, never the token.
    func register(label: String, token: String, accessToken: String) async throws {
        var req = request("/phone")
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        _ = try await post(req, .object(["label": .string(label), "token_sha256": .string(Digest.sha256(token))]), "set-up")
    }

    /// Ends the whole connection, as the signed-in person.
    func disconnect(accessToken: String) async throws {
        var req = request("/disconnect")
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        _ = try await post(req, nil, "disconnect")
    }

    func op(_ name: String, _ fields: [String: JSON] = [:], token: String) async throws -> JSON {
        var req = request("/mac")
        req.setValue(token, forHTTPHeaderField: "x-ingest-token")
        return try await post(req, .object(fields.merging(["op": .string(name)]) { $1 }), name)
    }

    /// Garmin's download as it came. The server opens it.
    func file(_ bytes: Data, id: String, name: String?, token: String) async throws -> JSON {
        var req = request("/mac/file?id=\(queryValue(id))" + (name.map { "&name=\(queryValue($0))" } ?? ""))
        req.setValue(token, forHTTPHeaderField: "x-ingest-token")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.httpBody = bytes
        return try await post(req, nil, "activity \(id)")
    }

    private func request(_ path: String) -> URLRequest {
        var req = URLRequest(url: URL(string: url.absoluteString + path)!)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        return req
    }

    private func post(_ request: URLRequest, _ body: JSON?, _ what: String) async throws -> JSON {
        var req = request
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await answer(send, req, what)
        let status = response.statusCode, said = JSON.parse(data)
        if (200..<300).contains(status) { return said ?? .null }
        let message = said?["error"]?.string.map { String($0.prefix(300)) } ?? "HTTP \(status)"
        if status == 422, said?["parse_error"]?.bool == true {
            throw UnreadableFile(message: message, nonFit: said?["non_fit"] != nil)
        }
        throw GarminFailure(source: .server, message: "The app's server did not take \(what) (HTTP \(status)): \(message)", status: status,
                            retryable: status == 429 || status >= 500)
    }
}
