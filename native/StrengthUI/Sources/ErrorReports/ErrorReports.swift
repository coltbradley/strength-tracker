// What an error report may carry off the device (ST-159, audit A-4). Foundation
// only, no SDK: the apps hand these events to Sentry (native/CrashReporting),
// and everything that decides their CONTENT is here, where it is tested.
//
// The rule is the server's (audit D-7, supabase/functions/mcp-server/lib/
// sentry.ts): nothing that identifies a person or quotes what they typed.
//   - A dead mutation carries the write's NAME (log_set, finish_session ...),
//     the Postgres/PostgREST code and the HTTP status. Never its message (a
//     Postgres message can quote the value it refused), its payload, the
//     account, the session or the set.
//   - A failed read carries the read's fixed NAME (history, week ...), the
//     status and the code. Never its cache key or query, which hold ids and
//     dates. An offline read is not an error and is not reported.
//   - Every tag value must match a narrow token pattern; anything else (a
//     uuid, an email, free text) is dropped or becomes "other", so a careless
//     call site cannot leak through a tag.
//   - Crash and exception text the SDK collects itself goes through
//     `scrubMessage`, the same scrub the server applies.

import Foundation

/// One report, built only by `ErrorEvents`.
public struct ErrorEvent: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case deadMutation = "dead_mutation"
        case failedRead = "failed_read"
    }

    public let kind: Kind
    /// Fixed text built from a validated name: "Dead mutation: log_set".
    public let title: String
    /// Operational tags only: names, codes, statuses.
    public let tags: [String: String]
    /// Groups reports into one issue per kind, name and code.
    public let fingerprint: [String]
}

/// Where reports go: Sentry in the apps, nowhere in tests and fixture mode.
public protocol ErrorReporter: Sendable {
    func report(_ event: ErrorEvent)
}

public struct NoErrorReporter: ErrorReporter {
    public init() {}
    public func report(_ event: ErrorEvent) {}
}

public enum ErrorEvents {
    /// A write's or read's name: lowercase snake case, as the mutation catalogue
    /// and the read names are. A uuid, an email or a sentence cannot match.
    static let namePattern = #"^[a-z][a-z0-9_]{0,47}$"#
    /// A Postgres SQLSTATE, a PostgREST code, or a named client code
    /// (parent_missing, other_account).
    static let codePattern = #"^(?:[0-9A-Z]{5}|PGRST\d{3}|[a-z][a-z_]{0,47})$"#

    static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    static func name(_ s: String) -> String { matches(s, namePattern) ? s : "other" }
    static func code(_ s: String?) -> String? { s.map { matches($0, codePattern) ? $0 : "other" } }
    static func status(_ s: Int?) -> String? { s.flatMap { (100...599).contains($0) ? String($0) : nil } }

    /// A write the server refused for good. `deadKind` is the client's
    /// classification of it (permanent, blocked, auth, unknown).
    public static func deadMutation(name rawName: String, code rawCode: String?, status rawStatus: Int?,
                                    deadKind: String? = nil) -> ErrorEvent {
        let mutation = name(rawName)
        var tags = ["kind": ErrorEvent.Kind.deadMutation.rawValue, "mutation": mutation]
        tags["code"] = code(rawCode)
        tags["status"] = status(rawStatus)
        if let deadKind { tags["dead_kind"] = name(deadKind) }
        return ErrorEvent(kind: .deadMutation, title: "Dead mutation: \(mutation)", tags: tags,
                          fingerprint: ["dead_mutation", mutation, tags["code"] ?? "none"])
    }

    /// A read the server answered with a refusal, or whose answer would not
    /// decode. Offline is not an error: do not report it.
    public static func failedRead(read rawRead: String, status rawStatus: Int?, code rawCode: String?,
                                  undecodable: Bool = false) -> ErrorEvent {
        let read = name(rawRead)
        var tags = ["kind": ErrorEvent.Kind.failedRead.rawValue, "read": read]
        tags["code"] = code(rawCode)
        tags["status"] = status(rawStatus)
        if undecodable { tags["undecodable"] = "true" }
        return ErrorEvent(kind: .failedRead, title: "Failed read: \(read)", tags: tags,
                          fingerprint: ["failed_read", read, tags["code"] ?? tags["status"] ?? "none"])
    }
}

public enum ErrorScrub {
    /// The message scrub keeps at most this much: an error, not a document.
    static let messageLimit = 300

    /// A quoted name in one of these positions is a schema identifier, not input.
    static let identifierPosition =
        #"\b(?:constraint|relation|column|table|function|index|schema|view|trigger|policy|type|sequence|extension|role|operator)\s*$"#

    /// The server's `scrubMessage` (audit D-7): double-quoted text (except a
    /// schema name in an identifier position), single-quoted text, the `=(...)`
    /// of a key detail, everything after "Failing row contains", and email
    /// addresses come out; at most 300 characters stay.
    public static func scrubMessage(_ message: String) -> String {
        var out = message
        if let r = out.range(of: #"(?i)failing row contains[\s\S]*"#, options: .regularExpression) {
            out.replaceSubrange(r, with: "Failing row contains (…)")
        }
        out = out.replacingOccurrences(of: #"=\([^)]*\)"#, with: "=(…)", options: .regularExpression)
        out = replaceDoubleQuoted(out)
        out = out.replacingOccurrences(of: #"'[^']*'"#, with: "'…'", options: .regularExpression)
        out = out.replacingOccurrences(of: #"[^\s@"'()<>,;:]+@[^\s@"'()<>,;:]+\.[^\s@"'()<>,;:]+"#,
                                       with: "…@…", options: .regularExpression)
        return out.count > messageLimit ? String(out.prefix(messageLimit - 1)) + "…" : out
    }

    /// `"..."` becomes `"…"` unless the text before it ends in an identifier word.
    static func replaceDoubleQuoted(_ s: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #""[^"]*""#) else { return s }
        var out = ""
        var last = s.startIndex
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let r = Range(m.range, in: s) else { continue }
            out += s[last..<r.lowerBound]
            let before = String(s[s.startIndex..<r.lowerBound])
            let keep = before.range(of: identifierPosition, options: [.regularExpression, .caseInsensitive]) != nil
            out += keep ? String(s[r]) : "\"…\""
            last = r.upperBound
        }
        out += s[last...]
        return out
    }
}
