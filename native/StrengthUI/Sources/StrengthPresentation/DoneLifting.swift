// Finished lifting sessions on the days they were done, for the days of
// Program that the plan alone would leave empty. From Record's own list.

import Foundation
import StrengthCore

public struct DoneLifting: Equatable, Sendable, Identifiable {
    /// The session.
    public var id: String
    /// The planned day it belongs to, whatever date the plan has it on.
    public var plannedId: String?
    /// "Barbell Squat, Dumbbell Row", in the order they were finished.
    public var lifts: String
    /// "1 h 10 min · 18 sets".
    public var facts: String

    public var spoken: String { lifts.isEmpty ? "Lifting done" : "Lifting done: \(lifts)" }

    /// By the day each began on in `timeZone`, first to last. An open session is not done, and one
    /// with no sets is nothing to show. `isWhole`: false when old sets may not have been
    /// read, so that a session of which none is known is not taken for empty.
    public static func byDay(_ sessions: [(session: PastSession, plannedId: String?)], isWhole: Bool, timeZone: TimeZone) -> [String: [DoneLifting]] {
        var out: [String: [DoneLifting]] = [:]
        for (s, plannedId) in sessions.sorted(by: { ($0.session.started, $0.session.id) < ($1.session.started, $1.session.id) }) {
            guard let ended = s.ended, s.sets.map({ $0 > 0 }) ?? !isWhole else { continue }
            let facts = [SessionWords.duration(ended.timeIntervalSince(s.started)), s.sets.map { SessionWords.counts(sets: $0, warmups: 0) }]
            out[Dates.localDate(s.started, timeZone), default: []].append(
                DoneLifting(id: s.id, plannedId: plannedId, lifts: s.lifts.joined(separator: ", "), facts: facts.compactMap { $0 }.joined(separator: " · ")))
        }
        return out
    }

    /// Those on `days` that no planned day on screen stands for. `planned`: the days of the plan
    /// shown, nil until all of them were read; till then one that belongs to a day waits.
    public static func besidePlan(_ all: [String: [DoneLifting]], on days: [String], planned: Set<String>?) -> [String: [DoneLifting]] {
        var out: [String: [DoneLifting]] = [:]
        for day in days {
            let own = (all[day] ?? []).filter { s in
                guard let id = s.plannedId else { return true }
                return planned.map { !$0.contains(id) } ?? false
            }
            if !own.isEmpty { out[day] = own }
        }
        return out
    }

    /// The plan's counts, and beside them what was done with no plan: "5 done · 2 unplanned".
    public static func summary(_ plan: String, _ days: [String: [DoneLifting]], where isShown: (String) -> Bool) -> String {
        let n = days.filter { isShown($0.key) }.values.joined().filter { $0.plannedId == nil }.count
        return [plan, n == 0 ? "" : "\(n) unplanned"].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
