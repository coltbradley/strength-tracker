// The board: a row of seven days for each week, phases drawn behind them.

import CoreTransferable
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI
import UniformTypeIdentifiers

/// A planned day or a saved workout on its way to a date. A type of its own, so
/// a text field never takes it for text.
struct PlanDrag: Codable, Transferable {
    var id: String
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .json) }
}

enum PlanBoardSize {
    static let gutter: CGFloat = 150
    static let day: CGFloat = 104
}

/// A draft that waits leads; then the saved workouts and the weekdays.
struct PlanBoardTop: View {
    let desk: PlanDesk
    let isSavedOpen: Bool
    let toggleSaved: () -> Void
    let thisWeek: () -> Void
    let review: (String) -> Void

    var body: some View {
        VStack(spacing: Tokens.s4) {
            ForEach(desk.drafts) { draft in PlanDraftStrip(draft: draft) { review(draft.id) } }
            ForEach(desk.listProblems, id: \.self) { problem in
                Text(problem).font(Words.note).foregroundStyle(Theme.danger).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: Tokens.s8) {
                Button("This week", action: thisWeek).buttonStyle(LinkButtonStyle()).help("Back to this week")
                Button(isSavedOpen ? "Hide saved workouts" : "Saved workouts", action: toggleSaved).buttonStyle(LinkButtonStyle())
                Spacer(minLength: 0)
            }
            HStack(spacing: 0) {
                Color.clear.frame(width: PlanBoardSize.gutter, height: 1)
                ForEach(PlanBoard.weekdays(startsOn: desk.weekStartsOn), id: \.self) { name in
                    Text(name).font(Words.noteStrong).foregroundStyle(Theme.textDim).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, Tokens.s4)
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, Tokens.s4)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule).frame(height: 1) }
    }
}

struct PlanDraftStrip: View {
    let draft: PlanDraftPage
    let review: () -> Void

    var body: some View {
        HStack(spacing: Tokens.s6) {
            VStack(alignment: .leading, spacing: Tokens.s1) {
                Text("Draft from your coach: \(draft.name)").font(Words.plainStrong).foregroundStyle(Theme.text)
                Text("\(draft.lead) Not on your plan yet.").font(Words.note).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: Tokens.s4)
            Button("Review", action: review).buttonStyle(LinkButtonStyle()).accessibilityLabel("Review \(draft.name)")
        }
        .padding(.horizontal, Tokens.s6)
        .background(Theme.surfaceCurrent, in: RoundedRectangle(cornerRadius: Tokens.rCard))
    }
}

struct PlanBoardView: View {
    let desk: PlanDesk
    let openRun: (PlannedRun) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Tokens.s6) {
                Button("Earlier weeks") { Task { await desk.earlier() } }
                    .buttonStyle(LinkButtonStyle())
                    .disabled(!desk.canChange)
                ForEach(desk.weeks) { week in PlanWeekRow(week: week, desk: desk, openRun: openRun).id(week.id) }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s6)
        }
    }
}

struct PlanWeekRow: View {
    let week: PlanBoardWeek
    let desk: PlanDesk
    let openRun: (PlannedRun) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            PlanWeekSide(week: week, desk: desk).frame(width: PlanBoardSize.gutter, alignment: .leading)
            VStack(spacing: 0) {
                ForEach(week.bands) { PlanBandLine(band: $0) }
                HStack(alignment: .top, spacing: 0) {
                    ForEach(week.days) { cell in PlanCellView(cell: cell, desk: desk, openRun: openRun) }
                }
                // Every day as tall as the fullest.
                .fixedSize(horizontal: false, vertical: true)
                .background { PlanBandWash(bands: week.bands.filter { !$0.isRunning }) }
            }
            .background(Theme.raised)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.rCard))
            .overlay { RoundedRectangle(cornerRadius: Tokens.rCard).stroke(week.isNow ? Theme.accent : Theme.ruleHair, lineWidth: 1) }
        }
    }
}

