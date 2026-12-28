// A past session in words: its line, its name, and what was done, planned,
// noted and not yet saved for each lift. The Record list uses the same line and name.

import Foundation
import StrengthCore

/// One logged set, as the record's pages need it.
public struct RecordSet: Equatable, Sendable, Identifiable {
    public var id: String
    public var sessionId: String
    public var exerciseId: String
    public var at: Date
    public var type: SetType
    public var set: WrittenSet
    public var rpe: Double?
    /// Why it is not proven saved ("On this phone"); nil once it is.
    public var unsaved: String?

    public init(id: String, sessionId: String, exerciseId: String, at: Date, type: SetType, set: WrittenSet, rpe: Double? = nil,
                unsaved: String? = nil) {
        self.id = id
        self.sessionId = sessionId
        self.exerciseId = exerciseId
        self.at = at
        self.type = type
        self.set = set
        self.rpe = rpe
        self.unsaved = unsaved
    }
}

/// What the plan asked of one prescription, as it stood that day (`v_adherence`).
public struct AskedLift: Equatable, Sendable, Identifiable {
    public var id: String
    public var exerciseId: String
    /// nil when the plan's row could not be read.
    public var sets: Int?
    public var repsMin: Int
    public var repsMax: Int
    /// "reps", "done" or "time".
    public var tracking: String?
    /// The planned load; nil when none was set.
    public var load: WrittenSet?
    /// The plan and the log do not both say whether the number is one hand's.
    public var isLoadUnclear: Bool

    public init(id: String, exerciseId: String, sets: Int?, repsMin: Int, repsMax: Int, tracking: String?, load: WrittenSet?, isLoadUnclear: Bool) {
        self.id = id
        self.exerciseId = exerciseId
        self.sets = sets
        self.repsMin = repsMin
        self.repsMax = repsMax
        self.tracking = tracking
        self.load = load
        self.isLoadUnclear = isLoadUnclear
    }
}

public struct SessionPage: Equatable, Sendable {
    public struct Line: Equatable, Sendable, Identifiable {
        public var id: Int
        /// "Warm-up" or "Back-off"; nil for the work itself.
        public var label: String?
        public var words: String
        /// "RPE 8, 9 · 1 set not rated"; nil when none was rated.
        public var rpe: String?
    }
    public struct Note: Equatable, Sendable, Identifiable {
        public var id: String
        /// The set it is about: "110 kg × 4".
        public var set: String
        public var text: String
    }
    /// One set by itself, to choose it by: "Set 2 · 110 kg × 5 · RPE 8".
    public struct OneSet: Equatable, Sendable, Identifiable {
        public var id: String
        public var words: String
    }
    public struct Lift: Equatable, Sendable, Identifiable {
        /// The exercise.
        public var id: String
        public var sets: [OneSet]
        public var lines: [Line]
        public var notes: [Note]
        public var planned: String?
        /// "1 set: On this phone".
        public var unsaved: [String]
        /// "3 sets + 1 warm-up".
        public var counted: String
        /// "110 kg × 5"; nil where nothing was lifted, held or counted.
        public var best: String?
    }

    public var lifts: [Lift]
    static let warmUp = "Warm-up"

    /// `sets` in the order they were done.
    public static func build(sets: [RecordSet], notes: [String: String], planned: [AskedLift], unit: LoadUnit) -> SessionPage {
        var order: [String] = []
        var by: [String: [RecordSet]] = [:]
        for s in sets {
            if by[s.exerciseId] == nil { order.append(s.exerciseId) }
            by[s.exerciseId, default: []].append(s)
        }
        return SessionPage(lifts: order.map { id in
            let done = by[id] ?? []
            return Lift(id: id, sets: one(done, unit), lines: lines(done, unit), notes: done.compactMap { s in
                notes[s.id].flatMap { $0.isEmpty ? nil : Note(id: s.id, set: SetWords.one(s.set, unit), text: $0) }
            }, planned: plan(planned.filter { $0.exerciseId == id }, unit), unsaved: unsaved(done), counted: counted(done),
                        best: LastTime.best(LastTime.work(done)).map { SetWords.one($0.set, unit) })
        })
    }

    static func counted(_ sets: [RecordSet]) -> String {
        let warmups = sets.filter { $0.type == .warmup }.count
        return SessionWords.counts(sets: sets.count - warmups, warmups: warmups)
    }

