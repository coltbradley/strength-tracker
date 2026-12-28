// The season view (read-only): the live plan's phases laid out on its dates,
// one lane per track, and the planned days around today with their state.
//
// The CURRENT phase comes only from `v_phase_state` (confirmed transitions).
// A phase whose dates contain today is not thereby current; the timeline
// marks today, and the server says which phase the athlete is in.

import Foundation
import StrengthReads

public struct TimelinePhase: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: String?
    public var startsOn: String
    public var endsOn: String
    public var focus: String?
    public var sessionsPerWeek: Int?
    /// Position on the plan's span, 0...1, end exclusive of the next day.
    public var startFraction: Double
    public var endFraction: Double
    /// The server's confirmed current phase on this lane's track.
    public var isCurrent: Bool
}

public struct TimelineLane: Identifiable, Equatable, Sendable {
    /// "strength" or "running".
    public var id: String
    public var title: String
    public var phases: [TimelinePhase]
    /// What `v_phase_state` says for this track, if anything is confirmed.
    public var current: PhaseState?

    /// "1 Accumulation, 2 Intensification": the bars' numbers, in their order.
    public var names: String { phases.enumerated().map { "\($0.offset + 1) \($0.element.name)" }.joined(separator: ", ") }

    public var now: String {
        current.map { c in "Now: \(c.phaseName)" + (c.daysInPhase.map { ", day \($0)" } ?? "") } ?? "No confirmed phase"
    }
}

public struct SeasonTimeline: Equatable, Sendable {
    public var objective: String
    public var startsOn: String
    public var endsOn: String
    /// An unconfirmed plan is a draft awaiting the athlete, shown as such.
    public var isConfirmed: Bool
    public var lanes: [TimelineLane]
    /// Where today sits on the span; nil when today is outside the plan.
    public var todayFraction: Double?

    public static func build(_ snapshot: SeasonSnapshot, today: String) -> SeasonTimeline? {
        guard let plan = snapshot.plan,
              let start = Dates.dayNumber(plan.startsOn), let end = Dates.dayNumber(plan.endsOn), end >= start
        else { return nil }
        let span = Double(end - start + 1)
        func fraction(_ day: Int) -> Double { Swift.min(1, Swift.max(0, Double(day - start) / span)) }

        let lanes: [TimelineLane] = [("strength", "Strength"), ("running", "Running")].compactMap { track, title in
            let current = snapshot.state.first { $0.track == track }
            let phases = snapshot.phases
                .filter { $0.modality == track || $0.modality == "both" }
                .sorted { a, b in a.startsOn != b.startsOn ? a.startsOn < b.startsOn : a.position < b.position }
                .compactMap { p -> TimelinePhase? in
                    guard let s = Dates.dayNumber(p.startsOn), let e = Dates.dayNumber(p.endsOn) else { return nil }
                    return TimelinePhase(
                        id: p.id, name: p.name, kind: p.kind, startsOn: p.startsOn, endsOn: p.endsOn,
                        focus: p.focus, sessionsPerWeek: p.sessionsPerWeek,
                        startFraction: fraction(s), endFraction: fraction(e + 1),
                        isCurrent: current?.phaseId == p.id
                    )
                }
            guard !phases.isEmpty || current != nil else { return nil }
            return TimelineLane(id: track, title: title, phases: phases, current: current)
        }

        let todayFraction = Dates.dayNumber(today).flatMap { t in (start...end).contains(t) ? fraction(t) : nil }
        return SeasonTimeline(
            objective: plan.objective, startsOn: plan.startsOn, endsOn: plan.endsOn,
            isConfirmed: plan.confirmedAt != nil, lanes: lanes, todayFraction: todayFraction
        )
    }
}

/// A planned day's state. DONE only when its session has `ended_at`; a day
/// with zero exercises is a DRAFT, never missed (AGENTS.md, Plans: day state).
/// Days are listed with their state, never summarised as a ratio.
public enum DayState: String, Equatable, Sendable {
    case done
    case skipped
    case draft
    case today
    case upcoming
    case notDone

    public var label: String {
        switch self {
        case .done: "Done"
        case .skipped: "Skipped"
        case .draft: "Draft"
        case .today: "Today"
        case .upcoming: "Planned"
        case .notDone: "Not done"
        }
    }

    public static func of(_ day: PlannedDay, done: Set<String>, today: String) -> DayState {
        if done.contains(day.id) { return .done }
        if day.skippedAt != nil { return .skipped }
        if day.exerciseCount == 0 { return .draft }
        guard let date = day.scheduledDate else { return .upcoming }
        if date == today { return .today }
        return date > today ? .upcoming : .notDone
    }
}

public struct PlanDayRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var date: String
    public var title: String
    public var exerciseCount: Int?
    public var state: DayState
}

public enum PlanCalendarModel {
    public static func rows(_ calendar: PlanCalendar, today: String) -> [PlanDayRow] {
        let done = Set(calendar.doneDayIds)
        return calendar.days
            .filter { $0.scheduledDate != nil }
            .sorted { a, b in
                a.scheduledDate! != b.scheduledDate! ? a.scheduledDate! < b.scheduledDate! : (a.dayIndex ?? 0) < (b.dayIndex ?? 0)
            }
            .map { d in
                PlanDayRow(
                    id: d.id, date: d.scheduledDate!,
                    title: d.label.flatMap { $0.isEmpty ? nil : $0 } ?? "Day \((d.dayIndex ?? 0) + 1)",
                    exerciseCount: d.exerciseCount, state: DayState.of(d, done: done, today: today)
                )
            }
    }
}
