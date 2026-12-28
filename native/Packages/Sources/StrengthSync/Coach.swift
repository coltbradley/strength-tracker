// The in-app coach, as pwa/src/lib/coach.ts calls it: POST the turns to the
// `coach` edge function with the caller's session token and read its SSE
// stream. Since PR #64 the server builds the context block from the database,
// so the client sends only the turns, the display unit and the week start.
// The API key never reaches the device; the turn is recorded server-side
// against `turn_id`, so an answer interrupted here can be recovered.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthStore
import Supabase

/// One uploaded file, as coach.ts sends it: {kind, media_type, name, data}.
/// Images and PDFs are base64; text is the text. The SERVER wraps it as
/// JSON with its provenance (never a concatenated delimiter a file could
/// close from the inside); the client only sends the shape.
public struct CoachAttachment: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case image, pdf, text }
    public var kind: Kind
    public var mediaType: String
    public var name: String
    /// Empty once the turn is saved: files are not kept in the thread.
    public var data: String

    public init(kind: Kind, mediaType: String, name: String, data: String) {
        self.kind = kind
        self.mediaType = mediaType
        self.name = name
        self.data = data
    }

    enum CodingKeys: String, CodingKey { case kind, name, data, mediaType = "media_type" }

    public static let imageTypes = ["image/jpeg", "image/png", "image/gif", "image/webp"]
    public static let textTypes = ["text/csv", "text/plain", "text/markdown", "application/json"]
    /// The coach function's own ceilings (supabase/functions/coach/index.ts).
    public static let maxPerMessage = 8
    public static let maxBytes = 8 * 1024 * 1024
    public static let maxTotalBytes = 20 * 1024 * 1024

    /// The size the server will measure (base64 is 4/3 of the bytes).
    public var measuredBytes: Int { kind == .text ? data.count : Int(Double(data.count) * 0.75) }

    /// readAttachment: a file by type (or by extension), or nil when it is not
    /// one the coach can read.
    public static func make(name: String, type: String?, bytes: Data) -> CoachAttachment? {
        let t = (type?.isEmpty == false ? type! : guessType(name)).lowercased()
        if imageTypes.contains(t) { return CoachAttachment(kind: .image, mediaType: t, name: name, data: bytes.base64EncodedString()) }
        if t == "application/pdf" { return CoachAttachment(kind: .pdf, mediaType: t, name: name, data: bytes.base64EncodedString()) }
        if textTypes.contains(t), let text = String(data: bytes, encoding: .utf8) {
            return CoachAttachment(kind: .text, mediaType: t, name: name, data: text)
        }
        return nil
    }

    static func guessType(_ name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "csv": "text/csv"
        case "md": "text/markdown"
        case "json": "application/json"
        case "txt": "text/plain"
        case "pdf": "application/pdf"
        case "jpg", "jpeg": "image/jpeg"
        case "png": "image/png"
        default: ""
        }
    }

    /// The same refusals the server gives, before anything is sent.
    public static func check(_ list: [CoachAttachment]) -> String? {
        if list.count > maxPerMessage { return "Too many attachments (max \(maxPerMessage) per message)." }
        var total = 0
        for a in list {
            if a.measuredBytes > maxBytes { return "\"\(a.name)\" is too large (max \(maxBytes / 1024 / 1024) MB each)." }
            total += a.measuredBytes
        }
        return total > maxTotalBytes ? "Those files are too large together. Send fewer at a time." : nil
    }
}

public struct CoachTurn: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public var role: Role
    public var text: String
    public var attachments: [CoachAttachment]?
    public init(role: Role, text: String, attachments: [CoachAttachment]? = nil) {
        self.role = role
        self.text = text
        self.attachments = attachments
    }

    /// The body the coach function reads: attachments only when present.
    public var wire: [String: Any] {
        var o: [String: Any] = ["role": role.rawValue, "text": text]
        if let a = attachments, !a.isEmpty {
            o["attachments"] = a.map { ["kind": $0.kind.rawValue, "media_type": $0.mediaType, "name": $0.name, "data": $0.data] }
        }
        return o
    }
}

public enum CoachEvent: Equatable, Sendable {
    case text(String)
    case thinking
    case tool(String)
    case toolResult(name: String, isError: Bool)
    case done
    case error(String)
    /// The server has no yes from this person, so nothing was sent on (ST-172).
    case consentNeeded(CoachConsent)
}

/// Splits an SSE byte stream into events, exactly as coach.ts handles each
/// block: `event:` names it, `data:` lines are joined, bad JSON is ignored,
/// and nothing after the first terminal event (done or error) is reported.
public struct CoachStreamParser: Sendable {
    private var buffer = ""
    private(set) var terminal = false

    public init() {}