    /// Warm-ups and sets are numbered apart, as in the live workout.
    static func one(_ sets: [RecordSet], _ unit: LoadUnit) -> [OneSet] {
        var warmups = 0, work = 0
        return sets.map { s in
            let isWarmup = s.type == .warmup
            if isWarmup { warmups += 1 } else { work += 1 }
            return OneSet(id: s.id, words: "\(SessionWords.place(isWarmup: isWarmup, number: isWarmup ? warmups : work)) · "
                + SetWords.one(s.set, unit) + SessionWords.tail(rpe: s.rpe, type: isWarmup ? nil : s.type))
        }
    }

    /// Neighbours of one kind on one line: the warm-up, the work, the back-off.
    static func lines(_ sets: [RecordSet], _ unit: LoadUnit) -> [Line] {
        var runs: [[RecordSet]] = []
        for s in sets {
            if runs.last?.last?.type == s.type { runs[runs.count - 1].append(s) } else { runs.append([s]) }
        }
        return runs.enumerated().map { i, run in
            let label: String? = switch run[0].type {
            case .warmup: warmUp
            case .backoff: "Back-off"
            case .working: nil
            }
            return Line(id: i, label: label, words: SetWords.many(run.map(\.set), unit), rpe: rpe(run))
        }
    }

    /// The ratings there are, and how many sets have none: unrated is not easy.
    static func rpe(_ sets: [RecordSet]) -> String? {
        let rated = sets.compactMap(\.rpe)
        guard !rated.isEmpty else { return nil }
        let missing = sets.count - rated.count
        return "RPE " + rated.map(JSNumber.string).joined(separator: ", ") + (missing == 0 ? "" : " · \(TrendsText.count(missing, "set")) not rated")
    }

    static func unsaved(_ sets: [RecordSet]) -> [String] {
        var order: [String] = [], count: [String: Int] = [:]
        for why in sets.compactMap(\.unsaved) {
            if count[why] == nil { order.append(why) }
            count[why, default: 0] += 1
        }
        return order.map { "\(TrendsText.count(count[$0]!, "set")): \($0)" }
    }

    /// "Planned 3 × 3–5 at 112.5 kg".
    static func plan(_ rows: [AskedLift], _ unit: LoadUnit) -> String? {
        guard !rows.isEmpty else { return nil }
        return "Planned " + rows.map { r in
            let sets = r.sets.map { TrendsText.count($0, "set") }
            let what: String
            switch r.tracking {
            case "done": what = sets ?? "to be done"
            case "time": what = sets.map { "\($0), timed" } ?? "timed"
            default:
                let reps = r.repsMin == r.repsMax ? "\(r.repsMin)" : "\(r.repsMin)–\(r.repsMax)"
                what = r.sets.map { "\($0) × \(reps)" } ?? (reps == "1" ? "1 rep" : "\(reps) reps")
            }
            guard let load = r.load, load.kg > 0, !r.isLoadUnclear, r.tracking != "done" else { return what }
            return "\(what) at \(SetWords.load(load, unit))"
        }.joined(separator: " · ")
    }

    // MARK: Its name and its line

    /// The person's own name for this session, else what it is called without one.
    public static func title(session: String, label: String?, lifts: [String]) -> String {
        GivenNames.current.sessions[session] ?? original(label: label, lifts: lifts)
    }

    /// The day's name, else its first two lifts.
    public static func original(label: String?, lifts: [String]) -> String {
        if let label, !label.isEmpty { return label }
        return lifts.isEmpty ? "Session" : lifts.prefix(2).joined(separator: ", ")
    }

    /// "Tue 22 Dec · 70 min · 18 sets · RPE 7". `sets` nil: not known, so not said.
    public static func line(day: String, started: Date, ended: Date?, sets: Int?, warmups: Int = 0, rpe: Double?, today: String) -> String {
        let length = ended.map { SessionWords.duration($0.timeIntervalSince(started)) }
        return [Dates.day(day, today: today), length ?? "open", sets.map { $0 == 0 ? "no sets" : SessionWords.counts(sets: $0 - warmups, warmups: warmups) },
                rpe.map { "RPE \(JSNumber.string($0))" }].compactMap { $0 }.joined(separator: " · ")
    }
}
