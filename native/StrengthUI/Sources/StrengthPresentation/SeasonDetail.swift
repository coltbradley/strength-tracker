// The season under its timeline (ST-101; adaptive-training spec 15): each
// phase with its lead and the conditions for leaving it, then every recorded
// move with its reason. Read-only: moving on, or declining to, is the
// athlete's own act and is not offered here.
//
// Which phase is current is `v_phase_state`'s answer and what a condition says
// is `evaluate_phase_gates`'s. A move nobody has confirmed is a proposal, is
// labelled as one, and changes nothing above it.

import Foundation
import StrengthCore
import StrengthReads

/// The conditions' own read, which can fail while the season's succeeds.
public enum GateCheck: Equatable, Sendable {
    case loading
    case unavailable
    case loaded([PhaseGates])
}

public struct PhaseDetail: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    /// "Strength", "Running", "Strength and running".
    public var side: String
    public var dates: String
    public var isCurrent: Bool
    /// Where the athlete stands with it.
    public var status: String
    public var lead: String
    /// Set when an overlapping phase names another lead.
    public var leadNote: String?
    public var focus: String?
    public var conditions: [ConditionGroup]
    /// What the conditions add up to in the server's words, or why there is
    /// nothing to say.
    public var conditionsNote: String
    /// Its newest run, for the way to what it did; nil before it starts, and for running alone.
    public var block: BlockRow?
}

public struct TransitionRow: Identifiable, Equatable, Sendable {
    public var id: String
    /// "Moved from Accumulation to Intensification".
    public var title: String
    public var when: String
    public var reason: String
    public var byline: String
    /// What the conditions said when it was proposed, and that day.
    public var conditionsThen: [ConditionGroup]
    public var conditionsTitle: String?
}

public struct SeasonDetail: Equatable, Sendable {
    public var draftNote: String?
    public var phases: [PhaseDetail]
    /// Waiting for the athlete. Never part of `moves`.
    public var proposals: [TransitionRow]
    public var moves: [TransitionRow]
    /// Why there are no moves to list.
    public var movesNote: String?

    public static let proposalNote = "Proposed by the coach and waiting for you. Your phase has not changed."

