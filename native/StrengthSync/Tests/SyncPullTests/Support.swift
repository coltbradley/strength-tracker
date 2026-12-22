import Foundation
import GRDB
import StrengthReads
import Testing
@testable import SyncPull
@testable import SyncedStore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

let alice = "aaaaaaaa-0000-4000-8000-000000000001"
let bob = "bbbbbbbb-0000-4000-8000-000000000002"

final class Folder: Sendable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("sync-pull-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: url) }
    func open(_ owner: String = alice) throws -> LocalStore { try LocalStore(directory: url, owner: owner) }
}

/// A value shared with a `@Sendable` closure.
final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    @discardableResult
    func with<R>(_ body: (inout T) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
    var now: T { with { $0 } }
}

/// An unsigned token whose `sub` is `owner`. Only the server checks more.
func token(for owner: String) -> String {
    let claims = Data(#"{"sub":"\#(owner)"}"#.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    return "header.\(claims).signature"
}

let config = PostgRESTConfig(url: URL(string: "https://db.example.test")!, anonKey: "anon")

func engine(_ store: LocalStore, limit: Int = 1000, groups: [StreamGroup] = StreamGroup.all, retries: Int = 0,
            token bearer: @escaping @Sendable () async throws -> String = { token(for: alice) },
            sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in },
            send: @escaping HTTPSend) -> PullEngine {
    PullEngine(store: store, config: config, accessToken: bearer, send: send, groups: groups, pageLimit: limit,
               retryDelays: Array(repeating: .seconds(1), count: retries), sleep: sleep)
}

/// One text per JSON value, whatever order its keys came in.
func canonical(_ value: Any) -> String {
    let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
    return String(decoding: data, as: UTF8.self)
}

func canonical(_ text: String) -> String {
    canonical(try! JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed))
}

extension LocalStore {
    /// "table key" to the row's canonical JSON, for every row here.
    func contents() throws -> [String: String] {
        try db.read { db in
            var all: [String: String] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT tbl, k, r FROM synced_rows") {
                all["\(row["tbl"] as String) \(row["k"] as String)"] = canonical(row["r"] as String)
            }
            return all
        }
    }
}

/// Fails with the first few differences rather than two whole stores.
func expectSame(_ local: [String: String], _ server: [String: String], _ when: String,
                sourceLocation: SourceLocation = #_sourceLocation) {
    let wrong = Set(local.keys).union(server.keys).filter { local[$0] != server[$0] }.sorted()
    #expect(wrong.isEmpty, "\(when): \(wrong.prefix(5).map { "\($0): here \(local[$0] ?? "-"), server \(server[$0] ?? "-")" })",
            sourceLocation: sourceLocation)
}
