import Foundation
import Testing
@testable import StrengthSync

// The person's answer to what the coach sends (ST-172): coachConsent.ts and
// supabase/functions/coach/lib/consent.ts are the reference.

private let config = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")

private func service(_ s: Script) -> CoachConsentService {
    CoachConsentService(config: config, http: HTTPClient(anonKey: "anon", token: { "t" }, load: { try await s.load($0) },
                                                         wait: { _ in }))
}

@Suite struct CoachConsentTests {
    @Test func readsTheOwnersAnswer() async throws {
        let s = Script([(200, #"[{"accepted":true,"notice_version":1}]"#), (200, #"[{"accepted":false,"notice_version":1}]"#)])
        #expect(await service(s).read(userId: "u1") == .accepted)
        #expect(await service(s).read(userId: "u1") == .declined)
        let req = try #require(s.requests.last)
        #expect(req.url?.path == "/rest/v1/coach_consent")
        #expect(req.url?.query == "select=accepted,notice_version&user_id=eq.u1")
    }

    @Test func noRowOrAnOlderNoticeIsNotAnswered() async {
        let s = Script([(200, "[]"), (200, #"[{"accepted":true,"notice_version":0}]"#)])
        #expect(await service(s).read(userId: "u1") == .unanswered)
        #expect(await service(s).read(userId: "u1") == .unanswered)
    }

    @Test func aReadThatDidNotWorkIsNeitherYesNorNo() async {
        let s = Script([(-1, ""), (500, "{}"), (200, "<html>"), (200, #"[{"accepted":true}]"#)])
        for _ in 0..<4 { #expect(await service(s).read(userId: "u1") == .failed) }
    }

    @Test func savingIsTheWebAppsUpsert() async throws {
        let s = Script([(201, "")])
        #expect(await service(s).save(userId: "u1", accepted: false))
        let req = try #require(s.requests.last)
        #expect(req.httpMethod == "POST")
        #expect(req.url?.query == "on_conflict=user_id")
        #expect(req.value(forHTTPHeaderField: "Prefer") == "resolution=merge-duplicates,return=minimal")
        let data = try #require(req.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(body.keys) == ["user_id", "accepted", "notice_version"])
        #expect(body["user_id"] as? String == "u1")
        #expect(body["accepted"] as? Bool == false)
        #expect(body["notice_version"] as? Int == CoachNotice.version)
    }

    @Test func anAnswerThatDidNotSaveSaysSo() async {
        let s = Script([(-1, ""), (403, #"{"code":"42501","message":"denied"}"#)])
        #expect(await service(s).save(userId: "u1", accepted: true) == false)
        #expect(await service(s).save(userId: "u1", accepted: true) == false)
    }

    @Test func onlyAYesOpensTheComposer() {
        for c in [CoachConsent.checking, .failed, .unanswered, .declined] {
            #expect(!CoachScreen.canSend(accessEnabled: true, consent: c))
        }
        #expect(CoachScreen.canSend(accessEnabled: true, consent: .accepted))
        #expect(!CoachScreen.canSend(accessEnabled: false, consent: .accepted))
    }

    @Test func whichScreenShows() {
        func screen(_ c: CoachConsent, access: Bool = true, reviewing: Bool = false) -> CoachScreen {
            CoachScreen.of(accessEnabled: access, consent: c, reviewing: reviewing)
        }
        #expect(screen(.unanswered) == .notice)
        #expect(screen(.declined) == .off)
        #expect(screen(.accepted) == .thread)
        #expect(screen(.failed) == .thread)
        #expect(screen(.accepted, reviewing: true) == .notice)
        #expect(screen(.declined, reviewing: true) == .notice)
        // Switched off by the operator: nothing to ask, the reason shows instead.
        #expect(screen(.unanswered, access: false) == .thread)
    }

    @Test func aTurnRefusedForConsentIsNotAPlainError() {
        func refusal(_ body: String, _ status: Int = 403) -> CoachEvent {
            CoachClient.refusal(Data(body.utf8), status: status)
        }
        #expect(refusal(#"{"error":"open the web app","code":"coach_consent_unanswered"}"#) == .consentNeeded(.unanswered))
        #expect(refusal(#"{"error":"open the web app","code":"coach_consent_declined"}"#) == .consentNeeded(.declined))
        #expect(refusal(#"{"error":"Switched off for you."}"#) == .error("Switched off for you."))
        #expect(refusal("<html>", 502) == .error("The coach is unavailable (502)."))
    }
}
