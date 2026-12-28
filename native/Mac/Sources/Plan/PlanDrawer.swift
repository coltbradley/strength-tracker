// The saved workouts: dateless days to drag onto a date.

import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

struct PlanDrawer: View {
    let desk: PlanDesk

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            Text("Saved workouts").font(Words.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            list
        }
        .task { await desk.loadTemplates() }
    }

    @ViewBuilder private var list: some View {
        if let templates = desk.templates {
            Text(templates.isEmpty ? "None yet. The iPhone saves a planned day as a workout to reuse." : "Drag one onto a date.")
                .font(Words.plain).foregroundStyle(Theme.textDim)
            ForEach(templates) { PlanTemplateCard(desk: desk, day: $0) }
        } else if desk.templatesProblem == nil {
            ProgressView()
        }
    }
}

struct PlanTemplateCard: View {
    let desk: PlanDesk
    let day: PlanBoardDay

    private var card: PlanLiftCard { PlanBoard.card(day, today: desk.today, unit: desk.unit) }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text(card.title).font(Words.plainStrong).foregroundStyle(Theme.text)
            if let empty = card.empty { Text(empty).font(Words.note).foregroundStyle(Theme.textDim) }
            ForEach(card.lifts) { PlanCardLine(lift: $0) }
            if let more = card.more { Text(more).font(Words.note).foregroundStyle(Theme.textDim) }
        }
        .cardStyle(padding: Tokens.s6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .modifier(PlanDraggable(id: day.id, isOn: desk.canChange))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Drag onto a date, or use Add for today.")
        .contextMenu { today }
        .accessibilityAction(named: "Add for today") { add() }
    }

    private var today: some View { Button("Add for today", action: add).disabled(!desk.canChange) }

    private func add() { Task { await desk.drop(day.id, on: desk.today) } }
}
