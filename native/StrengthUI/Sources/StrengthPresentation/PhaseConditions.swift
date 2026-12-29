// The conditions for leaving a phase, in words (adaptive-training spec 6 and
// 15). Each has its own state, as the server gave it: nothing here evaluates
// one, adds them up or turns them into a percentage. A condition that cannot
// be checked says so; it is never shown as failed or as zero.

import Foundation
import StrengthCore
import StrengthReads

public struct ConditionRow: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case met, notMet, waiting, blocked, notEvaluable
        /// Not asked, or not answered: this says nothing about the condition.
        case notChecked
        /// A word this version does not know.
        case unknown

        /// nil where nothing is known of it: the condition stands alone.
        public var label: String? {
            switch self {
            case .met: "Met"
            case .notMet: "Not met yet"
            case .waiting: "Waiting"
            case .blocked: "Blocked"
            case .notEvaluable: "Can't be checked"
            case .notChecked: nil
            case .unknown: "Unknown"
            }
        }

        static func of(_ status: String) -> State {
            switch status {
            case "pass": .met
            case "not_met": .notMet
            case "waiting": .waiting
            case "blocked": .blocked
            case "not_evaluable": .notEvaluable
            default: .unknown
            }
        }
    }
    public var id: Int
    /// "12 sessions done in the last 3 weeks".
    public var title: String
    public var state: State
    /// What the server counted: "11 of 12 sessions".
    public var detail: String?
}

public struct ConditionGroup: Identifiable, Equatable, Sendable {
    public var id: String { title }
    public var title: String
    public var rows: [ConditionRow]
}

struct PhaseConditions {
    let unit: LoadUnit
    let names: [String: String]

    init(unit: LoadUnit, exercises: [ExerciseName]) {
        self.unit = unit
        names = Dictionary(exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    /// The plan's conditions with the server's results, or `notChecked` without them.
    func groups(_ gates: ExitGates?, _ result: PhaseGates?) -> [ConditionGroup] {
        let all = rows(gates?.all ?? [], result?.all)
        let any = rows(gates?.any ?? [], result?.any)
        return [
            all.isEmpty ? nil : ConditionGroup(title: any.isEmpty && all.count == 1 ? "This is needed" : "All of these are needed", rows: all),
            any.isEmpty ? nil : ConditionGroup(title: any.count == 1 ? "This is needed too" : all.isEmpty ? "One of these is enough" : "And at least one of these", rows: any),
        ].compactMap { $0 }
    }

    /// Results come in the plan's order. If the two do not line up, the plan
    /// changed in between: the results are shown under their own plain names
    /// rather than beside a condition they may not be about.
    func rows(_ gates: [GateDefinition], _ results: [GateResult]?) -> [ConditionRow] {
        guard let results else {
            return gates.enumerated().map { ConditionRow(id: $0, title: title($1), state: .notChecked, detail: nil) }
        }
        let matched = gates.map(\.gate) == results.map(\.gate)
        return results.enumerated().map { i, r in
            ConditionRow(id: i, title: title(matched ? gates[i] : GateDefinition(gate: r.gate)),
                         state: .of(r.status), detail: detail(r))
        }
    }

    /// A parameter the plan leaves out is the server's default, which is not
    /// repeated here.
    func title(_ g: GateDefinition) -> String {
        let lift = g.exerciseId.map { names[$0] ?? "a lift whose name is not known" } ?? "a lift"
        let load = g.loadKg.map { DisplayLoad.formatLoadWithUnit($0, unit) } ?? "one load"
        switch g.gate {
        case "sessions_done":
            return "\(g.count.map { TrendsText.count($0, "session") } ?? "Enough sessions") done"
                + (g.windowWeeks.map { $0 == 1 ? " in the last week" : " in the last \($0) weeks" } ?? "")
        case "stage_completed":
            return "The run-walk stage completed" + (g.maxSessionRpe.map { ", at RPE \(TrainingDays.trimmed($0)) or under" } ?? "")
        case "long_run_reached":
            let target = g.distanceKm.map { DistanceUnit.current.trimmedDistance($0 * 1000, 1) } ?? g.durationMin.map { "\($0) minutes" }
            return "A long run\(target.map { " of \($0)" } ?? ""), without too big a jump"
        case "no_reported_pain":
            return "No reported pain" + (g.maxPain.map { " above \($0)/10" } ?? "") + (g.days.map { " in the last \(TrendsText.count($0, "day"))" } ?? "")
        case "retest_not_regressed":
            let test = switch g.test {
            case "critical_speed": "A threshold pace retest"
            case "time_trial": "A repeated time trial"
            default: "A retest"
            }
            return "\(test) no worse than the last"
        case "e1rm_gain":
            return "Estimated 1RM of \(lift) up" + (g.minGainPct.map { " by at least \(TrainingDays.trimmed($0))%" } ?? "")
        case "rep_pr_at_load":
            return "More reps of \(lift) at \(load) than before this phase"
        case "rpe_drop_at_load":
            return "\(lift) at \(load)\(g.reps.map { " × \($0)" } ?? "") feeling easier"
                + (g.minDrop.map { ", by \(TrainingDays.trimmed($0)) RPE or more" } ?? "")
        case "working_sets_done":
            return g.minSets.map { "\(TrendsText.count($0, "working set")) done" } ?? "The planned working sets done"
        case "key_session_done":
            return g.label.map { "“\($0)” done" } ?? "The key session done"
        case "no_red_flags":
            return "No open red flag"
        case "time_in_phase":
            switch (g.minWeeks, g.maxWeeks) {
            case (let low?, let high?): return "\(low) to \(high) weeks in the phase"
            case (let low?, nil): return "At least \(TrendsText.count(low, "week")) in the phase"
            case (nil, let high?): return "\(TrendsText.count(high, "week")) in the phase at most"
            case (nil, nil): return "Time in the phase"
            }
        default:
            return "A condition this version does not know"
        }
    }

    func detail(_ r: GateResult) -> String? {
        if r.status == "not_evaluable" {
            return r.gate == "rpe_drop_at_load"
                ? "No RPE was recorded at this load and reps. That never counts as failed."
                : "Nothing in your log can show this. It is yours to judge when you move on."
        }
        return r.shown.map { inUnit($0) }.flatMap { $0.isEmpty ? nil : $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    /// The server writes loads in kg: "140 to 150.5 kg", "5 reps at 100 kg".
    /// Each goes through the one formatter, in the unit the athlete reads.
    func inUnit(_ text: String) -> String {
        var out = "", rest = Substring(text)
        while let hit = rest.range(of: "[0-9]+(\\.[0-9]+)?( to [0-9]+(\\.[0-9]+)?)? kg", options: .regularExpression) {
            let loads = rest[hit].dropLast(3).components(separatedBy: " to ").compactMap(Double.init)
            out += rest[..<hit.lowerBound] + loads.map { DisplayLoad.formatLoad($0, unit) }.joined(separator: " to ") + " \(unit.rawValue)"
            rest = rest[hit.upperBound...]
        }
        return out + rest
    }
}
