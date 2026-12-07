// "Last time": the previous SESSION's sets of a movement (pwa/src/lib/data.ts
// scanLastActuals). Newest working set per exercise across past sessions,
// falling back to the newest set of any type, with that session's run (at
// most six sets) in the order they were done.

import Foundation

public struct LastActual: Codable, Equatable, Sendable {
    /// The newest set of the run (what a prefill would quote).
    public var top: SetRow
    /// That session's sets of this exercise, oldest first, at most six.
    public var run: [SetRow]
    public init(top: SetRow, run: [SetRow]) {
        self.top = top
        self.run = run
    }
}

public enum LastActuals {
    public static let runCap = 6

    /// `rows` newest first (performed_at desc, id desc), as v_live_sets is read.
    public static func build(_ rows: [SetRow], excludingSession: String?) -> [String: LastActual] {
        var best: [String: (session: String, sets: [SetRow])] = [:]
        var any: [String: (session: String, sets: [SetRow])] = [:]
        func add(_ into: inout [String: (session: String, sets: [SetRow])], _ r: SetRow) {
            guard let cur = into[r.exerciseId] else {
                into[r.exerciseId] = (r.sessionId, [r])
                return
            }
            guard cur.session == r.sessionId, cur.sets.count < runCap else { return }
            into[r.exerciseId]!.sets.append(r)
        }
        var seen = Set<String>()
        for r in rows {
            guard seen.insert(r.id).inserted, r.sessionId != excludingSession else { continue }
            add(&any, r)
            if r.setType == .working { add(&best, r) }
        }
        var out: [String: LastActual] = [:]
        for (id, b) in any { out[id] = LastActual(top: b.sets[0], run: b.sets.reversed()) }
        for (id, b) in best { out[id] = LastActual(top: b.sets[0], run: b.sets.reversed()) }
        return out
    }
}
