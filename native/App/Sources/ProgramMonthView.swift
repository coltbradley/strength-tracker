// The month in Program: a grid of days, each with what is planned and what was
// done, and under it the chosen day with all that the week offers. What a day
// says is decided in StrengthPresentation (ProgramMonth.swift).
//
// The lifting is the page's own read (ProgramView.swift). What stands beside it
// (a coach's runs, what was recorded, races, blocks) is read here, one month at
// a time, and the lifting never waits on it.

import StrengthPresentation
import StrengthReads
import SwiftUI

/// Week or month: this phone's choice, kept.
enum ProgramShows: String, CaseIterable {
    case week, month

    private static let key = "program-shows"

    @MainActor static var saved: ProgramShows {
        #if DEBUG
        if AppModel.isFixture { return .week }
        #endif
        return UserDefaults.standard.string(forKey: key).flatMap(ProgramShows.init(rawValue:)) ?? .week
    }

    @MainActor func save() {
        #if DEBUG
        if AppModel.isFixture { return }
        #endif
        UserDefaults.standard.set(rawValue, forKey: Self.key)
    }
}

@MainActor @Observable
final class ProgramMonthSide {
    struct Held {
        var answer: Cached<MonthBeside>
        var done: [String: [DoneActivity]]
    }

    /// The months read so far, by the first day of their grid.
    private var months: [String: Held] = [:]
    /// Those that gave neither an answer nor a saved copy.
    private var failed: Set<String> = []
    private(set) var source: RunReads.Source?
    private(set) var zone: TimeZone?
    @ObservationIgnored private var lastReads: [String: LastRead] = [:]
    @ObservationIgnored private var owner: String?
    /// The grid last drawn: the page draws more often than it changes.
    @ObservationIgnored private var drawn: (facts: ProgramMonth.Facts, month: ProgramMonth)?

    func held(_ days: [String]) -> Held? { days.first.flatMap { months[$0] } }

    func isFailed(_ days: [String]) -> Bool { days.first.map(failed.contains) ?? false }

    func month(_ facts: ProgramMonth.Facts) -> ProgramMonth {
        if let drawn, drawn.facts == facts { return drawn.month }
        let month = ProgramMonth.build(facts)
        drawn = (facts, month)
        return month
    }

    /// `ifNeeded`: a month read a moment ago, with nothing changed since, stands.
    func load(_ app: AppModel, _ days: [String], ifNeeded: Bool = false) async {
        guard let from = days.first, let to = days.last else { return }
        let key = app.readKey
        if ifNeeded, lastReads[from]?.holds(key) == true { return }
        if owner != app.account?.ownerId {
            // One person's days are never drawn for another.
            owner = app.account?.ownerId
            months = [:]
            failed = []
            lastReads = [:]
            zone = nil
        }
        guard let source = RunReads.source(for: app) else { return }
        self.source = source
        if months[from] == nil {
            async let savedZone = SavedCopy.of { await source.accountTimeZone() }
            let saved = await SavedCopy.of { await source.monthBeside(from: from, to: to) }
            let itsZone = AccountDay.zone(await savedZone)
            guard !Task.isCancelled else { return }
            if zone == nil { zone = itsZone }
            if let saved { keep(saved, from) }
        }
        async let told = source.accountTimeZone()
        let answer = await source.monthBeside(from: from, to: to)
        let new = AccountDay.zone(await told)
        guard !Task.isCancelled else { return }
        if let new, new != zone {
            // Drawn on another calendar: only this month is read again here, the others when they are opened.
            zone = new
            months = [:]
            lastReads = [:]
        }
        if let answer { keep(answer, from) }
        if months[from] == nil { failed.insert(from) } else { failed.remove(from) }
        lastReads[from, default: LastRead()].keep(key)
    }

    private func keep(_ answer: Cached<MonthBeside>, _ from: String) {
        // The account's own calendar, never the phone's in its place.
        guard let zone else { return }
        let page = ActivityPage(activities: answer.value.done, copies: [], weeks: [])
        months[from] = Held(answer: answer, done: DoneActivities.byDay(page, timeZone: zone))
    }
}

