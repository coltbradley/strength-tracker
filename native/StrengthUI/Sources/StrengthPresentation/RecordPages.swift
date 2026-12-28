// The rows behind a lift's page and a session's (`RecordReads`), turned into
// what `LiftPage` and `SessionPage` are made from, and the words around them
// that every device shows alike.

import Foundation
import StrengthCore
import StrengthReads

/// What the record's pages say besides their numbers.
public enum RecordWords {
    /// A lift whose name is not known here. Never its id, which is no name.
    public static let unnamed = "Exercise"
    public static let noSetsForLift = "No sets saved for this lift yet."
    public static let noSetsInSession = "No sets in this session."
    public static let longLog = "This is a long log: a record from its oldest part may be missing here."
    public static let recentSessions = "Recent sessions"
    public static let recordsOnly = "Rep records"
    public static let everyLoad = "Best set at each load"
    public static let skipped = "Skipped"

    public static func skip(_ name: String?, warmupsOnly: Bool, reason: String?) -> String {
        (name ?? unnamed) + (warmupsOnly ? " · warm-ups" : "") + (reason.map { " · \($0)" } ?? "")
    }

    /// "150 of 165 kg" is the view's own best of 45 days; the date is the coach's or none.
    public static func goal(_ g: GoalProgress, unit: LoadUnit, today: String) -> String {
        let target = DisplayLoad.formatLoadWithUnit(g.targetE1rmKg, unit)
        let now = g.recentBestE1rmKg.map { "Best of the last 45 days \(DisplayLoad.formatLoadWithUnit($0, unit))" } ?? "No estimate in the last 45 days"
        return "Goal \(target)" + (g.targetDate.map { " by \(Dates.day($0, today: today))" } ?? "") + ". \(now)."
    }
}

extension RecordSet {
    /// nil when its time or its kind cannot be read.
    public init?(_ r: LoggedRow) {
        guard let at = Dates.instant(r.performedAt), let type = SetType(rawValue: r.setType) else { return nil }
        self.init(id: r.id, sessionId: r.sessionId, exerciseId: r.exerciseId, at: at, type: type,
                  set: WrittenSet(kg: r.loadKg, entry: r.loadEntry, enteredLoad: r.enteredLoad, enteredUnit: r.enteredUnit, reps: r.reps,
                                  seconds: r.durationSeconds),
                  rpe: r.rpe)
    }
}

extension LiftFacts {
    public init(_ r: LiftRecord) {
        self.init()
        estimates = r.recent.compactMap(Self.estimate)
        best = r.best.flatMap(Self.estimate)
        points = r.points.compactMap(Self.best)
        records = r.records.compactMap(Self.best)
        sets = r.sets.compactMap { RecordSet($0) }
        hasOlderSets = r.hasOlderSets
        weeks = r.weeks
        goalKg = r.goal?.targetE1rmKg
    }

    static func estimate(_ e: BestE1rmPoint) -> LiftEstimate? {
        Dates.instant(e.performedAt).map { LiftEstimate(sessionId: e.sessionId, at: $0, kg: e.bestE1rmKg) }
    }

    public static func best(_ p: RepRecord) -> LiftBest? {
        Dates.instant(p.performedAt).map {
            LiftBest(kind: p.kind, kg: p.loadKg, isSeconds: p.measure == "seconds", sessionId: p.sessionId, at: $0, value: Int(p.bestValue))
        }
    }
}

extension PlannedRow {
    /// One a prescription, in the order they were first answered.
    public static func lifts(_ rows: [PlannedRow]) -> [AskedLift] {
        var order: [String] = []
        var by: [String: [PlannedRow]] = [:]
        for r in rows {
            if by[r.prescriptionId] == nil { order.append(r.prescriptionId) }
            by[r.prescriptionId, default: []].append(r)
        }
        return order.compactMap { id in
            guard let all = by[id], let r = all.first else { return nil }
            // One side says "per hand" and the other says nothing: the numbers may be on different scales.
            let isUnclear = all.contains { ($0.loadEntry == "per_side" && $0.loggedEntry == nil) || ($0.loadEntry == nil && $0.loggedEntry == "per_side") }
            let load = r.loadKg.map { WrittenSet(kg: $0, entry: r.loadEntry, enteredLoad: r.enteredLoad, enteredUnit: r.enteredUnit, reps: 0) }
            return AskedLift(id: id, exerciseId: r.exerciseId, sets: r.sets, repsMin: r.repsMin, repsMax: r.repsMax,
                             tracking: r.tracking, load: load, isLoadUnclear: isUnclear)
        }
    }
}

/// One past session as its page shows it.
public struct SessionRead: Equatable, Sendable {
    public struct Skip: Equatable, Sendable, Identifiable {
        public var id: String
        public var words: String
        public init(id: String, words: String) {
            self.id = id
            self.words = words
        }
    }

    public var title: String
    /// "Tue 22 Dec · 70 min · 18 sets · RPE 7".
    public var line: String
    /// What the lifter wrote about the session.
    public var note: String?
    public var page: SessionPage
    public var names: [String: String]
    public var skips: [Skip]
    public var isEmpty: Bool { page.lifts.isEmpty }

    /// nil when the session is not there any more.
    public static func build(_ r: SessionRecord, unit: LoadUnit, today: String, timeZone: TimeZone) -> SessionRead? {
        guard let s = r.session, let started = Dates.instant(s.startedAt) else { return nil }
        let names = Dictionary(r.exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let notes = Dictionary(r.notes.map { ($0.setId, $0.note) }, uniquingKeysWith: { a, _ in a })
        let page = SessionPage.build(sets: r.sets.compactMap { RecordSet($0) }, notes: notes, planned: PlannedRow.lifts(r.planned), unit: unit)
        let line = SessionPage.line(day: Dates.localDate(started, timeZone), started: started, ended: s.endedAt.flatMap(Dates.instant),
                                    sets: r.sets.count, rpe: s.sessionRpe, today: today)
        return SessionRead(
            title: SessionPage.title(session: s.id, label: r.day.map { DayTitle.of($0.label, index: $0.dayIndex) }, lifts: page.lifts.compactMap { names[$0.id] }),
            line: line, note: s.notes.flatMap { $0.isEmpty ? nil : $0 }, page: page, names: names,
            skips: r.skips.map { Skip(id: $0.id, words: RecordWords.skip(names[$0.exerciseId], warmupsOnly: $0.scope == "warmups", reason: $0.reason)) })
    }
}