    public mutating func feed(_ chunk: String) -> [CoachEvent] {
        buffer += chunk
        var out: [CoachEvent] = []
        while let range = buffer.range(of: "\n\n") {
            let block = String(buffer[..<range.lowerBound])
            buffer = String(buffer[range.upperBound...])
            if let e = handle(block) { out.append(e) }
        }
        return out
    }

    public mutating func finish() -> [CoachEvent] {
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        guard !rest.isEmpty, let e = handle(rest) else { return [] }
        return [e]
    }

    public var sawTerminal: Bool { terminal }

    private mutating func handle(_ block: String) -> CoachEvent? {
        guard !terminal else { return nil }
        var name = "message"
        var payload = ""
        for line in block.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("event:") { name = line.dropFirst(6).trimmingCharacters(in: .whitespaces) }
            else if line.hasPrefix("data:") { payload += line.dropFirst(5).trimmingCharacters(in: .whitespaces) }
        }
        guard !payload.isEmpty, let obj = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any]
        else { return nil }
        switch name {
        case "text": return (obj["text"] as? String).flatMap { $0.isEmpty ? nil : .text($0) }
        case "thinking": return .thinking
        case "tool": return .tool(obj["name"] as? String ?? "tool")
        case "tool_result": return .toolResult(name: obj["name"] as? String ?? "tool", isError: (obj["is_error"] as? Bool) != false)
        case "done":
            terminal = true
            return .done
        case "error":
            terminal = true
            return .error(obj["message"] as? String ?? "The coach failed.")
        default: return nil
        }
    }
}

public final class CoachClient: @unchecked Sendable {
    let config: SupabaseConfig
    let token: @Sendable () async throws -> String
    let session: URLSession

    public init(config: SupabaseConfig, auth: AuthClient, session: URLSession = .shared) {
        self.config = config
        token = { try await auth.session.accessToken }
        self.session = session
    }

    /// Streams one turn. Every path ends in exactly one `.done` or `.error`,
    /// or `onInterrupted` when the stream stopped without either.
    public func ask(_ turns: [CoachTurn], unit: String, weekStartsOn: Int, turnId: String,
                    onEvent: @escaping @Sendable (CoachEvent) -> Void,
                    onInterrupted: @escaping @Sendable () -> Void) async {
        // The coach may write a plan while it answers.
        Unsettled.mark()
        defer { Unsettled.mark() }
        let bearer: String
        do { bearer = try await token() } catch {
            onEvent(.error("Sign in again to use the coach."))
            return
        }
        var req = URLRequest(url: config.url.appendingPathComponent("functions/v1/coach"))
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "turns": turns.map(\.wire),
            "unit": unit == "lb" ? "lb" : "kg", "week_starts_on": weekStartsOn, "turn_id": turnId,
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (bytes, response) = try await session.bytes(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                var data = Data()
                for try await b in bytes { data.append(b) }
                onEvent(Self.refusal(data, status: status))
                return
            }
            var parser = CoachStreamParser()
            var pending = Data()
            for try await b in bytes {
                pending.append(b)
                if b == UInt8(ascii: "\n"), let s = String(data: pending, encoding: .utf8) {
                    pending.removeAll()
                    parser.feed(s).forEach(onEvent)
                }
            }
            if let s = String(data: pending, encoding: .utf8) { parser.feed(s).forEach(onEvent) }
            parser.finish().forEach(onEvent)
            if !parser.sawTerminal { onInterrupted() }
        } catch {
            onEvent(.error("Can’t reach the coach — check your connection."))
        }
    }

    /// The answer the server recorded for `turnId`, if it finished (coach_usage).
    public func recover(turnId: String) async -> String? {
        guard let bearer = try? await token() else { return nil }
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/coach_usage"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "select", value: "response,refused"), URLQueryItem(name: "turn_id", value: "eq.\(turnId)")]
        var req = URLRequest(url: comps.url!)
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        guard let (data, _) = try? await session.data(for: req),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], let row = rows.first
        else { return nil }
        if let refused = row["refused"] as? String, !refused.isEmpty { return "(\(refused))" }
        return (row["response"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Whether the coach is on for this person. No row, or any uncertain answer, is ON.
    public func enabled(userId: String) async -> (enabled: Bool, reason: String?) {
        guard let bearer = try? await token() else { return (true, nil) }
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/coach_access"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "select", value: "enabled,reason"), URLQueryItem(name: "user_id", value: "eq.\(userId)")]
        var req = URLRequest(url: comps.url!)
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        req.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        guard let (data, _) = try? await session.data(for: req),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]], let row = rows.first,
              let on = row["enabled"] as? Bool
        else { return (true, nil) }
        return (on, row["reason"] as? String)
    }
}
