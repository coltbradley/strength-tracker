// What the coach remembers about this person (coach_memory, #94): read,
// corrected and deleted by them, straight on the server under the owner's own
// row level security policies. No model is involved, and the coach's own
// `forget` and `update_memory` stay off (docs/rules/coach-and-mcp.md).
//
// Online only. Nothing here is queued or kept on the phone: a correction sent
// hours later could overwrite a newer one, and a list saved here could show an
// injury that has been deleted elsewhere. "Could not read" is an error of its
// own, never an empty list.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthStore
import Supabase

/// `memory_kind`, in the order the coach reads them.
public enum CoachMemoryKind: String, CaseIterable, Sendable, Identifiable {
    case injury, constraint, preference, context
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .injury: "Injuries"
        case .constraint: "Constraints"
        case .preference: "Preferences"
        case .context: "Context"
        }
    }

    /// One of them, for the picker.
    public var name: String {
        switch self {
        case .injury: "Injury"
        case .constraint: "Constraint"
        case .preference: "Preference"
        case .context: "Context"
        }
    }

    public var meaning: String {
        switch self {
        case .injury: "Something that hurts, or that you work around."
        case .constraint: "Your equipment, schedule or travel."
        case .preference: "How you like to train or be coached."
        case .context: "Anything else worth knowing."
        }
    }
}

/// One remembered fact. The text is whatever was written down, so it is shown
/// as plain text and never read as markup.
public struct CoachMemory: Decodable, Equatable, Sendable, Identifiable {
    public var id: String
    /// Nil for a kind this build does not know: still shown, never hidden.
    public var kind: CoachMemoryKind?
    public var fact: String
    /// Where it came from; display only, never a permission.
    public var source: String?
    public var createdAt: String
    /// The server's own text: a write names the version that was on screen.
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id, kind, fact, source, createdAt = "created_at", updatedAt = "updated_at"
    }

    public init(id: String, kind: CoachMemoryKind?, fact: String, source: String?, createdAt: String, updatedAt: String) {
        self.id = id
        self.kind = kind
        self.fact = fact
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = CoachMemoryKind(rawValue: try c.decode(String.self, forKey: .kind))
        fact = try c.decode(String.self, forKey: .fact)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        createdAt = try c.decode(String.self, forKey: .createdAt)
        updatedAt = try c.decode(String.self, forKey: .updatedAt)
    }

    /// Nil when the source is one this build does not know.
    public var sourceText: String? {
        switch source {
        case "coach": "Saved by the coach or a connected assistant"
        case "extracted": "Picked up from a message to the coach"
        case "checkin": "Picked up from a check-in"
        case "set_note": "Picked up from a workout note"
        default: nil
        }
    }

    /// When it was saved, and when it last changed if that was another day.
    public func dateText(_ calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let saved = ISOTime.date(createdAt) else { return nil }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate("dMMMyyyy")
        guard let changed = ISOTime.date(updatedAt), changed > saved,
              !calendar.isDate(changed, inSameDayAs: saved) else { return "Saved \(f.string(from: saved))" }
        return "Saved \(f.string(from: saved)), changed \(f.string(from: changed))"
    }
}

public struct CoachMemorySection: Equatable, Sendable, Identifiable {
    /// Nil for kinds this build does not know.
    public var kind: CoachMemoryKind?
    public var items: [CoachMemory]
    public var id: String { kind?.rawValue ?? "other" }
    public var title: String { kind?.title ?? "Other" }
}

/// A correction being typed.
public struct CoachMemoryDraft: Equatable, Sendable {
    /// coach_memory's own check: 1 to 300 characters, as Postgres counts them.
    public static let maxLength = 300

    public var fact: String
    public var kind: CoachMemoryKind?

    public init(_ memory: CoachMemory) {
        fact = memory.fact
        kind = memory.kind
    }

    /// What is saved: one line, since the coach reads one fact per line.
    public var cleaned: String {
        fact.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .unicodeScalars.filter { $0.properties.generalCategory != .control }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
    }

    public var length: Int { cleaned.unicodeScalars.count }
    public var tooLong: Bool { length > Self.maxLength }

    /// Worth sending: allowed by the server, and different from what is there.
    public func canSave(over memory: CoachMemory) -> Bool {
        length > 0 && !tooLong && (cleaned != memory.fact || kind != memory.kind)
    }
}

public enum CoachMemoryError: Error, Equatable, Sendable {
    /// No answer. For a write it is not known whether it arrived.
    case unreachable
    case signedOut
    /// The server answered and said no.
    case refused(String)
    /// It has been changed since it was shown, to this; nothing was written.
    case changed(CoachMemory)
    /// It is no longer there to correct.
    case gone

    public var readMessage: String {
        switch self {
        case .unreachable: "Couldn’t reach the server. You need a connection to see what the coach remembers."
        case .signedOut: "You’re signed out. Sign in again to see what the coach remembers."
        case .refused(let why): "Couldn’t load what the coach remembers: \(why)"
        case .changed, .gone: "Couldn’t load what the coach remembers. Try again."
        }
    }

    public var writeMessage: String {
        switch self {
        case .unreachable:
            "No answer from the server, so this may not have gone through. You need a connection to change this, and nothing is kept to send later. Try again."
        case .signedOut: "You’re signed out, so nothing changed. Sign in again."
        case .refused(let why): "The server refused this, so nothing changed: \(why)"
        case .changed: "This was changed somewhere else since you opened it, so nothing was saved or deleted. Below is how it reads now."
        case .gone: "This was already deleted somewhere else."
        }
    }
}

