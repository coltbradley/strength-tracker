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
                    PhaseDetailView(phase: phase)
                }
            }
            CardFrame(title: "Moves between phases") {
                if let note = detail.movesNote { NoteText(note) }
                ForEach(detail.moves) { move in
                    if move.id != detail.moves.first?.id { Divider() }
                    TransitionRowView(row: move, isProposal: false)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(phase.name).font(Words.strong)
                if phase.isCurrent { TagText("Current") }
                Spacer()
                Text(phase.dates).foregroundStyle(Theme.textDim)
            }
            Text("\(phase.side) · \(phase.lead)").font(Words.note)
            if let note = phase.leadNote { NoteText(note) }
            if let focus = phase.focus { NoteText(focus) }
            Text(phase.status).font(Words.plain).fixedSize(horizontal: false, vertical: true)
            if phase.isCurrent {
                Text("Before moving on").font(Words.noteStrong).padding(.top, 2)
                NoteText(phase.conditionsNote)
                ConditionGroupsView(groups: phase.conditions)
            } else if phase.conditions.isEmpty {
                NoteText(phase.conditionsNote)
            } else {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        NoteText(phase.conditionsNote)
                        ConditionGroupsView(groups: phase.conditions)
                    }
                    .padding(.top, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Text("Conditions for moving on").foregroundStyle(Theme.accent).fingerHeight()
                }
                .font(Words.note)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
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
                        Spacer(minLength: 12)
                        Text(row.state.label).font(Words.noteStrong)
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
        case .notChecked, .unknown: "questionmark.circle"
        }
    }
}

struct TransitionRowView: View {
    let row: TransitionRow
    let isProposal: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                if isProposal { TagText("Proposal") }
                Text(row.title).font(Words.strong)
                Spacer()
                Text(row.when).foregroundStyle(Theme.textDim)
            }
            Text(row.reason).font(Words.plain).fixedSize(horizontal: false, vertical: true)
            NoteText(row.byline)
            if let title = row.conditionsTitle {
                DisclosureGroup {
                    ConditionGroupsView(groups: row.conditionsThen)
                        .padding(.top, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } label: {
                    Text(title).foregroundStyle(Theme.accent).fingerHeight()
                }
                .font(Words.note)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
