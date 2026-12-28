// The exercise library of the signed-in account, in memory once: every screen
// that finds or shows an exercise reads this one. The index is built off the
// main thread; the rows come from the phone first, then the server.

import CoreBridge
import Foundation
import Observation
import StrengthStore
import StrengthSync

@MainActor @Observable
final class ExerciseShelf {
    private static var open: ExerciseShelf?

    /// The account's shelf. Another account's private exercises are never on it.
    static func of(_ account: Account) -> ExerciseShelf {
        if let open, open.ownerId == account.ownerId { return open }
        let made = ExerciseShelf(ownerId: account.ownerId)
        open = made
        return made
    }

    let ownerId: String
    private(set) var index: ExerciseIndex?
    private(set) var infos: [ExerciseInfo] = []
    /// Bumped with every new index.
    private(set) var revision = 0
    /// Asked and not answered.
    private(set) var failed = false
    /// The lifter's own, newest first.
    private(set) var logged: [RecordRow] = []

    @ObservationIgnored private var byId: [String: ExerciseInfo] = [:]
    @ObservationIgnored private var readAt: Date?
    @ObservationIgnored private var record: Cached<RecordIndex>?

    private init(ownerId: String) { self.ownerId = ownerId }

    func info(_ id: String) -> ExerciseInfo? { byId[id] }

    /// - Parameter fresh: ask the server even if it answered a moment ago.
    func load(_ account: Account, fresh: Bool = false) async {
        let reads = account.reads
        if index == nil {
            let held = await Task.detached(priority: .userInitiated) { reads.heldLibrary() }.value
            if let held, index == nil { await show(held) }
        }
        if !fresh, let readAt, Date().timeIntervalSince(readAt) < 600 { return }
        let read = await reads.exerciseLibrary()
        if let read {
            await show(read.value)
            if read.stale == nil { readAt = read.fetchedAt }
        }
        failed = read == nil
    }

    /// What this lifter has done, for the top of the library and for "similar".
    func loadLogged(_ account: Account) async {
        if let answer = await account.records.recordIndex() { record = answer }
        list(account)
    }

    /// The same with this phone's log as it is now; nothing is asked.
    func list(_ account: Account) {
        guard let index else { return }
        let entries = Records.overlay(record?.value.entries ?? [], log: (try? account.log.all()) ?? [], readAt: record?.fetchedAt)
        let known = entries.filter { index[$0.exerciseId] != nil }
        let names = Dictionary(known.map { ($0.exerciseId, index[$0.exerciseId]?.name ?? "") }, uniquingKeysWith: { a, _ in a })
        logged = Records.lists(known, goals: [], names: names, search: "").recent
    }

    /// One just made is found at once.
    func added(_ x: ExerciseInfo) async {
        if byId[x.id] == nil { await show(infos + [x]) }
    }

    private func show(_ rows: [ExerciseInfo]) async {
        guard rows != infos else { return }
        let built = await Task.detached(priority: .userInitiated) { ExerciseIndex(rows.map(\.libraryLift)) }.value
        infos = rows
        byId = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        index = built
        revision += 1
    }
}

/// What a search is worked out for: it is done again when either changes.
struct LibraryAsk: Hashable {
    var ask: ExerciseIndex.Ask
    var revision: Int
}