    public static func build(_ s: SeasonSnapshot, gates: GateCheck, today: String, unit: LoadUnit, timeZone: TimeZone) -> SeasonDetail? {
        guard let plan = s.plan else { return nil }
        let words = PhaseConditions(unit: unit, exercises: s.exercises ?? [])
        let transitions = s.transitions ?? []
        let confirmed = transitions.filter { $0.confirmedAt != nil }
        let names = Dictionary(s.phases.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let draft = plan.confirmedAt == nil

        let phases = s.phases.sorted { ($0.startsOn, $0.position) < ($1.startsOn, $1.position) }.map { p -> PhaseDetail in
            let here = s.state.filter { $0.phaseId == p.id }
            let (groups, note) = conditions(p, isCurrent: !here.isEmpty, draft: draft, gates, words)
            let (lead, leadNote) = lead(p, s.phases, season: plan.lead)
            return PhaseDetail(
                id: p.id, name: p.name, side: side(p.modality), dates: "\(Dates.shortDay(p.startsOn)) to \(Dates.shortDay(p.endsOn))",
                isCurrent: !here.isEmpty, status: status(p, here, confirmed, known: s.transitions != nil, draft: draft, today: today),
                lead: lead, leadNote: leadNote, focus: p.focus, conditions: groups, conditionsNote: note,
                block: block(p, transitions, today)
            )
        }
        func row(_ t: PhaseTransition) -> TransitionRow { self.row(t, names, s.phases, words, today: today, timeZone) }
        return SeasonDetail(
            draftNote: draft ? "This season is a draft. Nothing in it is in effect until you confirm it." : nil,
            phases: phases, proposals: transitions.filter { $0.confirmedAt == nil }.map(row), moves: confirmed.map(row),
            movesNote: s.transitions == nil ? "Not in this saved copy. The moves appear when the season is next read."
                : confirmed.isEmpty ? "No move between phases has been confirmed yet." : nil
        )
    }

    /// The report of the phase, from the confirmed move that last started it.
    static func block(_ p: PlanPhase, _ moves: [PhaseTransition], _ today: String) -> BlockRow? {
        guard p.modality != "running" else { return nil }
        return moves.filter { $0.toPhaseId == p.id && $0.confirmedAt != nil && $0.kind != "extend" && $0.effectiveOn <= today }.max { $0.effectiveOn < $1.effectiveOn }.map {
            BlockRow(id: $0.id, name: p.name, when: "", choice: .run(phaseId: p.id, startedOn: $0.effectiveOn))
        }
    }

    static func side(_ modality: String) -> String {
        switch modality {
        case "strength": "Strength"
        case "running": "Running"
        default: "Strength and running"
        }
    }

    // MARK: Where the athlete stands

    static func status(_ p: PlanPhase, _ here: [PhaseState], _ confirmed: [PhaseTransition], known: Bool, draft: Bool, today: String) -> String {
        if let now = here.first {
            let only = p.modality == "both" && here.count == 1 ? " for \(now.track)" : ""
            var out = "You are in this phase\(only), since \(Dates.shortDay(now.phaseStartedOn))."
            if let ends = now.currentEndsOn {
                let moved = ends == p.endsOn ? "" : " The plan said \(Dates.shortDay(p.endsOn))."
                out += ends < today
                    ? " It was due to end \(Dates.shortDay(ends)); you stay in it until you confirm a move.\(moved)"
                    : " It ends \(Dates.shortDay(ends)).\(moved)"
            }
            return out
        }
        if draft { return "Part of the draft." }
        guard known else { return "Not your current phase." }
        let entries = confirmed.filter { $0.toPhaseId == p.id }
        if let next = entries.filter({ $0.effectiveOn > today }).map(\.effectiveOn).min() {
            return "Confirmed to start \(Dates.shortDay(next))."
        }
        return entries.isEmpty ? "Not started." : "You have left this phase."
    }

    // MARK: Lead

    static let leads = ["strength": "Strength leads", "endurance": "Running leads", "balanced": "Balanced"]

    /// A phase that names no lead takes the season's. The server refuses two
    /// leads on phases that share a day, so a conflict is only ever an older
    /// row; such a block reads as balanced (frames decision 8).
    static func lead(_ p: PlanPhase, _ all: [PlanPhase], season: String?) -> (String, String?) {
        guard let own = p.blockLead ?? season else { return ("No lead named", nil) }
        let clash = all.filter { q in
            guard q.id != p.id, q.startsOn <= p.endsOn, p.startsOn <= q.endsOn, let other = q.blockLead ?? season else { return false }
            return other != own
        }
        let label = leads[own] ?? "Lead not known"
        if !clash.isEmpty {
            let others = clash.map(\.name).joined(separator: " and ")
            return ("Balanced", "This phase says “\(label.lowercased())” and overlaps \(others), which says otherwise, so they are treated as balanced.")
        }
        return (p.blockLead == nil ? "\(label), as in the season" : label, nil)
    }

    // MARK: Conditions

    static func conditions(_ p: PlanPhase, isCurrent: Bool, draft: Bool, _ gates: GateCheck, _ words: PhaseConditions) -> ([ConditionGroup], String) {
        guard let set = p.exitGates else {
            return ([], "The conditions for leaving are not in this saved copy.")
        }
        if set.all.isEmpty && set.any.isEmpty { return ([], "No conditions were set for leaving this phase.") }
        let unchecked = words.groups(set, nil)
        guard isCurrent else {
            return (unchecked, draft ? "Checked once the season is confirmed and you are in this phase." : "Checked only while you are in this phase.")
        }
        switch gates {
        case .loading: return (unchecked, "Checking…")
        case .unavailable: return (unchecked, "These could not be checked just now.")
        case .loaded(let all):
            guard let result = all.first(where: { $0.phaseId == p.id && $0.found }) else {
                return (unchecked, "These could not be checked just now.")
            }
            return (words.groups(set, result), summary(result))
        }
    }

    static func summary(_ r: PhaseGates) -> String {
        let on = r.evaluatedOn.map { "Checked for \(Dates.shortDay($0)). " } ?? ""
        switch r.proposal {
        case "advance": return "\(on)The conditions allow moving on. When you do is your decision."
        case "extend_repeat_or_drop_back": return "\(on)This phase has run its length without its conditions met. It can be extended, repeated or dropped back from."
        case "continue": return "\(on)Not ready to move on yet."
        default: return on.trimmingCharacters(in: .whitespaces)
        }
    }

    // MARK: Moves

    static func row(_ t: PhaseTransition, _ names: [String: String], _ phases: [PlanPhase], _ words: PhaseConditions,
                    today: String, _ tz: TimeZone) -> TransitionRow {
        let waiting = t.confirmedAt == nil, coach = t.proposedBy == "coach"
        let day = Dates.longDay(t.effectiveOn)
        // An evaluation belongs to the phase being left; an older snapshot holds none.
        let then = t.snapshot?.gates.flatMap { $0.found && $0.phaseId == t.fromPhaseId ? $0 : nil }
        let left = phases.first { $0.id == t.fromPhaseId }
        let groups = then.map { words.groups(left?.exitGates, $0) } ?? []
        func at(_ instant: String?) -> String? { instant.flatMap(Dates.instant).map { Dates.longDay(Dates.localDate($0, tz)) } }
        let byline = waiting
            ? "Proposed\(at(t.createdAt).map { " \($0)" } ?? ""). \(coach ? proposalNote : "Not confirmed. Your phase has not changed.")"
            : "\(coach ? "Proposed by the coach, confirmed by you" : "Recorded by you")\(at(t.confirmedAt).map { " \($0)" } ?? "")."
        return TransitionRow(
            id: t.id, title: title(t, names, waiting: waiting),
            when: waiting ? "Would take effect \(day)" : t.effectiveOn > today ? "Takes effect \(day)" : day,
            reason: t.reason.map { "\(coach ? "The coach’s reason" : "Your reason"): \($0)" } ?? "No reason was recorded.",
            byline: byline, conditionsThen: groups,
            conditionsTitle: groups.isEmpty ? nil : "What the conditions said when it was proposed\(then?.evaluatedOn.map { ", \(Dates.longDay($0))" } ?? "")"
        )
    }

    static func title(_ t: PhaseTransition, _ names: [String: String], waiting: Bool) -> String {
        let to = names[t.toPhaseId] ?? "a phase that is not in this plan"
        let from = t.fromPhaseId.map { names[$0] ?? "a phase that is not in this plan" }
        let across = from.map { "from \($0) to \(to)" } ?? "to \(to)"
        let until = t.revisedEndsOn.map { ", to end \(Dates.shortDay($0))" } ?? ""
        return switch t.kind {
        case "start": waiting ? "Start \(to)" : "Started \(to)"
        case "advance": (waiting ? "Move " : "Moved ") + across
        case "extend": (waiting ? "Extend " : "Extended ") + to + until
        case "repeat": (waiting ? "Repeat " : "Repeated ") + to + until
        case "drop_back": (waiting ? "Drop back " : "Dropped back ") + across + until
        case "restart": (waiting ? "Restart " : "Restarted ") + to + until
        case "skip": (waiting ? "Skip " : "Skipped ") + across
        default: (waiting ? "Change " : "Changed ") + across
        }
    }
}