/// The month as a grid with the chosen day under it, or, in the largest type,
/// as a list of its days with the chosen one open in its place.
struct ProgramMonthGrid<Detail: View>: View {
    let month: ProgramMonth
    let selected: String
    let pick: (String) -> Void
    /// One month on, or back.
    let turn: (Int) -> Void
    @ViewBuilder let detail: () -> Detail
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            list
        } else {
            grid
            detail()
        }
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            HStack(spacing: Tokens.s1) {
                ForEach(month.weekdays, id: \.self) { name in
                    Text(name).font(Typeface.bar(12)).foregroundStyle(Theme.textDim).frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true) // Each day says its own.
            ForEach(month.weeks) { week in
                if let block = week.block { blockName(block) }
                HStack(spacing: Tokens.s1) {
                    ForEach(week.days) { day in
                        MonthDayCell(day: day, isSelected: day.id == selected)
                            // A tap and not a button, which would also take the end of a swipe.
                            .onTapGesture { pick(day.id) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(day.spoken)
                            .accessibilityAddTraits(day.id == selected ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { pick(day.id) }
                            .accessibilityIdentifier("month-day-\(day.id)")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            let across = drag.translation.width
            guard abs(across) > 60, abs(across) > 2 * abs(drag.translation.height) else { return }
            turn(across < 0 ? 1 : -1)
        })
    }

    private func blockName(_ name: String) -> some View {
        Text(verbatim: name).font(Words.small).foregroundStyle(Theme.textDim).padding(.top, Tokens.s1)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            ForEach(month.weeks) { week in
                if let block = week.block { blockName(block) }
                ForEach(week.days.filter(\.isInMonth)) { day in
                    Button { pick(day.id) } label: { row(day) }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(day.spoken)
                        .accessibilityAddTraits(day.id == selected ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("month-day-\(day.id)")
                    if day.id == selected { detail() }
                }
            }
        }
    }

    private func row(_ day: ProgramMonth.Day) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text(day.isToday ? "\(day.title) · Today" : day.title).font(Words.strong)
                .foregroundStyle(day.isToday ? Theme.accent : day.words.isEmpty ? Theme.textDim : Theme.text)
            ForEach(Array(day.words.enumerated()), id: \.offset) { _, words in
                Text(verbatim: words).font(Words.plain).foregroundStyle(Theme.text)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
        .padding(Tokens.s5)
        .background(day.isRace ? Theme.surfaceCurrent : Theme.card, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        .overlay(RoundedRectangle(cornerRadius: Tokens.rCard)
            .strokeBorder(day.id == selected ? Theme.accent : Theme.ruleHair, lineWidth: day.id == selected ? 2 : 1))
        .contentShape(Rectangle())
    }
}

/// One day: its number, and a chip for each sport. Filled is done, an outline is planned.
private struct MonthDayCell: View {
    let day: ProgramMonth.Day
    let isSelected: Bool

    var body: some View {
        VStack(spacing: Tokens.s1) {
            Text(day.number).font(Typeface.bar(14, .bold)).foregroundStyle(day.isToday ? Theme.onAccent : day.isInMonth ? Theme.text : Theme.textDim)
                .frame(minWidth: 24, minHeight: 22)
                .background(day.isToday ? Theme.accent : .clear, in: Capsule())
            if day.isRace {
                HStack(spacing: Tokens.s1) {
                    Image(systemName: "flag.checkered").font(.system(size: 11, weight: .semibold))
                    Text("Race").font(Typeface.bar(11, .bold))
                }
                .foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(minHeight: 18)
            }
            ForEach(day.marks) { MonthChip(mark: $0) }
            Spacer(minLength: 0)
        }
        .padding(3)
        .frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity)
        .background(day.isRace ? Theme.surfaceCurrent : day.isInMonth ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: Self.corner))
        .overlay(RoundedRectangle(cornerRadius: Self.corner)
            .strokeBorder(isSelected ? Theme.accent : day.isRace ? Theme.current : Theme.ruleHair, lineWidth: isSelected ? 2 : 1))
        .contentShape(Rectangle())
    }

    private static let corner: CGFloat = 8
}

private struct MonthChip: View {
    let mark: ProgramMonth.Mark

    var body: some View {
        HStack(spacing: Tokens.s1) {
            Image(systemName: mark.symbol).font(.system(size: 11, weight: .semibold))
            if let sign { Image(systemName: sign).font(.system(size: 9, weight: .heavy)) }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, minHeight: 18)
        .background(mark.state == .done ? color : .clear, in: RoundedRectangle(cornerRadius: Tokens.rSeg))
        .overlay {
            if let edge {
                RoundedRectangle(cornerRadius: Tokens.rSeg)
                    .strokeBorder(edge, style: StrokeStyle(lineWidth: 1.5, dash: mark.state == .draft ? [3, 2] : []))
            }
        }
    }

    /// The colours the widgets and the Mac's board give the two sports.
    private var color: Color {
        switch mark.kind {
        case .lift: Theme.accent
        case .run: Theme.info
        case .other: Theme.completed
        }
    }

    private var ink: Color {
        switch mark.state {
        case .done: Theme.completedMark
        case .missed: Theme.danger
        case .planned: color
        case .skipped, .draft, .past, .unread: Theme.textDim
        }
    }

    private var edge: Color? {
        switch mark.state {
        case .planned: color
        case .missed: Theme.danger
        case .draft: Theme.controlOutline
        case .done, .skipped, .past, .unread: nil
        }
    }

    private var sign: String? {
        switch mark.state {
        case .done: "checkmark"
        case .missed: "exclamationmark"
        case .skipped: "minus"
        case .unread: "questionmark"
        case .draft, .planned, .past: nil
        }
    }
}
