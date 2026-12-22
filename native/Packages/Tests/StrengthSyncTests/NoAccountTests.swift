import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import Supabase
import StrengthSync

// Invite-only sign-in (ST-173): the two refusals, matched on the auth error's
// code, never its message.

private func apiError(_ code: String, message: String = "Signups not allowed") -> AuthError {
    let url = URL(string: "https://example.supabase.co/auth/v1/otp")!
    return .api(message: message, errorCode: ErrorCode(code), underlyingData: Data(),
                underlyingResponse: HTTPURLResponse(url: url, statusCode: 422, httpVersion: nil, headerFields: nil)!)
}

@Suite struct NoAccountTests {
    @Test func otpDisabledIsNoAccountForThisEmail() {
        #expect(NoAccount.from(apiError("otp_disabled", message: "Signups not allowed for otp")) == .unknown)
    }

    @Test func signupDisabledIsAnInviteNotYetAccepted() {
        #expect(NoAccount.from(apiError("signup_disabled", message: "Signups not allowed for this instance")) == .unaccepted)
    }

    @Test func everythingElseIsAnError() {
        // The message alone never decides: a matching message with another code is an error.
        #expect(NoAccount.from(apiError("over_email_send_rate_limit", message: "Signups not allowed for otp")) == nil)
        #expect(NoAccount.from(AuthError.sessionMissing) == nil)
        #expect(NoAccount.from(URLError(.notConnectedToInternet)) == nil)
    }

    @Test func theMessagesNameTheEmailAndSayWhatToDo() {
        #expect(NoAccount.unknown.message(email: "a@b.co")
            == "There’s no account for a@b.co. Strength Log is invite-only, so check the address for a typo, or ask whoever runs the app for an invite.")
        #expect(NoAccount.unaccepted.message(email: "a@b.co").hasPrefix("a@b.co has an invite that hasn’t been accepted yet."))
    }
}
