// This person's answer to what the coach sends and who can read it
// (coach_consent, 20261224000000, ST-172): the port of
// pwa/src/lib/coachConsent.ts and CoachConsentSheet.tsx.
//
// The coach function is the boundary: without a yes it sends nothing. This
// decides which screen to show. "We could not ask" is neither yes nor no, and
// the answer is read each time the coach opens, never kept on the phone.
// The words and the version must match the web app's (scripts/coach-notice.test.mjs).

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum CoachConsent: Equatable, Sendable {
    /// Not read yet.
    case checking
    /// The read did not work: not an answer.
    case failed
    case unanswered, accepted, declined
}

/// The notice, word for word the web app's, except where to change the answer.
public enum CoachNotice {
    /// Which wording was answered (COACH_NOTICE_VERSION). An answer to an older one is asked again.
    public static let version = 1
    public static let title = "Before you use the coach"
    public static let intro = "The coach is Claude, an AI made by Anthropic. To answer you, the app sends Anthropic:"
    public static let sent = [
        "your messages, and any photos or files you attach",
        "your training: sets, plans, goals, bodyweight and runs",
        "your check-ins, notes and injuries, and any health answers you choose to share with it",
    ]
    public static let rest = [
        "When you save a check-in or a workout note, it reads that too, to remember things that matter later. GPS routes are not sent.",
        "The person who runs this app can read your messages and the coach’s answers. Other lifters can’t.",
        "If you say no, everything else works the same. You can change your answer here in Coach.",
    ]
    public static let accept = "Use the coach"
    public static let decline = "No thanks"

    public static let notSaved = "Couldn’t save your answer, so nothing changed. Try again."
    public static let notChecked = "Couldn’t check your coach setting. Try again."
    public static let checking = "Checking your coach setting…"
    public static let off = "You turned the coach off, so nothing is sent to it. Everything else works the same."
}

/// What the coach sheet shows.
public enum CoachScreen: Equatable, Sendable {
    case thread, notice, off

    /// `reviewing`: the person asked to read the notice again. When the operator
    /// has switched the coach off there is nothing to ask: the thread says why.
    public static func of(accessEnabled: Bool, consent: CoachConsent, reviewing: Bool) -> CoachScreen {
        guard accessEnabled else { return .thread }
        if reviewing { return .notice }
        switch consent {
        case .unanswered: return .notice
        case .declined: return .off
        // Saved answers stay readable while the setting is unknown; the composer does not open.
        case .checking, .failed, .accepted: return .thread
        }
    }

    public static func canSend(accessEnabled: Bool, consent: CoachConsent) -> Bool {
        accessEnabled && consent == .accepted
    }
}

struct CoachConsentRow: Decodable {
    var accepted: Bool
    var noticeVersion: Int
    enum CodingKeys: String, CodingKey { case accepted, noticeVersion = "notice_version" }

    /// No row, or an answer to an older notice, is not answered.
    static func answer(_ row: CoachConsentRow?) -> CoachConsent {
        guard let row, row.noticeVersion >= CoachNotice.version else { return .unanswered }
        return row.accepted ? .accepted : .declined
    }
}

struct CoachConsentService: Sendable {
    let config: SupabaseConfig
    let http: HTTPClient

    func read(userId: String) async -> CoachConsent {
        var req = request([URLQueryItem(name: "select", value: "accepted,notice_version"),
                           URLQueryItem(name: "user_id", value: "eq.\(userId)")])
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard case .response(let data, let status) = await http.send(req, owner: userId), (200..<300).contains(status),
              let rows = try? JSONDecoder().decode([CoachConsentRow].self, from: data)
        else { return .failed }
        return CoachConsentRow.answer(rows.first)
    }

    /// False when it did not save: nothing changes on screen.
    func save(userId: String, accepted: Bool) async -> Bool {
        var req = request([URLQueryItem(name: "on_conflict", value: "user_id")])
        req.httpMethod = "POST"
        req.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        let body: [String: Any] = ["user_id": userId, "accepted": accepted, "notice_version": CoachNotice.version]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard case .response(_, let status) = await http.send(req, owner: userId) else { return false }
        return (200..<300).contains(status)
    }

    private func request(_ query: [URLQueryItem]) -> URLRequest {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/coach_consent"), resolvingAgainstBaseURL: false)!
        comps.queryItems = query
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 12
        return req
    }
}

extension CoachClient {
    private var consentService: CoachConsentService {
        let session = self.session
        return CoachConsentService(config: config, http: HTTPClient(anonKey: config.anonKey, token: token,
                                                                    load: { try await session.data(for: $0) }))
    }

    public func consent(userId: String) async -> CoachConsent { await consentService.read(userId: userId) }

    public func saveConsent(userId: String, accepted: Bool) async -> Bool {
        await consentService.save(userId: userId, accepted: accepted)
    }

    /// What a refused turn means. A missing yes (403 with a consent code) is
    /// its own event: the server's sentence points at the web app, and this
    /// app has the screen.
    static func refusal(_ data: Data, status: Int) -> CoachEvent {
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        switch body?["code"] as? String {
        case "coach_consent_unanswered": return .consentNeeded(.unanswered)
        case "coach_consent_declined": return .consentNeeded(.declined)
        default: return .error(body?["error"] as? String ?? "The coach is unavailable (\(status)).")
        }
    }
}
