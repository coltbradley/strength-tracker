// What a lift's bests are read against (StrengthCore's Bests): its live sets,
// this phone's log over them, and the record views for a log longer than one
// read of sets.

import CoreBridge
import Foundation
import StrengthPresentation
import StrengthStore

public extension PastSet {
    /// nil when its time cannot be read.
    init?(_ s: SetRow) {
        guard let r = RecordSet(s) else { return nil }
        self.init(r)
    }

    init(_ r: RecordSet) { self.init(id: r.id, sessionId: r.sessionId, at: r.at, type: r.type, set: r.set) }
}

public extension RecordSource {
    /// Everything done of one lift, or nil when any of it could not be read
    /// afresh: a best said from half a past may be no best.
    /// `session` is judged by its own live sets, so its records are left out.
    func history(of exerciseId: String, besides session: String, log: [Mutation]) async -> LiftHistory? {
        guard let read = await liftSets(exerciseId: exerciseId), read.stale == nil else { return nil }
        let rows = read.value.rows
        let sets = Records.overlaySets(rows, exerciseId: exerciseId, log: log, readAt: read.fetchedAt).map(PastSet.init)
        guard read.value.hasOlder else { return LiftHistory(sets: sets) }
        guard let records = await lift(exerciseId: exerciseId), records.stale == nil, !records.value.truncated else { return nil }
        let known = Dictionary(grouping: rows, by: \.sessionId).mapValues { Set($0.map(\.loadKg)) }
        return LiftHistory(sets: sets, older: records.value.reps.compactMap { r in
            guard r.measure == "reps", r.sessionId != session, known[r.sessionId]?.contains(r.loadKg) != true else { return nil }
            return LiftHistory.RepBest(kg: r.loadKg, reps: Int(r.bestValue))
        })
    }
}
