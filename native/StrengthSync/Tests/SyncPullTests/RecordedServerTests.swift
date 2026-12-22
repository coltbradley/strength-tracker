// The engine against what the real `sync_pull` answered, over the whole
// migration chain (scripts/build-sync-pull-fixtures.mjs records it;
// scripts/sync-pull-fixtures.test.mjs fails when it is out of date).

import Foundation
import Testing
@testable import SyncPull
@testable import SyncedStore

@Suite struct RecordedServerTests {
    let folder = Folder()

    struct Call: Sendable { var request: String, response: String }

    static func recording() throws -> [String: Any] {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/sync-pull.json")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    /// Every stream the server has is in exactly one group.
    @Test func theGroupsCoverEveryStreamOnce() throws {
        let streams = try Self.recording()["streams"] as! [String]
        #expect(StreamGroup.all.flatMap(\.streams).sorted() == streams.sorted())
        #expect(StreamGroup.all[0].streams == ["my_mutations"], "the ledger first (contract section 3)")
        #expect(StreamGroup.all[1].streams == ["my_config", "my_plan"], "then the first screen (section 4)")
    }

    /// Two accounts, one folder, eleven passes in the order they were recorded.
    /// The app is restarted before each: only the files carry anything over.
    /// Each request must be the recorded one, and after each pass the store must
    /// hold exactly the rows RLS lets that account select.
    @Test func everyRecordedPassEndsAsTheServerHasIt() async throws {
        for scenario in try Self.recording()["scenarios"] as! [[String: Any]] {
            let name = scenario["name"] as! String, owner = scenario["owner"] as! String
            let calls = (scenario["calls"] as! [[String: Any]]).map { Call(request: $0["request"] as! String, response: $0["response"] as! String) }
            let store = try folder.open(owner)
            let made = Box(0)
            let engine = engine(store, limit: 12, token: { token(for: owner) }) { request in
                let i = made.with { $0 += 1; return $0 - 1 }
                guard i < calls.count else { throw URLError(.networkConnectionLost) }
                let sent = String(decoding: request.httpBody!, as: UTF8.self)
                #expect(canonical(sent) == canonical(calls[i].request), "\(name), request \(i)")
                return (Data(calls[i].response.utf8), 200)
            }
            let result = await engine.pull()

            if scenario["killed"] as! Bool {
                #expect(!result.isWhole && Array(result.failures.values) == [.noAnswer], "\(name): \(result)")
                #expect(made.now == calls.count + 1, "\(name)")
            } else {
                #expect(result.isWhole, "\(name): \(result)")
                #expect(made.now == calls.count, "\(name)")
                var expected: [String: String] = [:]
                for (table, rows) in scenario["rows"] as! [String: [String: Any]] {
                    for (key, row) in rows { expected["\(table) \(key)"] = canonical(row) }
                }
                expectSame(try store.contents(), expected, name)
                for (session, sets) in scenario["liveSets"] as! [String: [String]] {
                    #expect(try store.liveSets(session: session).map(\.id) == sets, "\(name): v_live_sets of \(session)")
                }
            }
            try store.close()
        }
    }

    @Test func aNumberKeepsTheDigitsPostgresSent() async throws {
        let scenarios = try Self.recording()["scenarios"] as! [[String: Any]]
        let text = scenarios.flatMap { $0["calls"] as! [[String: Any]] }.map { $0["response"] as! String }
            .first { $0.contains(#""nested": [1.50, null, "x"]"#) }
        let store = try folder.open()
        let position = try await store.apply(PullPage(Data(#require(text).utf8)), to: StreamGroup.all[2], from: store.position(of: StreamGroup.all[2]))
        #expect(!position.isStart)
        #expect(try store.row("sync_probe_things", "0000aaaa-0000-4000-8000-0000000000a1")?.contains(#"[1.50,null,"x"]"#) == true)
    }
}
