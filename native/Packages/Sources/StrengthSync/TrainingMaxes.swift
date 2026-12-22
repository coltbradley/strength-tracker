// Training maxes (ST-154): the PWA's TrainingMaxSheet and data.ts
// getTrainingMaxes / setTrainingMax / deleteTrainingMax /
// getUnresolvedTmExercises / currentTrainingMax.
//
// The table carries HISTORY: (user, exercise, effective_date) is unique and
// the latest date not after today is the one in force. A new value is a new
// dated row; re-setting a date already used replaces that one row.
//
// Online writes, never queued, exactly as the PWA's: `training_maxes` has no
// mutation in `mutation_versions` yet and is the plan editor's write class,
// not the set logger's. A max that logged %TM sets were resolved against is
// history: `training_maxes_keep_history` refuses to change or remove it
// (23514), and the lifter is told to add a new one dated from today instead,
// never shown an error.

import CoreBridge
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthStore
import Supabase

public struct TrainingMaxRow: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var exerciseId: String
    public var valueKg: Double
    /// YYYY-MM-DD.
    public var effectiveDate: String

    enum CodingKeys: String, CodingKey {
        case id, exerciseId = "exercise_id", valueKg = "value_kg", effectiveDate = "effective_date"
    }

    public init(id: String, exerciseId: String, valueKg: Double, effectiveDate: String) {
        self.id = id
        self.exerciseId = exerciseId
        self.valueKg = valueKg
        self.effectiveDate = effectiveDate
    }

    /// numeric(6,2) may arrive as a number or a string.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        exerciseId = try c.decode(String.self, forKey: .exerciseId)
        if let d = try? c.decode(Double.self, forKey: .valueKg) {
            valueKg = d
        } else {
            valueKg = Double(try c.decode(String.self, forKey: .valueKg)) ?? .nan
        }
        effectiveDate = try c.decode(String.self, forKey: .effectiveDate)
    }
}

/// A %TM prescription with no max to resolve against ("NO TM SET").
public struct UnresolvedTm: Codable, Equatable, Sendable, Identifiable {
    public var exerciseId: String
    public var exerciseName: String
    public var id: String { exerciseId }
    enum CodingKeys: String, CodingKey { case exerciseId = "exercise_id", exerciseName = "exercise_name" }
    public init(exerciseId: String, exerciseName: String) {
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
    }
}

public enum TrainingMaxError: Error, Equatable, Sendable {
    /// The max was in force for logged sets: changing or removing it would
    /// rewrite their history. Not a failure; the answer is a new max from today.
    case inForceForLoggedSets
    /// Out of range (0, 600] kg: a slipped decimal or lb typed as kg.
    case outOfRange
    case failed(String)

    public var message: String {
        switch self {
        case .inForceForLoggedSets:
            "Logged sets were planned from this training max, so it stays as their history. Add a new one dated from today instead."
        case .outOfRange: "A training max is between 0 and 600 kg."
        case .failed(let m): m
        }
    }
}

public enum TrainingMaxes {
    /// TrainingMaxSheet MAX_TM_KG.
    public static let maxKg: Double = 600

    /// The row in force on `today` (YYYY-MM-DD): the latest effective date
    /// not after it. A row dated ahead is scheduled, not current.
    public static func current(_ rows: [TrainingMaxRow], today: String) -> TrainingMaxRow? {
        rows.filter { $0.effectiveDate <= today }.max { $0.effectiveDate < $1.effectiveDate }
    }

    /// exercise id -> its rows, newest effective date first.
    public static func grouped(_ rows: [TrainingMaxRow]) -> [String: [TrainingMaxRow]] {
        Dictionary(grouping: rows, by: \.exerciseId).mapValues { $0.sorted { $0.effectiveDate > $1.effectiveDate } }
    }

    /// The lifts the plan needs a max for that has none in force today.
    public static func stillNeeded(_ needed: [UnresolvedTm], rows: [TrainingMaxRow], today: String) -> [UnresolvedTm] {
        let byExercise = grouped(rows)
        return needed.filter { current(byExercise[$0.exerciseId] ?? [], today: today) == nil }
    }

    /// kg as `training_maxes.value_kg` stores it (numeric(6,2)).
    public static func storedKg(typed value: Double, unit: LoadUnit) -> Double {
        let kg = unit == .kg ? value : value * kgPerLb
        return (kg * 100).rounded() / 100
    }

    /// The history trigger's refusal, told apart from any other 23514.
    static func isHistoryRefusal(code: String?, message: String) -> Bool {
        code == "23514" && message.contains("training max was in force for logged sets")
    }
}

/// The online reads and writes of `training_maxes`.
public final class TrainingMaxService: @unchecked Sendable {
    let config: SupabaseConfig
    let http: HTTPClient
    let cache: ReadCache?

    public convenience init(config: SupabaseConfig, auth: AuthClient, cache: ReadCache?, session: URLSession = .shared) {
        self.init(config: config, cache: cache, token: { try await auth.session.accessToken },
                  load: { try await session.data(for: $0) })
    }

