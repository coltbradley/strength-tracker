// The one HTTP path for reads and writes: the bearer token, the clock-skew
// retry (ST-114, port of pwa/src/lib/clockSkew.ts), and the mapping from
// auth-library errors to "no answer" vs "signed out".

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthStore
import Supabase

/// A 401 "JWT issued at future": Auth and PostgREST disagree about the clock.
/// Not "the token is bad": refreshing mints an even newer iat and makes it
/// worse, so it must never reach the auth path. Waiting a moment fixes it.
public func isClockSkew(message: String, status: Int?) -> Bool {
    if let status, status != 401 { return false }
    return message.range(of: #"issued at future|used before issued|iat.*future"#,
                         options: [.regularExpression, .caseInsensitive]) != nil
}

public let clockSkewRetryDelay: Duration = .milliseconds(1500)

/// What getting a bearer token can end in.
enum TokenFailure: Error {
    /// No stored session: really signed out. The server would answer 401.
    case signedOut(String)
    /// We never found out (network, 5xx, 429, an undecodable gateway page).
    case noAnswer(String)
}

/// Only `.sessionMissing` means signed out. supabase-swift throws `.api` for
/// every non-2xx from Auth (a 502, a 429), and those are not answers.
func classifyTokenError(_ error: Error) -> TokenFailure {
    if case AuthError.sessionMissing = error { return .signedOut(error.localizedDescription) }
    return .noAnswer(error.localizedDescription)
}

struct HTTPClient: Sendable {
    typealias Load = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    typealias Token = @Sendable () async throws -> String
    typealias Wait = @Sendable (Duration) async -> Void

    let anonKey: String
    let token: Token
    let load: Load
    let wait: Wait

    init(anonKey: String, token: @escaping Token, load: @escaping Load,
         wait: @escaping Wait = { try? await Task.sleep(for: $0) }) {
        self.anonKey = anonKey
        self.token = token
        self.load = load
        self.wait = wait
    }

    enum Outcome {
        case response(Data, Int)
        case token(TokenFailure)
        case network(String)
        /// The bearer token belongs to another account than the write's owner
        /// (its `sub`): nothing was sent.
        case otherAccount(String)
    }

    /// Sends once; a clock-skew 401 is retried ONCE after a short wait. A
    /// second skew answer is returned as-is (retryable to the worker, never auth).
    ///
    /// `owner`: the account a queued write belongs to. The worker checks the
    /// live identity before each send, but the token is read here, later; if
    /// the session flipped in between, one account's write would go out with
    /// another's token and be stamped as them, on an append-only table (audit
    /// A-7). So the token's own `sub` is compared at the moment it is used, and
    /// a mismatch sends nothing. A token that is not a readable JWT is left to
    /// the server, which cannot authenticate it as anyone.
    func send(_ request: URLRequest, owner: String? = nil) async -> Outcome {
        let isRead = (request.httpMethod ?? "GET") == "GET"
        if !isRead { Unsettled.mark() }
        let outcome = await exchange(request, owner)
        if isRead, case .response(_, let status) = outcome, (200..<300).contains(status) { return outcome }
        Unsettled.mark()
        return outcome
    }

    private func exchange(_ request: URLRequest, _ owner: String?) async -> Outcome {
        var req = request
        req.setValue(anonKey, forHTTPHeaderField: "apikey")
        if req.httpBody != nil { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for attempt in 0..<2 {
            do {
                let bearer = try await token()
                if let owner, let sub = jwtSubject(bearer), sub.lowercased() != owner.lowercased() {
                    return .otherAccount(sub)
                }
                req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            } catch let e as URLError {
                return .network(e.localizedDescription)
            } catch {
                return .token(classifyTokenError(error))
            }
            let data: Data, response: URLResponse
            do {
                (data, response) = try await load(req)
            } catch {
                return .network(error.localizedDescription)
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if attempt == 0, status == 401, isClockSkew(message: String(decoding: data, as: UTF8.self), status: 401) {
                await wait(clockSkewRetryDelay)
                continue
            }
            return .response(data, status)
        }
        return .network("unreachable")
    }
}

/// The `sub` claim of a JWT (its account id), or nil when the token is not a
/// readable JWT. Decoding only: the server verifies the signature.
public func jwtSubject(_ token: String) -> String? {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return nil }
    var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
    guard let data = Data(base64Encoded: payload),
          let claims = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return nil }
    return claims["sub"] as? String
}

/// A queued write refused before sending because the live token is another
/// account's (A-7). Retryable: the worker's next pass holds it for its owner.
public let otherAccountCode = "other_account"

/// PostgREST's error body: {code, message, ...}.
func postgrestError(_ data: Data, status: Int) -> (code: String?, message: String) {
    let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    let code = (body?["code"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    let message = body?["message"] as? String ?? HTTPURLResponse.localizedString(forStatusCode: status)
    return (code, message)
}
