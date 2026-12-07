// Ported behaviour of pwa/src/lib/outbox.ts `classify` and `deadKind`. Two
// functions answer two different questions and must not be merged:
// `classify` decides what the worker does with a failure NOW; `deadKind`
// decides what a Retry button may PROMISE, from the recorded code and status,
// never the message.

import Foundation
import StrengthStore

public struct TransportError: Error, Equatable, Sendable {
    public var message: String
    /// Postgres/PostgREST code ('23503', '42501', 'PGRST116'); nil when none came back.
    public var code: String?
    /// HTTP status, when a response was received. nil = no answer (network).
    public var status: Int?
    public init(message: String, code: String?, status: Int?) {
        self.message = message
        self.code = code
        self.status = status
    }
    public var asMutationError: MutationError { MutationError(message: message, code: code, status: status) }
}

public enum ErrorClass: Equatable, Sendable {
    case retry, dead, auth, fkPrescription
}

public func classify(_ m: Mutation, _ err: TransportError) -> ErrorClass {
    if err.code == "23503", m.name == .logSet,
       let s = try? m.decodeArgs(SetRow.self), s.prescriptionId != nil,
       err.message.range(of: "prescription", options: .caseInsensitive) != nil {
        // Only the PRESCRIPTION FK justifies stripping the link; a 23503 on
        // session_id (the session insert has not landed) must not destroy it.
        return .fkPrescription
    }
    // A clock-skew 401 is not an auth answer: a refresh would make it worse (ST-114).
    if isClockSkew(message: err.message, status: err.status) { return .retry }
    if err.status == 401 { return .auth }
    if err.code == "PGRST116" { return .dead }
    if let code = err.code, code.range(of: #"^23\d{3}$"#, options: .regularExpression) != nil || code == "42501" {
        return .dead
    }
    if let s = err.status, [400, 403, 404, 409, 422, 405, 413, 414, 415, 431].contains(s) { return .dead }
    return .retry // network, 5xx, timeouts, anything unknown
}

public enum DeadKind: Equatable, Sendable {
    /// the refresh answered "no session"; a later sign-in changes it
    case auth
    /// refused by state OUTSIDE the payload (policy, a missing ancestor row)
    case blocked
    /// a judgement on the row: same bytes, same answer, forever
    case rejected
    /// no evidence; treated as retryable
    case unknown
}

public func deadKind(code: String?, status: Int?) -> DeadKind {
    if status == 401 { return .auth }
    if code == "42501" || code == "23503" || code == "PGRST116" || status == 403 { return .blocked }
    if let code, code.range(of: #"^23\d{3}$"#, options: .regularExpression) != nil { return .rejected }
    if let s = status, [400, 409, 422, 413, 414, 415, 431].contains(s) { return .rejected }
    return .unknown
}

public func isRetryable(_ m: Mutation) -> Bool {
    deadKind(code: m.lastErrorCode, status: m.lastErrorStatus) != .rejected
}
