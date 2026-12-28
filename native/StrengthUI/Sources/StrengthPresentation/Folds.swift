// The sections a person can close: which start closed, what was chosen on this
// device, and the line a closed one says in place of what it holds.

import Foundation
import StrengthCore

/// A kind of section, never one item: the choice for a planned day holds for every day.
public struct Fold: Equatable, Sendable {
    public let id: String
    public let startsOpen: Bool

    init(_ id: String, startsOpen: Bool) {
        self.id = id
        self.startsOpen = startsOpen
    }

    /// The exercises of a planned day, on Program.
    public static let planDay = Fold("plan-day", startsOpen: true)
    /// The lifts of a finished workout, all of them at once.
    public static let sessionLifts = Fold("session-lifts", startsOpen: true)
    /// The recorded moves of a season, below its phases.
    public static let phaseMoves = Fold("phase-moves", startsOpen: false)
    public static let loadFormula = Fold("load-formula", startsOpen: false)

    /// A block of Trends. What is worth noticing has none: it is never folded away.
    public static func trends(_ block: TrendsBlock) -> Fold { Fold("trends-\(block.rawValue)", startsOpen: true) }

    /// The list under one chart ("distance").
    public static func list(_ chart: String) -> Fold { Fold("list-\(chart)", startsOpen: false) }
}

/// Every choice in one stored string, "plan-day=closed,phase-moves=open". Only
/// what differs from how a section starts is kept.
public enum Folds {
    public static let key = "folds"

    public static func isOpen(_ fold: Fold, in stored: String) -> Bool {
        switch read(stored)[fold.id] {
        case "open"?: true
        case "closed"?: false
        default: fold.startsOpen
        }
    }

    public static func setting(_ fold: Fold, open: Bool, in stored: String) -> String {
        var all = read(stored)
        all[fold.id] = open == fold.startsOpen ? nil : open ? "open" : "closed"
        return all.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
    }

    private static func read(_ stored: String) -> [String: String] {
        stored.split(separator: ",").reduce(into: [:]) { all, part in
            let pair = part.split(separator: "=")
            if pair.count == 2 { all[String(pair[0])] = String(pair[1]) }
        }
    }

    // MARK: What a closed section says

    /// "Back Squat, Bench Press · 2 notes from your coach". A note is never out of sight unsaid.
    public static func lifts(_ names: [String], notes: Int) -> String {
        names.joined(separator: ", ") + (notes == 0 ? "" : " · \(TrendsText.count(notes, "note")) from your coach")
    }

    /// "26 weeks, back to Mon 6 Jul", for rows with the newest first.
    public static func span(_ rows: [WeekText], _ one: String) -> String? {
        guard let oldest = rows.last?.title.components(separatedBy: " · ").first else { return nil }
        let day = oldest.replacingOccurrences(of: "Week of ", with: "").components(separatedBy: ",")[0]
        return rows.count == 1 ? day : "\(TrendsText.count(rows.count, one)), back to \(day)"
    }

    /// "2 of 3 were met".
    public static func met(_ groups: [ConditionGroup]) -> String {
        let rows = groups.flatMap(\.rows), met = rows.filter { $0.state == .met }.count
        return "\(met) of \(rows.count) \(rows.count == 1 ? "was" : "were") met"
    }

    /// What the conditions are, while nobody has checked them.
    public static func conditions(_ groups: [ConditionGroup]) -> String { groups.flatMap(\.rows).map(\.title).joined(separator: " · ") }

    /// The newest move: "Moved from A to B · Mon 2 Nov".
    public static func newest(_ moves: [TransitionRow]) -> String? { moves.first.map { "\($0.title) · \($0.when)" } }
}

extension StrengthPanelModel {
    /// "Up: Back Squat. Steady: Bench Press and Deadlift."
    public var line: String {
        let said = ["Up", "Steady", "Down"].compactMap { status -> String? in
            let names = lifts.filter { $0.status == status }.map(\.name)
            return names.isEmpty ? nil : "\(status): \(TrendsText.list(names))."
        }
        if !said.isEmpty { return said.joined(separator: " ") }
        return lifts.isEmpty ? Self.empty : lifts.map { "\($0.name) \($0.value)" }.joined(separator: " · ")
    }
}

extension BodyModel {
    /// "Sleep 7 h 10 min · HRV 52 ms".
    public var line: String { rows.prefix(3).map { "\($0.title) \($0.value)" }.joined(separator: " · ") }
}

extension SessionPage.Lift {
    /// Sets that are not saved, or that need looking at, are never folded away.
    public var staysOpen: Bool { !unsaved.isEmpty }

    /// "3 sets, best 110 kg × 5 · +2.5 kg at the same reps · 1 note".
    public func line(best new: String?, last: LastTime?) -> String {
        [best.map { "\(counted), best \($0)" } ?? counted, new ?? last?.headline,
         notes.isEmpty ? nil : TrendsText.count(notes.count, "note")].compactMap { $0 }.joined(separator: " · ")
    }
}
