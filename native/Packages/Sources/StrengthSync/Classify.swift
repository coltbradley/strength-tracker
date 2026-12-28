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
    /// Set when the server will not run this mutation now (`unsupported`):
    /// the write is HELD, never dead and never sent another way.
    public var held: HeldAnswer?
    public init(message: String, code: String?, status: Int?, held: HeldAnswer? = nil) {
        self.message = message
        self.code = code
        self.status = status
        self.held = held
    }
    public var asMutationError: MutationError { MutationError(message: message, code: code, status: status) }

    /// The held answer as the worker records it, its copy saying what will fix it.
    public static func held(_ answer: HeldAnswer) -> TransportError {
        TransportError(message: heldCopy(code: answer.code), code: answer.code, status: nil, held: answer)
    }
}

/// `apply_mutation`'s `unsupported` (never ledgered): `version_too_old`,
/// `version_too_new` (with the versions it runs), `unknown_mutation`,
/// `not_implemented`; or `no_contract` when there is no `apply_mutation`
/// at all (PGRST202). Native has no direct-write path, so all of these are
/// HELD (docs/rules/offline.md, "unsupported: the PWA falls back, native holds").
public struct HeldAnswer: Equatable, Sendable {
    public var code: String
    public var minVersion: Int?
    public var maxVersion: Int?
    public init(code: String, minVersion: Int? = nil, maxVersion: Int? = nil) {
        self.code = code
        self.minVersion = minVersion
        self.maxVersion = maxVersion
    }
}

/// What will fix a held write, never that it failed: an app update when the
/// server says this build is too old, the server otherwise.
public func heldCopy(code: String?) -> String {
    if code == "version_too_old" {
        return "Waiting for an app update. The server needs a newer version of this app to take this change. "
            + "It is safe on this phone and sends by itself once the app is updated."
    }
    return "Waiting on the server. It is not taking this kind of change right now. "
        + "It is safe on this phone and sends by itself when the server takes it again."
}

/// A mutation's `retry/parent_missing`: the session or set this write hangs
/// off is not on the server for this caller. The log replays in order, so the
/// parent is dead, held or never queued here: dead, 'blocked'; Retry re-runs
/// it once the parent is there.
public let parentMissingCode = "parent_missing"

/// A mutation's `rejected/mutation_id_reused`: the server holds a different
/// write under this wire id. Nothing about the row is wrong: dead, 'blocked';
/// Retry sends it under a fresh wire id.
public let mutationIdReusedCode = "mutation_id_reused"

/// SQLSTATEs that say the SERVER is wrong, not the write (the dispatcher's
/// `mutations.is_server_fault`; pwa outbox.ts isServerFaultCode): class 42
/// except 42501, 0A, 38, 39, 2F, and P0 except P0001/P0002. A fixed server
/// answers differently: dead (keep the log moving), 'unknown' (Retry offered).
public func isServerFaultCode(_ code: String?) -> Bool {
    guard let code, code.range(of: #"^[0-9A-Z]{5}$"#, options: .regularExpression) != nil else { return false }
    let cls = String(code.prefix(2))
    if cls == "42" { return code != "42501" }
    if ["0A", "38", "39", "2F"].contains(cls) { return true }
    if cls == "P0" { return code != "P0001" && code != "P0002" }
    return false
}

public enum ErrorClass: Equatable, Sendable {
    /// `hold`: unsupported. Kept as held under the same id, asked again later.
    case retry, dead, auth, fkPrescription, hold
}

public func classify(_ m: Mutation, _ err: TransportError) -> ErrorClass {
    if err.held != nil { return .hold }
    if err.code == "23503", m.name == .logSet,
       let s = try? m.decodeArgs(SetRow.self), s.prescriptionId != nil,
       err.message.range(of: "prescription", options: .caseInsensitive) != nil {
        // Only the PRESCRIPTION FK justifies stripping the link; a 23503 on
        // session_id (the session insert has not landed) must not destroy it.
        return .fkPrescription
    }
    // A clock-skew 401 is not an auth answer: a refresh would make it worse (ST-114).
    if isClockSkew(message: err.message, status: err.status) { return .retry }
    if err.code == parentMissingCode || err.code == mutationIdReusedCode { return .dead }
    if err.status == 401 { return .auth }
    // A server bug blocks this write until the server is fixed, not forever,
    // and stalling the flush on it would hold every unrelated write behind it.
    if isServerFaultCode(err.code) { return .dead }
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
    if code == "42501" || code == "23503" || code == "PGRST116" || code == parentMissingCode
        || code == mutationIdReusedCode || status == 403 { return .blocked }
    if isServerFaultCode(code) { return .unknown }
    if let code, code.range(of: #"^23\d{3}$"#, options: .regularExpression) != nil { return .rejected }
    if let s = status, [400, 409, 422, 413, 414, 415, 431].contains(s) { return .rejected }
    return .unknown
}

public func isRetryable(_ m: Mutation) -> Bool {
    deadKind(code: m.lastErrorCode, status: m.lastErrorStatus) != .rejected
}