/// What the screen holds. An empty list is said only after a read that worked.
public struct CoachMemoryList: Equatable, Sendable {
    /// Nil until a read has worked.
    public private(set) var items: [CoachMemory]?
    /// Why the last read did not work.
    public private(set) var problem: CoachMemoryError?

    public init() {}

    public var isLoading: Bool { items == nil && problem == nil }
    public var isEmpty: Bool { items?.isEmpty == true && problem == nil }

    public mutating func loaded(_ result: Result<[CoachMemory], CoachMemoryError>) {
        switch result {
        case .success(let read):
            items = read
            problem = nil
        // What was read earlier stays, under the reason it may be out of date.
        case .failure(let why): problem = why
        }
    }

    public mutating func corrected(_ memory: CoachMemory) {
        guard let i = items?.firstIndex(where: { $0.id == memory.id }) else { return }
        items?[i] = memory
    }

    public mutating func deleted(_ id: String) { items?.removeAll { $0.id == id } }

    /// By kind, latest change first; a kind with nothing in it is left out.
    public var sections: [CoachMemorySection] {
        let all = (items ?? []).sorted {
            let a = ISOTime.date($0.updatedAt) ?? .distantPast, b = ISOTime.date($1.updatedAt) ?? .distantPast
            return a == b ? $0.id < $1.id : a > b
        }
        let kinds: [CoachMemoryKind?] = CoachMemoryKind.allCases + [nil]
        return kinds.compactMap { kind in
            let items = all.filter { $0.kind == kind }
            return items.isEmpty ? nil : CoachMemorySection(kind: kind, items: items)
        }
    }
}

public final class CoachMemoryService: Sendable {
    private let config: SupabaseConfig
    private let http: HTTPClient
    static let columns = "id,kind,fact,source,created_at,updated_at"
    /// Under PostgREST's default cap of 1000 rows.
    static let page = 500

    public convenience init(config: SupabaseConfig, auth: AuthClient, session: URLSession = .shared) {
        self.init(config: config, http: HTTPClient(anonKey: config.anonKey, token: { try await auth.session.accessToken },
                                                   load: { try await session.data(for: $0) }))
    }

    init(config: SupabaseConfig, http: HTTPClient) {
        self.config = config
        self.http = http
    }

    /// Everything remembered about `ownerId`. A page that fails fails the read:
    /// part of a list must not pass for all of it.
    public func list(ownerId: String) async throws -> [CoachMemory] {
        var out: [CoachMemory] = []
        while true {
            let part = try await rows(ownerId: ownerId, [
                ("order", "created_at,id"), ("limit", "\(Self.page)"), ("offset", "\(out.count)"),
            ])
            out += part
            if part.count < Self.page { return out }
        }
    }

    /// Correct one, only if it still reads as it was shown. Returns the row as saved.
    public func correct(_ memory: CoachMemory, to draft: CoachMemoryDraft, ownerId: String,
                        now: Date = Date()) async throws -> CoachMemory {
        let fact = draft.cleaned
        var patch = ["fact": fact, "updated_at": ISOTime.string(now)]
        if let kind = draft.kind { patch["kind"] = kind.rawValue }
        let saved = try await rows(ownerId: ownerId, version(memory), method: "PATCH", body: patch)
        if let row = saved.first { return row }
        // Nothing matched. Reading it back only says why.
        guard let row = try await rows(ownerId: ownerId, [("id", "eq.\(memory.id)")]).first else {
            throw CoachMemoryError.gone
        }
        // An earlier try whose answer was lost has already saved this.
        if row.fact == fact, row.kind == draft.kind { return row }
        throw CoachMemoryError.changed(row)
    }

    /// Delete one, only if it still reads as it was shown. Already gone is done.
    public func delete(_ memory: CoachMemory, ownerId: String) async throws {
        if try await !rows(ownerId: ownerId, version(memory), method: "DELETE").isEmpty { return }
        if let row = try await rows(ownerId: ownerId, [("id", "eq.\(memory.id)")]).first { throw CoachMemoryError.changed(row) }
    }

    private func version(_ memory: CoachMemory) -> [(String, String)] {
        [("id", "eq.\(memory.id)"), ("updated_at", "eq.\(memory.updatedAt)")]
    }

    private func rows(ownerId: String, _ filters: [(String, String)], method: String = "GET",
                      body: [String: String]? = nil) async throws -> [CoachMemory] {
        let query = [("select", Self.columns), ("user_id", "eq.\(ownerId)")] + filters
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/coach_memory"), resolvingAgainstBaseURL: false)!
        comps.percentEncodedQueryItems = query.map {
            URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed))
        }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.timeoutInterval = 12
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if method != "GET" { req.setValue("return=representation", forHTTPHeaderField: "Prefer") }
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        switch await http.send(req, owner: ownerId) {
        case .network, .token(.noAnswer): throw CoachMemoryError.unreachable
        case .token(.signedOut), .otherAccount: throw CoachMemoryError.signedOut
        case .response(let data, let status):
            // A gateway that could not reach the database is no answer either.
            if status >= 500 || status == 408 || status == 429 { throw CoachMemoryError.unreachable }
            if status == 401 { throw CoachMemoryError.signedOut }
            guard (200..<300).contains(status) else {
                throw CoachMemoryError.refused(postgrestError(data, status: status).message)
            }
            guard let rows = try? JSONDecoder().decode([CoachMemory].self, from: data) else { throw CoachMemoryError.unreachable }
            return rows
        }
    }
}
