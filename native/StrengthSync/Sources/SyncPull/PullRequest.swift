// One `sync_pull` request, and what each kind of answer means (contract
// sections 1 and 7; docs/rules/offline.md, "no answer vs no").

import Foundation
import StrengthReads
import SyncedStore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a pull stopped. The rows already here stay, and the next pull goes on
/// from the last page that was saved.
public enum PullFailure: Error, Equatable, Sendable {
    /// Nothing came back: offline.
    case noAnswer
    /// The server would not take the token, or there is none. Not a sign-out:
    /// only the sign-in server ends a session.
    case unauthorized(String)
    /// The server answered no, or answered something that is not a page.
    case refused(Refusal)
    /// The token, or the answer, is another account's. Nothing was saved.
    case otherAccount
    /// The page came and this device could not save it (a full disk).
    case notSaved(String)
    /// `stop()` was called.
    case stopped
    /// `mayContinue` said no, between two pages. The next `pull()` goes on from
    /// the last saved one.
    case paused

    public struct Refusal: Equatable, Sendable {
        public var message: String
        public var status: Int?
        public var code: String?
        /// The same request may get another answer later (a 5xx, a 429).
        public var isTransient = false
        var undecodable = false
    }
}

struct PullRequest: Sendable {
    let config: PostgRESTConfig
    /// The account the store belongs to; the token must be this one's.
    let owner: String
    let accessToken: @Sendable () async throws -> String
    let send: HTTPSend
    let sleep: @Sendable (Duration) async throws -> Void
    let skewDelay: Duration

    func page(cursor: String, limit: Int, streams: [String]) async throws -> PullPage {
        var req = URLRequest(url: config.url.appendingPathComponent("rest/v1/rpc/sync_pull"))
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The cursor goes in as the text it came as.
        let names = String(decoding: try JSONEncoder().encode(streams), as: UTF8.self)
        req.httpBody = Data(#"{"p_cursor":\#(cursor),"p_limit":\#(limit),"p_streams":\#(names)}"#.utf8)

        var (data, status) = try await answer(req)
        if status == 401, PostgRESTAnalysisReads.isClockSkew(data) {
            // As in the other reads (ST-114): waiting fixes it, a new token would not.
            do { try await sleep(skewDelay) } catch { throw PullFailure.stopped }
            (data, status) = try await answer(req)
        }
        guard (200..<300).contains(status) else { throw Self.failure(data, status) }
        do {
            return try PullPage(data)
        } catch {
            throw PullFailure.refused(.init(message: "unreadable page: \((error as? UnreadablePage)?.message ?? "")",
                                            status: status, undecodable: true))
        }
    }

    private func answer(_ request: URLRequest) async throws -> (Data, Int) {
        let token = try await currentToken()
        // One account's rows must never be asked for with another's token (the
        // session can flip between two pages). A token that is not a readable
        // JWT is left to the server.
        if let subject = PostgRESTAnalysisReads.subject(ofToken: token), subject.lowercased() != owner {
            throw PullFailure.otherAccount
        }
        var req = request
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            return try await send(req)
        } catch {
            throw Task.isCancelled ? PullFailure.stopped : .noAnswer
        }
    }

    private func currentToken() async throws -> String {
        do {
            return try await accessToken()
        } catch {
            if Task.isCancelled { throw PullFailure.stopped }
            switch error {
            case is URLError, TokenUnavailable.noAnswer: throw PullFailure.noAnswer
            case TokenUnavailable.refused(let message): throw PullFailure.refused(.init(message: message))
            default: throw PullFailure.unauthorized("not signed in")
            }
        }
    }

    static func failure(_ body: Data, _ status: Int) -> PullFailure {
        struct Problem: Decodable { var code: String?; var message: String? }
        let said = try? JSONDecoder().decode(Problem.self, from: body)
        let message = said?.message ?? "HTTP \(status)"
        // 28000: no signed-in user. 42501: this role may not pull (anon).
        if status == 401 || said?.code == "28000" || said?.code == "42501" { return .unauthorized(message) }
        return .refused(.init(message: message, status: status, code: said?.code,
                              isTransient: status >= 500 || status == 429 || status == 408))
    }
}
