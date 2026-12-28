// The names a person gave their workouts, and what a source called an
// activity before it was renamed. Read apart from the lists they appear in,
// so a list never fails, or is read again, for a name.

import Foundation

public protocol NameReads: Sendable {
    /// Every workout with its own name, by session.
    func sessionNames() async -> Cached<[String: String]>?
    /// What the watch or the file called it. A value of nil: nothing. No answer: not known.
    func sourceName(activity id: String) async -> Cached<String?>?
}

extension PostgRESTAnalysisReads: NameReads {
    public func sessionNames() async -> Cached<[String: String]>? {
        await cached("session_names", "names:sessions") {
            let rows = try await pages([NamedSession].self, "sessions", [
                ("select", "id,name"), ("name", "not.is.null"), ("discarded_at", "is.null"), ("order", "started_at.desc,id.desc"),
            ])
            return Dictionary(rows.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        }
    }

    public func sourceName(activity id: String) async -> Cached<String?>? {
        let read: Cached<[SourceName]>? = await cached("activity_source_name", "names:source:\(id)") {
            try await get([SourceName].self, "v_live_activities", [("select", "source_name"), ("id", "eq.\(id)")])
        }
        guard let read, let row = read.value.first else { return nil }
        return Cached(value: row.name, fetchedAt: read.fetchedAt, stale: read.stale)
    }
}

private struct NamedSession: Decodable, Sendable {
    var id: String
    var name: String
}

private struct SourceName: Codable, Sendable {
    var name: String?
    enum CodingKeys: String, CodingKey { case name = "source_name" }
}

extension FixtureReads: NameReads {
    public func sessionNames() async -> Cached<[String: String]>? { wrap([:]) }
    public func sourceName(activity id: String) async -> Cached<String?>? {
        guard let a = await activity(id: id)?.value.activity else { return nil }
        return wrap(a.name)
    }
}
