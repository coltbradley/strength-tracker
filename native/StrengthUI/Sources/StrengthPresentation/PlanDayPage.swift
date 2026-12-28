// A planned day opened beside the board: its parts, its supersets and ramps,
// every row as a line of a table, and the two notes a day can carry.

import Foundation
import StrengthCore
import StrengthReads

/// One exercise (a ramp's rows together) or one whole superset.
public struct PlanItem: Equatable, Sendable, Identifiable {
    /// `PlanEntry.key`: what a move names.
    public var id: String
    /// "Superset A"; nil for one exercise on its own.
    public var superset: String?
    public var rows: [PlanBoardRow]
    public var canMoveUp: Bool
    public var canMoveDown: Bool
    /// "Back Squat", "Bench Press and Barbell Row".
    public var name: String
}

public struct PlanPart: Equatable, Sendable, Identifiable {
    public var id: String
    /// nil when the day has no named part, as on the iPhone.
    public var title: String?
    public var items: [PlanItem]
}

public struct PlanDayPage: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// "Today", "Mon 21 Dec", "Saved workout".
    public var when: String
    public var mark: PlanMark
    /// "5 lifts · 16 sets + 2 warm-ups".
    public var facts: String
    public var coachNotes: String?
    public var ownNote: String?
    /// Why nothing here can be changed; nil when it can.
    public var lock: String?
    public var empty: String?
    public var parts: [PlanPart]
    /// A torn superset, in the planner's words.
    public var problems: [String]

    public static let locked = "A session refers to this day, so its exercises are locked. Keep the history intact and edit a future day instead."
    public static let nothing = "No exercises yet. A day with none is a draft, never a missed workout."

    public static func of(_ day: PlanBoardDay, today: String) -> PlanDayPage {
        let blocks = Sections.planBlocks(day.rows)
        let isNamed = blocks.contains { $0.section != nil }
        // Each unnamed exercise is a block of its own; neighbours read as one part.
        var parts: [PlanPart] = []
        for (i, block) in blocks.enumerated() {
            let items = block.entries.map { entry in
                PlanItem(id: entry.key, superset: entry.supersetGroup.map { "Superset \(Sections.letter($0))" }, rows: entry.rows,
                         canMoveUp: PlanEditor.move(day.rows, entryKey: entry.key, by: -1) != nil,
                         canMoveDown: PlanEditor.move(day.rows, entryKey: entry.key, by: 1) != nil, name: names(entry.rows))
            }
            if block.section == nil, i > 0, blocks[i - 1].section == nil {
                parts[parts.count - 1].items += items
            } else {
                parts.append(PlanPart(id: block.key, title: block.section ?? (isNamed ? "Main work" : nil), items: items))
            }
        }
        let working = day.rows.filter { $0.setType != .warmup }.reduce(0) { $0 + $1.sets }
        let warmups = day.rows.filter { $0.setType == .warmup }.reduce(0) { $0 + $1.sets }
        let lifts = lifts(day.rows, unit: .kg).count
        return PlanDayPage(
            id: day.id, title: DayTitle.of(day.label, index: day.dayIndex), when: day.scheduledDate.map { Dates.day($0, today: today) } ?? "Saved workout",
            mark: .of(day, today: today),
            facts: day.rows.isEmpty ? "" : [PlanWords.count(lifts, "lift"), PlanWords.sets(working: working, warmups: warmups)].joined(separator: " · "),
            coachNotes: PlanWords.notes([day.notes]).first, ownNote: PlanWords.notes([day.planNote]).first, lock: day.isLocked ? locked : nil,
            empty: day.rows.isEmpty ? nothing : nil, parts: parts, problems: Sections.supersetRunIssues(day.rows))
    }

    static func names(_ rows: [PlanBoardRow]) -> String {
        var seen: [String] = []
        for r in rows where !seen.contains(r.exerciseName) { seen.append(r.exerciseName) }
        return seen.joined(separator: " and ")
    }

    /// Each lift once, its working rows together: "3×5 @ 100 kg · 2×8 @ 80 kg".
    static func lifts(_ rows: [PlanBoardRow], unit: LoadUnit) -> [PlanCardLift] {
        Sections.planBlocks(rows).flatMap(\.entries).flatMap { entry -> [PlanCardLift] in
            var order: [String] = [], by: [String: [PlanBoardRow]] = [:]
            for r in entry.rows {
                if by[r.exerciseId] == nil { order.append(r.exerciseId) }
                by[r.exerciseId, default: []].append(r)
            }
            return order.compactMap { id in
                guard let mine = by[id], let first = mine.first else { return nil }
                let working = mine.filter { $0.setType != .warmup }
                let said = (working.isEmpty ? mine : working).map { scheme($0, unit: unit) }
                let letter = entry.supersetGroup.map { Sections.letter($0) + " " } ?? ""
                return PlanCardLift(id: first.id, name: letter + first.exerciseName, scheme: said.joined(separator: " · "))
            }
        }
    }

    /// "3×5 @ 100 kg", as the iPhone writes a planned row.
    public static func scheme(_ r: PlanBoardRow, unit: LoadUnit) -> String {
        PlanWords.line(PlannedLine(sets: r.sets, repsMin: r.repsMin, repsMax: r.repsMax, tracking: r.tracking, kg: r.resolvedLoadKg,
                                   pctTm: r.loadPctTm, entry: r.loadEntry, enteredLoad: r.enteredLoad, enteredUnit: r.enteredUnit), unit)
    }
}
