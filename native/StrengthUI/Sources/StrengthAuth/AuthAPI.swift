// The four Supabase Auth calls the Mac makes, as raw HTTP over the same
// `HTTPSend` the reads use, so they are tested on Linux with a stub. The
// design is the iPhone's (`AppModel.sendCode`/`verify`, `NoAccount`, draft PR
// #240), which makes the same calls through supabase-swift.
//
// Nothing here creates an account: `create_user` is always false.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthReads

/// Invite-only sign-in (ST-173): the two answers for an email the server will
/// not sign in, matched on the error's code, never its message. Same cases and
/// words as the iPhone's `NoAccount` and the PWA's Login.tsx.
public enum NoAccount: Error, Equatable, Sendable {
    /// No account has this email.
    case unknown
    /// Invited, but the invite has not been accepted.
    case unaccepted

    static func from(errorCode: String?) -> NoAccount? {
        switch errorCode {
        case "otp_disabled": .unknown
        case "signup_disabled": .unaccepted
        default: nil
        }
    }

    public func message(email: String) -> String {
        switch self {
        case .unknown:
            "There’s no account for \(email). Strength Log is invite-only, so check the address for a typo, or ask whoever runs the app for an invite."
        case .unaccepted:
            "\(email) has an invite that hasn’t been accepted yet. Tap the link in the invite email, then come back here for a code. Can’t find it? Ask for a new invite."
        }
    }
}

public enum AuthFailure: Error, Equatable, Sendable {
    /// Nothing came back.
    case noAnswer
    case noAccount(NoAccount)
    /// The server gives one answer for a wrong code and an expired one.
    case badCode
    case tooManyRequests
    /// The stored session is over: revoked, replaced or deleted.
    case sessionEnded
    /// Any other answer, a server fault included.
    case refused(String)
    /// Signed in, but the Keychain would not keep it.
    case notSaved(String)

    public func message(email: String) -> String {
        switch self {
        case .noAnswer: "The server could not be reached. Check your connection and try again."
        case .noAccount(let why): why.message(email: email)
        case .badCode: "That code is wrong or has expired. Use the newest email, or send another code."
        case .tooManyRequests: "Too many tries for now. Wait a minute, then try again."
        case .sessionEnded: "You’ve been signed out. Sign in again."
        case .refused(let message): "The server refused: \(message)"
        case .notSaved(let message): "Your sign-in could not be saved in this Mac’s Keychain (\(message)). Send another code to try again."
        }
    }
}

/// One signed-in session, as it is kept in the Keychain.
struct StoredSession: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userId: String
    var email: String?
}

struct AuthAPI: Sendable {
    let config: PostgRESTConfig
    let send: HTTPSend
    let now: @Sendable () -> Date

    /// Emails a six-digit code to an existing account.
    func sendCode(email: String) async throws {
        struct Body: Encodable { var email: String; var create_user = false }
        let data = try await post("otp", Body(email: email))
        // A captive portal answers 200 with a page; that is not "sent".
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else { throw Self.unreadable }
    }

    func verify(email: String, code: String) async throws -> StoredSession {
        struct Body: Encodable { var type = "email"; var email: String; var token: String }
        return try session(await post("verify", Body(email: email, token: code)))
    }

    func refresh(_ refreshToken: String) async throws -> StoredSession {
        struct Body: Encodable { var refresh_token: String }
        return try session(await post("token", query: "grant_type=refresh_token", Body(refresh_token: refreshToken)))
    }

    /// Ends this session on the server and leaves the account's others.
    func logout(_ accessToken: String) async throws {
        struct Body: Encodable {}
        _ = try await post("logout", query: "scope=local", bearer: accessToken, Body())
    }

    // MARK: Plumbing

    static let unreadable = AuthFailure.refused("unreadable answer from the sign-in server")

    /// Error codes that end the stored session. Everything else, a 429, a 5xx,
    /// a bad key or an unknown code, says nothing about it.
    static let endedCodes: Set<String> = [
        "refresh_token_not_found", "refresh_token_already_used", "session_not_found", "session_expired",
        "user_not_found", "user_banned", "invalid_grant",
    ]

    private func post(_ path: String, query: String? = nil, bearer: String? = nil, _ body: some Encodable) async throws -> Data {
        var url = URLComponents(url: config.url.appendingPathComponent("auth/v1/\(path)"), resolvingAgainstBaseURL: false)!
        url.percentEncodedQuery = query
        var req = URLRequest(url: url.url!)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONEncoder().encode(body)
        let data: Data, status: Int
        do {
            (data, status) = try await send(req)
        } catch {
            throw AuthFailure.noAnswer
        }
        guard (200..<300).contains(status) else { throw Self.failure(data, status) }
        return data
    }

    static func failure(_ data: Data, _ status: Int) -> AuthFailure {
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        // `error_code` beside a numeric `code`, or `code` alone in the newer
        // API version; `error` is the OAuth form.
        let code = body?["error_code"] as? String ?? body?["code"] as? String ?? body?["error"] as? String
        if let why = NoAccount.from(errorCode: code) { return .noAccount(why) }
        if code == "otp_expired" { return .badCode }
        if status == 429 { return .tooManyRequests }
        if (400..<500).contains(status), let code, endedCodes.contains(code) { return .sessionEnded }
        return .refused(body?["msg"] as? String ?? body?["message"] as? String ?? body?["error_description"] as? String ?? "HTTP \(status)")
    }

    private func session(_ data: Data) throws -> StoredSession {
        struct Answer: Decodable {
            struct User: Decodable { var id: String; var email: String? }
            var access_token: String
            var refresh_token: String
            var expires_in: Double
            var user: User
        }
        guard let a = try? JSONDecoder().decode(Answer.self, from: data) else { throw Self.unreadable }
        // From `expires_in` and this Mac's clock, not the server's `expires_at`:
        // a Mac whose clock is wrong still counts the right number of seconds.
        return StoredSession(accessToken: a.access_token, refreshToken: a.refresh_token,
                             expiresAt: now().addingTimeInterval(a.expires_in),
                             userId: a.user.id.lowercased(), email: a.user.email)
    }
}
