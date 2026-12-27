// One server and the phones of an account, for the local store's tests: it takes
// this app's uploads the way the tables do, and answers `sync_pull` from them.
// The engine's own tests hold it to the real server's paging; here transactions
// commit in order, so a cursor is just the last change seen.

import CoreBridge
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthStore
@testable import StrengthSync

let ann = "aaaaaaaa-0000-4000-8000-000000000001"
let ben = "bbbbbbbb-0000-4000-8000-000000000002"

func bearer(_ owner: String) -> String {
    "h." + Data(#"{"sub":"\#(owner)"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "") + ".s"
}

final class LocalWorld: @unchecked Sendable {
    struct Key: Hashable { var table: String, k: String }
    static let streams = [
        "client_mutations": "my_mutations", "user_config": "my_config", "programs": "my_plan", "planned_workouts": "my_plan",
        "prescriptions": "my_plan", "sessions": "my_training", "sets": "my_training", "set_voids": "my_training",
        "set_notes": "my_training", "session_skips": "my_training", "exercises": "library",
    ]
    private let lock = NSLock()
    private var rows: [Key: [String: Any]] = [:]
    private var changed: [Key: Int] = [:]
    private var clock = 0
    private var epoch = 1
    private var pulls = 0

    /// No pull and no upload reaches the server.
    var offline = false
    /// Uploads land, and their answers never come back.
    var losesAnswers = false
    /// Streams the server answers with a 500.
    var refuses: Set<String> = []
    /// Called before the nth pull request is answered.
    var beforePull: (@Sendable (Int) async throws -> Void)?
    var requests: Int { lock.withLock { pulls } }

    // MARK: Writing, as another device or the coach does

    func write(_ table: String, _ k: String, _ row: [String: Any?]) {
        lock.withLock { put(table, k, row) }
    }

    private func put(_ table: String, _ k: String, _ row: [String: Any?]) {
        var held = rows[Key(table: table, k: k)] ?? ["id": k, "user_id": ann]
        for (column, value) in row { held[column] = value ?? NSNull() }
        clock += 1
        rows[Key(table: table, k: k)] = held
        changed[Key(table: table, k: k)] = clock
    }

    func has(_ table: String, _ k: String) -> Bool { lock.withLock { rows[Key(table: table, k: k)] != nil } }

    /// Every cursor is refused once.
    func rebase() { lock.withLock { epoch += 1 } }

    /// The live sets of `v_live_sets`, by session.
    var live: [String: Set<String>] {
        lock.withLock {
            var out: [String: Set<String>] = [:]
            for (key, row) in rows where key.table == "sets" {
                let session = row["session_id"] as! String
                guard rows[Key(table: "set_voids", k: key.k)] == nil,
                      let s = rows[Key(table: "sessions", k: session)], s["discarded_at"] as? String == nil else { continue }
                out[session, default: []].insert(key.k)
            }
            return out
        }
    }

    // MARK: Uploads

    func land(_ m: Mutation) {
        let args = try! JSONSerialization.jsonObject(with: m.args) as! [String: Any]
        lock.withLock {
            func insert(_ table: String, _ k: String) {
                if rows[Key(table: table, k: k)] == nil { put(table, k, args) }
            }
            switch m.name {
            case .insertSession: insert("sessions", args["id"] as! String)
            case .logSet: insert("sets", args["id"] as! String)
            case .insertSessionSkip: insert("session_skips", args["id"] as! String)
            case .voidSet: insert("set_voids", args["set_id"] as! String)
            case .setNote: put("set_notes", args["set_id"] as! String, args)
            case .patchSession: put("sessions", args["sessionId"] as! String, try! m.decodeArgs(SessionPatch.self).patchFields)
            default: break
            }
            put("client_mutations", m.envelopeId, [:])
        }
    }

    // MARK: Pulling

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let n = lock.withLock { pulls += 1; return pulls }
        try await beforePull?(n)
        if offline { throw URLError(.notConnectedToInternet) }
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let cursor = body["p_cursor"] as! [String: Any], limit = body["p_limit"] as! Int, streams = body["p_streams"] as! [String]
        return lock.withLock {
            func reply(_ o: [String: Any]) -> (Data, Int) {
                (try! JSONSerialization.data(withJSONObject: o.merging(["at": "2026-12-08T10:00:00+00:00"]) { a, _ in a }), 200)
            }
            if !refuses.isDisjoint(with: streams) { return (Data(#"{"message":"no"}"#.utf8), 500) }
            if !cursor.isEmpty, cursor["e"] as? Int != epoch {
                return reply(["changes": [Any](), "cursor": [String: Any](), "done": false, "reset": true, "reset_reason": "epoch"])
            }
            let from = cursor["w"] as? Int ?? 0
            let next = changed.filter { $0.value > from && streams.contains(Self.streams[$0.key.table]!) }.sorted { $0.value < $1.value }
            let page = next.prefix(limit)
            return reply(["changes": page.map { ["t": $0.key.table, "k": $0.key.k, "r": rows[$0.key]!] },
                          "cursor": ["e": epoch, "w": page.last?.value ?? from], "done": page.count < limit, "reset": false])
        }
    }
}

/// The upload side of `LocalWorld`.
struct LocalTransport: MutationTransport {
    let world: LocalWorld
    func send(_ m: Mutation) async -> TransportError? {
        if world.offline { return TransportError(message: "offline", code: nil, status: nil) }
        world.land(m)
        return world.losesAnswers ? TransportError(message: "timed out", code: nil, status: nil) : nil
    }
    func refreshAuth() async throws -> Bool { true }
}

/// One phone: its files, its log, its uploads and its local store. `kill()` and
/// `launch()` are the app being ended anywhere and opened again.
final class LocalPhone: @unchecked Sendable {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("local-phone-\(UUID().uuidString)")
    let world: LocalWorld
    let owner: String
    var live: Bool
    let page: Int
    private(set) var log: MutationLog
    private(set) var worker: UploadWorker
    private(set) var sync: LocalSync
    var tokenOf: String

    init(_ world: LocalWorld, owner: String = ann, live: Bool = false, page: Int = 1000) throws {
        self.world = world
        self.owner = owner
        self.live = live
        self.page = page
        tokenOf = owner
        (log, worker, sync) = try Self.open(folder, world, owner, live, page, token: owner)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    var synced: URL { folder.appendingPathComponent("synced") }

    private static func open(_ folder: URL, _ world: LocalWorld, _ owner: String, _ live: Bool, _ page: Int,
                             token: String) throws -> (MutationLog, UploadWorker, LocalSync) {
        let log = try MutationLog(directory: folder, ownerId: owner)
        let worker = UploadWorker(log: log, transport: LocalTransport(world: world), currentUserId: { owner },
                                  retryDelays: [.seconds(3600)])
        let sync = try LocalSync(directory: folder.appendingPathComponent("synced"), log: log,
                                 config: SupabaseConfig(url: URL(string: "https://db.example.test")!, anonKey: "anon"), live: live,
                                 accessToken: { bearer(token) }, send: { try await world.send($0) }, pageLimit: page,
                                 retryDelays: [], onChange: {})
        return (log, worker, sync)
    }

    /// Nothing is closed or flushed: what is on disk is what there is.
    func relaunch() throws { (log, worker, sync) = try Self.open(folder, world, owner, live, page, token: tokenOf) }

    // MARK: Using it

    func start(_ session: String, day: String? = nil, at: String = "2026-12-08T09:00:00.000Z") throws {
        try SessionWrites.startSession(log, SessionInsert(id: session, plannedWorkoutId: day, startedAt: at))
    }

    @discardableResult
    func set(_ id: String, in session: String, _ exercise: String = "squat", index: Int = 0, kg: Double = 100) throws -> SetRow {
        let row = SetRow(id: id, sessionId: session, exerciseId: exercise, prescriptionId: nil, setIndex: index, setType: .working,
                         loadKg: kg, reps: 5, performedAt: "2026-12-08T09:0\(index % 10):00.000Z", restSecondsActual: nil,
                         loadEntry: "total", enteredLoad: kg, enteredUnit: "kg", rpe: nil, durationSeconds: nil)
        try SessionWrites.logSet(log, row)
        return row
    }

    func correct(_ row: SetRow, kg: Double) throws -> SetRow {
        try SessionWrites.correct(log, original: row, built: buildSetLoad(typedValue: kg, typedUnit: .kg, loadEntry: .total),
                                  reps: row.reps, setType: row.setType, rpe: nil)!
    }

    func sets(_ session: String) async -> [LoggedSet]? { await sync.session(session, identityMatches: true)?.value.sets }

    /// Upload and pull, both to the end.
    func settle() async {
        await worker.flush()
        await sync.pull()
    }
}

extension LocalWorld {
    /// A confirmed program with one day of two exercises, and their names.
    func plan() {
        write("exercises", "squat", ["name": "Squat", "equipment": "barbell"])
        write("exercises", "press", ["name": "Press", "equipment": "dumbbell"])
        write("programs", "p", ["name": "Base", "confirmed_at": "2026-12-01T00:00:00+00:00", "discarded_at": nil])
        day("mon", "2026-12-07", ["squat", "press"])
    }

    func day(_ id: String, _ date: String, _ exercises: [String]) {
        for (i, e) in exercises.enumerated() {
            write("prescriptions", "\(id)-\(i)", ["planned_workout_id": id, "exercise_id": e, "position": i, "sets": 3, "reps_min": 5,
                                                  "reps_max": 5, "load_kg": 100, "set_type": "working", "tracking": "reps"])
        }
        write("planned_workouts", id, ["program_id": "p", "day_index": 0, "label": "Day \(id)", "scheduled_date": date,
                                       "is_template": false, "discarded_at": nil])
    }
}
