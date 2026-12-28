// Invite-only sign-in (ST-173): the app never creates an account
// (`shouldCreateUser: false`), so the auth server answers a code request for
// an email it will not sign in with one of two codes. Port of Login.tsx
// `noAccount`; both codes were read off a local GoTrue v2.186:
//
//   otp_disabled    ("Signups not allowed for otp", 422): no account has this
//                   email. A typo in an invited person's address gets it too.
//   signup_disabled ("Signups not allowed for this instance", 422): the
//                   account exists but was never confirmed, an invite nobody
//                   has accepted yet, with sign-up off for the project.
//
// Matched on the code, never the message. These are answers, not faults: the
// sign-in screen shows them in place of an error.

import Foundation
import Supabase

public enum NoAccount: Error, Equatable, Sendable {
    /// no account has this email
    case unknown
    /// invited, but the invite has not been accepted
    case unaccepted

    public static func from(errorCode: String) -> NoAccount? {
        switch errorCode {
        case "otp_disabled": .unknown
        case "signup_disabled": .unaccepted
        default: nil
        }
    }

    /// The refusal an auth error stands for, or nil for every other error.
    public static func from(_ error: Error) -> NoAccount? {
        (error as? AuthError).flatMap { from(errorCode: $0.errorCode.rawValue) }
    }

    /// What the sign-in screen says, word for word the PWA's.
    public func message(email: String) -> String {
        switch self {
        case .unknown:
            "There’s no account for \(email). Strength Log is invite-only, so check the address for a typo, or ask whoever runs the app for an invite."
        case .unaccepted:
            "\(email) has an invite that hasn’t been accepted yet. Tap the link in the invite email, then come back here for a code. Can’t find it? Ask for a new invite."
        }
    }
}
