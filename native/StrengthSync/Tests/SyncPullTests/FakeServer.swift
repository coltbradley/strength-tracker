// A model of the server's half (20261208010100_sync_pull.sql) for what a
// recording cannot do: writes between any two requests, transactions that
// commit out of order, prunes and rebases at any moment. RecordedServerTests
// holds the engine to the real one.

import Foundation
@testable import SyncPull
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct FakeServer: Sendable {
    struct Key: Hashable, Comparable, Sendable {
        var table: String, k: String
        static func < (a: Key, b: Key) -> Bool { (a.table, a.k) < (b.table, b.k) }
    }
    struct Entry: Sendable { var txid: Int, seq: Int }

    static let tables = [
        "client_mutations": "my_mutations", "programs": "my_plan", "user_config": "my_config", "sets": "my_training",
        "sessions": "my_training", "exercises": "library", "bodyweight_log": "my_body", "activities": "my_endurance",
    ]
    var rows: [Key: Int] = [:]
    var log: [Key: Entry] = [:]
    var versions: [String: Int] = [:]
    var epoch = 1
    var horizon = 0
    private var nextTxid = 100
    private var seq = 0
    private var open: Set<Int> = []

    // Transactions. `begin` takes a number; `commit` makes the writes visible.
    mutating func begin() -> Int {
        nextTxid += 1
        open.insert(nextTxid - 1)
        return nextTxid - 1
    }

    /// `value` nil deletes the row.
    mutating func commit(_ tx: Int, _ writes: [(String, String, Int?)]) {
        for (table, k, value) in writes {
            let key = Key(table: table, k: k)
            rows[key] = value
            seq += 1
            // Compaction only moves an entry forward.
            let was = log[key]
            log[key] = Entry(txid: max(was?.txid ?? 0, tx), seq: tx > (was?.txid ?? 0) ? seq : max(seq, was!.seq))
        }
        open.remove(tx)
    }

    mutating func write(_ writes: (String, String, Int?)...) { commit(begin(), writes) }

    mutating func bump(_ stream: String) { versions[stream, default: 1] += 1 }

    /// Every tombstone so far is past its 90 days.
    mutating func prune() {
        for (key, entry) in log where rows[key] == nil {
            horizon = max(horizon, entry.txid)
            log[key] = nil
        }
    }

    mutating func rebase() {
        let tx = begin()
        log = [:]
        for key in rows.keys.sorted() { seq += 1; log[key] = Entry(txid: tx, seq: seq) }
        open.remove(tx)
        horizon = 0
        epoch += 1
    }

   
    var contents: [String: String] {
        Dictionary(uniqueKeysWithValues: rows.map { ("\($0.key.table) \($0.key.k)", canonical(Self.row($0.key, $0.value))) })
    }

    static func row(_ key: Key, _ value: Int) -> [String: Any] { ["id": key.k, "user_id": alice, "v": value] }

    func answer(_ request: URLRequest) -> (Data, Int) {
        let body = try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let cursor = body["p_cursor"] as! [String: Any]
        let limit = body["p_limit"] as! Int, streams = body["p_streams"] as! [String]
        func number(_ name: String) -> Int? { (cursor[name] as? String).flatMap(Int.init) }
        func reply(_ object: [String: Any]) -> (Data, Int) {
            (Data(canonical(object.merging(["at": "2026-12-08T10:00:00+00:00"]) { a, _ in a }).utf8), 200)
        }
        let version = streams.reduce(0) { $0 + (versions[$1] ?? 1) }
        let w = number("w") ?? 0, nw = number("nw") ?? open.min() ?? nextTxid
        let t = number("t") ?? 0, s = number("s") ?? 0, h = number("h") ?? horizon
        var why: String?
        if !cursor.isEmpty {
            if cursor["e"] as? String != "\(epoch)" { why = "epoch" } else if cursor["v"] as? Int != version { why = "schema" }
        }
        if why == nil, (w > 0 && w <= horizon) || (w == 0 && horizon > h && horizon >= nw) { why = "retention" }
        if let why { return reply(["changes": [Any](), "cursor": [String: Any](), "done": false, "reset": true, "reset_reason": why]) }

        let entries = log.filter { streams.contains(Self.tables[$0.key.table]!) && $0.value.txid >= w && ($0.value.txid, $0.value.seq) > (t, s) }
            .sorted { ($0.value.txid, $0.value.seq) < ($1.value.txid, $1.value.seq) }
        var page = Array(entries.prefix(limit))
        let more = page.count == limit
        if more { page += entries.dropFirst(limit).prefix { $0.value.txid == page.last!.value.txid }.prefix(limit * 4) }
        let changes: [Any] = page.map(\.key).sorted().map { key in
            ["t": key.table, "k": key.k, "r": rows[key].map { Self.row(key, $0) as Any } ?? NSNull()]
        }
        var next: [String: Any] = ["e": "\(epoch)", "v": version, "w": "\(more ? w : nw)"]
        if more {
            next.merge(["nw": "\(nw)", "t": "\(page.last!.value.txid)", "s": "\(page.last!.value.seq)", "h": "\(h)"]) { a, _ in a }
        }
        return reply(["changes": changes, "cursor": next, "done": !more, "reset": false])
    }
}

struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