/// What the week holds, as counts.
struct PlanWeekSide: View {
    let week: PlanBoardWeek
    let desk: PlanDesk

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(week.title).font(Words.plainStrong).foregroundStyle(week.isNow ? Theme.accent : Theme.text).accessibilityAddTraits(.isHeader)
            if let range = week.range { line(range) }
            ForEach(week.facts, id: \.self) { line($0) }
            if !week.counts.isEmpty { line(week.counts) }
            if desk.canChange, week.days.contains(where: { !$0.lifts.isEmpty }) {
                Button("Copy a week on") { desk.askToCopyWeek(week.id) }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityLabel("Copy \(week.title) to the week after it")
            }
        }
        .padding(.top, Tokens.s4)
        .padding(.trailing, Tokens.s4)
    }

    private func line(_ text: String) -> some View { Text(text).font(Words.note).foregroundStyle(Theme.textDim) }
}

/// The phase's name on its own days.
struct PlanBandLine: View {
    let band: PlanBand

    private var color: Color { band.isRunning ? Theme.info : Theme.accent }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<band.first, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
            // One column holds the name; the rest of the band lets it run on.
            ForEach(band.first...band.last, id: \.self) { column in
                Rectangle().fill(color.opacity(0.14)).frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) { if column == band.first { name } }
                    .zIndex(column == band.first ? 1 : 0)
            }
            ForEach(band.last..<6, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
        }
        .frame(height: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(band.isRunning ? "Running" : "Strength") phase: \(band.name)")
    }

    private var name: some View {
        Text(band.name).font(Words.note).foregroundStyle(color).lineLimit(1).fixedSize().padding(.leading, Tokens.s4)
    }
}

struct PlanBandWash: View {
    let bands: [PlanBand]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { column in
                let isIn = bands.contains { $0.first <= column && column <= $0.last }
                Rectangle().fill(isIn ? Theme.accent.opacity(0.04) : Color.clear).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

/// One date. A day or a saved workout can be dropped on it.
struct PlanCellView: View {
    let cell: PlanBoardCell
    let desk: PlanDesk
    let openRun: (PlannedRun) -> Void
    @State private var isTarget = false
    @State private var isOver = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text(cell.number)
                .font(Words.noteStrong)
                .foregroundStyle(cell.isToday ? Theme.accent : Theme.textDim)
                .accessibilityLabel(cell.isToday ? "\(cell.spoken), today" : cell.spoken)
                .accessibilityAddTraits(.isHeader)
            ForEach(cell.lifts) { card in PlanLiftCardView(card: card, desk: desk) }
            ForEach(cell.runs) { run in PlanRunCardView(run: run) { openRun(run.planned) } }
            if canPlan { plan }
            Spacer(minLength: 0)
        }
        .padding(Tokens.s3)
        .frame(maxWidth: .infinity, minHeight: PlanBoardSize.day, maxHeight: .infinity, alignment: .topLeading)
        .background(isTarget ? Theme.accent.opacity(0.16) : cell.isToday ? Theme.surfaceCurrent : Color.clear)
        .overlay(alignment: .leading) { Rectangle().fill(Theme.ruleHair).frame(width: 1) }
        .contentShape(Rectangle())
        .onHover { isOver = $0 }
        .dropDestination(for: PlanDrag.self) { dropped, _ in take(dropped) } isTargeted: { isTarget = $0 && desk.canChange }
    }

    private var canPlan: Bool { desk.canChange && !cell.isPast && cell.lifts.isEmpty }

    /// Quiet until the pointer is on the day; VoiceOver always has it.
    private var plan: some View {
        Button("Plan a day") { desk.askToPlan(on: cell.id) }
            .buttonStyle(LinkButtonStyle())
            .opacity(isOver ? 1 : 0.001)
            .accessibilityLabel("Plan a day on \(cell.spoken)")
    }

    private func take(_ dropped: [PlanDrag]) -> Bool {
        guard desk.canChange, let first = dropped.first else { return false }
        Task { await desk.drop(first.id, on: cell.id) }
        return true
    }
}

struct PlanLiftCardView: View {
    let card: PlanLiftCard
    let desk: PlanDesk
    @FocusState private var hasKeyboard: Bool

    private var isOpen: Bool { desk.selected == card.id }
    private var isUnsaved: Bool { desk.unsavedDays.contains(card.id) }
    private var isDim: Bool { card.mark == .done || card.mark == .skipped }

