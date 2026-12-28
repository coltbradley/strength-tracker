// "Enough for each muscle?": weekly sets per muscle from
// `v_weekly_fractional_sets`, a row each and eight weeks across. Muscles are
// never added together. A muscle with no row trained nothing that week: 0.

import Foundation
import StrengthReads

public struct MuscleSetsModel: Equatable, Sendable {
    public struct Cell: Equatable, Sendable, Identifiable {
        public var monday: Int
        /// 0 (none) to 4; nil before the first week with a set, where nothing is known.
        public var level: Int?
        /// A full week under the minimum. Never the week still running.
        public var under: Bool
        public var id: Int { monday }
    }
    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var cells: [Cell]
        /// This week's sets so far.
        public var now: String
        public var spoken: String
    }

    public var main: [Row]
    /// The others with a set in these weeks.
    public var others: [Row]
    /// "No sets in 8 weeks: neck and abductors."
    public var untouched: String?
    public var sentence: String
    /// The first week's Monday, "19 Oct".
    public var from: String

    public static let weeks = 8
    public static let empty = "No working sets in the last 8 weeks."
    /// The floor the view itself flags (`below_minimum_dose`).
    static let minimum = "4 sets"
    public static let underKey = "Under 4 in a full week"
    public static let explainer = "A set counts 1 for the muscle it is for and a half for the ones that help."

    static let mainMuscles = ["quadriceps", "hamstrings", "glutes", "calves", "chest", "lats", "middle back", "shoulders"]
    static let otherMuscles = ["triceps", "biceps", "abdominals", "lower back", "traps", "forearms", "adductors", "abductors", "neck"]

    /// nil when no working set was logged in the window.
    public static func build(_ d: MuscleData) -> MuscleSetsModel? {
        let mondays = WeekAxis(d.window).mondays
        let current = Dates.weekStart(d.window.today).flatMap(Dates.dayNumber)
        var sets: [String: [Int: MuscleWeek]] = [:]
        for w in d.weeks {
            guard let monday = Dates.dayNumber(w.weekStart), mondays.contains(monday), w.sets != nil else { continue }
            sets[w.muscle, default: [:]][monday] = w
        }
        guard let first = sets.values.flatMap(\.keys).min() else { return nil }

        func row(_ muscle: String) -> Row {
            let mine = sets[muscle] ?? [:]
            let cells = mondays.map { monday -> Cell in
                guard monday >= first else { return Cell(monday: monday, level: nil, under: false) }
                return Cell(monday: monday, level: level(mine[monday]?.sets ?? 0),
                            under: monday != current && (mine[monday].map(\.belowMinimum) ?? true))
            }
            let now = TrendsText.short(current.flatMap { mine[$0]?.sets } ?? 0)
            let full = mondays.filter { $0 >= first && $0 != current }
            let said = full.map { TrendsText.short(mine[$0]?.sets ?? 0) }
            let under = cells.filter(\.under).count
            return Row(id: muscle, name: name(muscle), cells: cells, now: now, spoken: [
                "\(name(muscle)). This week so far, \(now) sets",
                said.isEmpty ? nil : "Full weeks before, oldest first: \(said.joined(separator: ", "))",
                under == 0 ? nil : "\(TrendsText.count(under, "week")) under \(minimum)",
            ].compactMap { $0 }.joined(separator: ". "))
        }

        let known = Set(mainMuscles + otherMuscles)
        let others = otherMuscles.filter { sets[$0] != nil } + sets.keys.filter { !known.contains($0) }.sorted()
        let none = otherMuscles.filter { sets[$0] == nil }.map { name($0).lowercased() }
        let main = mainMuscles.map(row)
        return MuscleSetsModel(
            main: main, others: others.map(row),
            untouched: none.isEmpty ? nil : "No sets in \(d.window.weeks) weeks: \(TrendsText.list(none, shown: none.count)).",
            sentence: sentence(main, current, first), from: String(Dates.shortDay(Dates.day(fromNumber: mondays[0])).dropFirst(4))
        )
    }

    static func sentence(_ main: [Row], _ current: Int?, _ first: Int) -> String {
        guard let current, first < current else { return "Your first full week is still running." }
        let under = main.filter { r in r.cells.contains { $0.monday == current - 7 && $0.under } }.map { $0.name.lowercased() }
        if under.count == main.count { return "Last week, every one of these was under \(minimum)." }
        if under.isEmpty { return "Last week, each of these had at least \(minimum)." }
        return "Last week, \(TrendsText.list(under)) \(under == ["chest"] || under == ["upper back"] ? "was" : "were") under \(minimum)."
    }

    static func level(_ sets: Double) -> Int { sets <= 0 ? 0 : sets < 4 ? 1 : sets < 8 ? 2 : sets < 12 ? 3 : 4 }

    static func name(_ muscle: String) -> String {
        switch muscle {
        case "quadriceps": "Quads"
        case "middle back": "Upper back"
        case "abdominals": "Abs"
        default: muscle.capitalizedFirst
        }
    }
}
