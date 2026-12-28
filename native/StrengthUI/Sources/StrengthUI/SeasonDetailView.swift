// The season under its timeline: what is waiting, each phase with its
// conditions, and the recorded moves. Every word is SeasonDetail's. There is
// no control here to confirm or decline: only the athlete does that, and that
// screen is not built yet.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthStyle
import SwiftUI

struct SeasonDetailView: View {
    let detail: SeasonDetail
    let gatesBanner: String?
    let openBlock: ((BlockRow) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let note = detail.draftNote { NoteText(note) }
            if !detail.proposals.isEmpty {
                CardFrame(title: "Waiting for you") {
                    ForEach(detail.proposals) { TransitionRowView(row: $0, isProposal: true) }
                }
            }
            CardFrame(title: "Phases") {
                if let gatesBanner { NoteText("Conditions: \(gatesBanner)") }
                ForEach(detail.phases) { phase in
                    if phase.id != detail.phases.first?.id { Divider() }
                    PhaseDetailView(phase: phase, openBlock: openBlock)
                }
            }
            // With nothing to list there is nothing to close.
            FoldCard(title: "Moves between phases", fold: detail.moves.isEmpty ? nil : .phaseMoves, line: Folds.newest(detail.moves)) { isOpen in
                if let note = detail.movesNote { NoteText(note) }
                if isOpen {
                    ForEach(detail.moves) { move in
                        if move.id != detail.moves.first?.id { Divider() }
                        TransitionRowView(row: move, isProposal: false)
                    }
                }
            }
        }
    }
}

/// A short label in a box, so it never rests on colour alone.
struct TagText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(Words.noteStrong)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.textDim))
    }
}

struct PhaseDetailView: View {
    let phase: PhaseDetail
    let openBlock: ((BlockRow) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // On one line where all of it fits; else each on its own, so no word is broken.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    name.lineLimit(1)
                    Spacer(minLength: 8)
                    dates.lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    ViewThatFits(in: .horizontal) {
                        name.lineLimit(1)
                        VStack(alignment: .leading, spacing: 4) { names }
                    }
                    dates
                }
            }
            Text("\(phase.side) · \(phase.lead)").font(Words.note)
            if let note = phase.leadNote { NoteText(note) }
            if let focus = phase.focus { NoteText(focus) }
            Text(phase.status).font(Words.plain).fixedSize(horizontal: false, vertical: true)
            if let openBlock, let block = phase.block { CardLink("What this block did") { openBlock(block) }.accessibilityIdentifier("open-phase-report") }
            if phase.isCurrent {
                Text("Before moving on").font(Words.noteStrong).padding(.top, 2)
                if !phase.conditionsNote.isEmpty { NoteText(phase.conditionsNote) }
                ConditionGroupsView(groups: phase.conditions)
            } else if phase.conditions.isEmpty {
                NoteText(phase.conditionsNote)
            } else {
                // One phase's, looked up now and then: not a choice to keep.
                FoldSection("Conditions for moving on", line: Folds.conditions(phase.conditions), fold: nil) {
                    NoteText(phase.conditionsNote)
                    ConditionGroupsView(groups: phase.conditions)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension PhaseDetailView {
    private var name: some View { HStack(alignment: .firstTextBaseline) { names } }
    @ViewBuilder private var names: some View {
        Text(phase.name).font(Words.strong)
        if phase.isCurrent { TagText("Current") }
    }
    private var dates: some View { Text(phase.dates).foregroundStyle(Theme.textDim) }
}

struct ConditionGroupsView: View {
    let groups: [ConditionGroup]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(groups) { group in
                Text(group.title).font(Words.note).foregroundStyle(Theme.textDim)
                ForEach(group.rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: symbol(row.state)).frame(width: 18).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.title).fixedSize(horizontal: false, vertical: true)
                            if let detail = row.detail { NoteText(detail) }
                        }
                        if let state = row.state.label {
                            Spacer(minLength: 12)
                            Text(state).font(Words.noteStrong)
                        }
                    }
                    .font(Words.plain)
                    .monospacedDigit()
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    func symbol(_ state: ConditionRow.State) -> String {
        switch state {
        case .met: "checkmark.circle"
        case .notMet: "circle"
        case .waiting: "hourglass"
        case .blocked: "hand.raised"
        case .notEvaluable: "minus.circle"
        // One of the plan's conditions, and no more than that.
        case .notChecked: "smallcircle.filled.circle"
        case .unknown: "questionmark.circle"
        }
    }
}

struct TransitionRowView: View {
    let row: TransitionRow
    let isProposal: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if typeSize.isAccessibilitySize {
                if isProposal { TagText("Proposal") }
                Text(row.title).font(Words.strong)
                Text(row.when).foregroundStyle(Theme.textDim)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    if isProposal { TagText("Proposal") }
                    Text(row.title).font(Words.strong)
                    Spacer()
                    Text(row.when).foregroundStyle(Theme.textDim)
                }
            }
            Text(row.reason).font(Words.plain).fixedSize(horizontal: false, vertical: true)
            NoteText(row.byline)
            if let title = row.conditionsTitle {
                FoldSection(title, line: Folds.met(row.conditionsThen), fold: nil) { ConditionGroupsView(groups: row.conditionsThen) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