    var body: some View {
        face
            .focusable()
            .focused($hasKeyboard)
            .onTapGesture { open() }
            .onKeyPress(.return) { open(); return .handled }
            .onKeyPress(.space) { open(); return .handled }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: .down, action: move)
            .modifier(PlanDraggable(id: card.id, isOn: desk.canChange))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isUnsaved ? "\(card.spoken), not saved" : card.spoken)
            .accessibilityHint("Opens the day beside the board. Option and an arrow key trades it with another day.")
            .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { open() }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(card.title).font(Words.noteStrong).foregroundStyle(isDim ? Theme.textDim : Theme.text)
            mark
            if let empty = card.empty { Text(empty).font(Words.note).foregroundStyle(Theme.textDim) }
            ForEach(card.lifts) { lift in PlanCardLine(lift: lift) }
            if let more = card.more { Text(more).font(Words.note).foregroundStyle(Theme.textDim) }
        }
        .padding(Tokens.s3)
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Tokens.rSeg))
        .overlay { RoundedRectangle(cornerRadius: Tokens.rSeg).stroke(isOpen || hasKeyboard ? Theme.accent : Theme.ruleHair, lineWidth: isOpen ? 2 : 1) }
        .overlay(alignment: .leading) { Rectangle().fill(isDim ? Theme.completed : Theme.accent).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: Tokens.rSeg))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var mark: some View {
        if isUnsaved {
            Text("Not saved").font(Words.noteStrong).foregroundStyle(Theme.danger)
        } else if !card.mark.word.isEmpty {
            Text(card.mark.word).font(Words.noteStrong).foregroundStyle(card.mark == .today ? Theme.accent : Theme.textDim)
        }
    }

    private func open() { desk.selected = card.id }

    /// Option and an arrow: a day or a week, by the rules of a drop.
    private func move(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.contains(.option) else { return .ignored }
        let days = switch press.key {
        case .leftArrow: -1
        case .rightArrow: 1
        case .upArrow: -7
        default: 7
        }
        open()
        Task { await desk.moveSelected(by: days) }
        return .handled
    }
}

struct PlanDraggable: ViewModifier {
    let id: String
    let isOn: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if isOn { content.draggable(PlanDrag(id: id)) } else { content }
    }
}

struct PlanCardLine: View {
    let lift: PlanCardLift

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(lift.name).font(Words.note).foregroundStyle(Theme.text).lineLimit(1)
            Text(lift.scheme).font(Words.note).monospacedDigit().foregroundStyle(Theme.textDim).lineLimit(2)
        }
    }
}

/// The running coach's plan, in running's own colour. Never missed.
struct PlanRunCardView: View {
    let run: PlanRunCard
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                Text(run.title).font(Words.noteStrong).foregroundStyle(Theme.info).lineLimit(1)
                if let amount = run.amount { Text(amount).font(Words.note).monospacedDigit().foregroundStyle(Theme.text) }
            }
            .padding(Tokens.s3)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .topLeading)
            .background(Theme.info.opacity(0.10), in: RoundedRectangle(cornerRadius: Tokens.rSeg))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(run.spoken)
    }
}

/// A planned run, opened. The plan is the coach's: nothing here changes it.
struct PlanRunView: View {
    let page: PlannedRunPage

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            Text(page.day).font(Words.plainStrong).foregroundStyle(Theme.info)
            Text(page.title).font(Words.title).foregroundStyle(Theme.text)
            if let facts = page.facts { words(facts) }
            ForEach(page.steps) { step in
                HStack(alignment: .firstTextBaseline) {
                    Text(step.name).font(Words.plainStrong).foregroundStyle(Theme.text).frame(width: 100, alignment: .leading)
                    words(step.detail)
                }
            }
            if let target = page.target { words(target) }
            if let notes = page.notes { words(notes) }
            if let bare = page.bare { words(bare).foregroundStyle(Theme.textDim) }
            Text(page.source).font(Words.note).foregroundStyle(Theme.textDim)
            if let plan = page.plan { Text(plan).font(Words.note).foregroundStyle(Theme.textDim) }
        }
        .textSelection(.enabled)
    }

    private func words(_ text: String) -> Text { Text(text).font(Words.plain).foregroundStyle(Theme.text) }
}