    init(config: SupabaseConfig, cache: ReadCache?, token: @escaping HTTPClient.Token, load: @escaping HTTPClient.Load,
         wait: @escaping HTTPClient.Wait = { try? await Task.sleep(for: $0) }) {
        self.config = config
        self.cache = cache
        self.http = HTTPClient(anonKey: config.anonKey, token: token, load: load, wait: wait)
    }

    enum Answer {
        case ok(Data)
        case offline(String)
        case refused(String, code: String?, status: Int?)
    }

    func send(_ req: URLRequest) async -> Answer {
        var req = req
        req.timeoutInterval = 12
        switch await http.send(req) {
        case .network(let m): return .offline(m)
        case .token(.signedOut): return .refused("signed out", code: nil, status: nil)
        case .token(.noAnswer(let m)): return .refused(m, code: nil, status: nil)
        case .otherAccount(let m): return .refused("token belongs to \(m)", code: nil, status: nil)
        case .response(let data, let status):
            guard (200..<300).contains(status) else {
                let e = postgrestError(data, status: status)
                return .refused(e.message, code: e.code, status: status)
            }
            return .ok(data)
        }
    }

    func url(_ path: String, _ query: [(String, String)]) -> URL {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/\(path)"), resolvingAgainstBaseURL: false)!
        comps.percentEncodedQueryItems = query.map {
            URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed))
        }
        return comps.url!
    }

    /// Every max the caller holds, newest first; the cached copy (with why)
    /// when the server could not be read.
    public func rows() async -> Cached<[TrainingMaxRow]>? {
        let key = "training_maxes"
        switch await send(URLRequest(url: url("training_maxes", [
            ("select", "id,exercise_id,value_kg,effective_date"), ("order", "effective_date.desc"),
        ]))) {
        case .ok(let data):
            guard let rows = try? JSONDecoder().decode([TrainingMaxRow].self, from: data) else {
                return fromCache(key, .refused("unreadable response"))
            }
            try? cache?.put(key, data, at: Date())
            return Cached(value: rows, fetchedAt: Date(), stale: nil)
        case .offline:
            return fromCache(key, .offline)
        case .refused(let m, _, _):
            return fromCache(key, .refused(m))
        }
    }

    func fromCache(_ key: String, _ why: StaleReason) -> Cached<[TrainingMaxRow]>? {
        guard let (data, at) = try? cache?.get(key),
              let rows = try? JSONDecoder().decode([TrainingMaxRow].self, from: data) else { return nil }
        return Cached(value: rows, fetchedAt: at, stale: why)
    }

    /// The %TM lifts with no max (best effort: empty when unreadable).
    public func unresolved() async -> [UnresolvedTm] {
        guard case .ok(let data) = await send(URLRequest(url: url("v_resolved_prescriptions", [
            ("select", "exercise_id,exercise_name"), ("load_pct_tm", "not.is.null"), ("resolved_load_kg", "is.null"),
        ]))), let rows = try? JSONDecoder().decode([UnresolvedTm].self, from: data) else { return [] }
        var seen = Set<String>()
        return rows.filter { seen.insert($0.exerciseId).inserted }
    }

    /// Set `valueKg` from `effectiveDate` (a new dated row, or a replacement
    /// of that date's row): the PWA's upsert on (user_id, exercise_id,
    /// effective_date), byte for byte.
    public func set(exerciseId: String, valueKg: Double, effectiveDate: String) async throws {
        let kg = (valueKg * 100).rounded() / 100
        guard kg > 0, kg <= TrainingMaxes.maxKg else { throw TrainingMaxError.outOfRange }
        var req = URLRequest(url: url("training_maxes", [("on_conflict", "user_id,exercise_id,effective_date")]))
        req.httpMethod = "POST"
        req.setValue("resolution=merge-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "exercise_id": exerciseId, "value_kg": kg, "effective_date": effectiveDate,
        ] as [String: Any])
        try check(await send(req))
    }

    /// Remove one dated row (never the one in force: the sheet offers it only
    /// for rows it replaced or scheduled ahead).
    public func delete(id: String) async throws {
        var req = URLRequest(url: url("training_maxes", [("id", "eq.\(id)"), ("select", "id")]))
        req.httpMethod = "DELETE"
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        let data = try check(await send(req))
        let rows = (try? JSONSerialization.jsonObject(with: data)) as? [Any] ?? []
        if rows.isEmpty { throw TrainingMaxError.failed("This training max was already gone.") }
    }

    @discardableResult
    func check(_ answer: Answer) throws -> Data {
        switch answer {
        case .ok(let data): return data
        case .offline: throw TrainingMaxError.failed("Offline. Training maxes are set online; try again with a signal.")
        case .refused(let m, let code, _):
            if TrainingMaxes.isHistoryRefusal(code: code, message: m) { throw TrainingMaxError.inForceForLoggedSets }
            throw TrainingMaxError.failed("The server refused this: \(m)")
        }
    }
}
