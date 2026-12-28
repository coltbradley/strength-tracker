// The day's rows as a table to type in. Tab goes to the next cell, Return to
// the one below, Escape puts a cell back. Leaving a cell saves it; one that
// could not be saved keeps its text, with the reason under the row.

import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

struct PlanTable: View {
    let desk: PlanDesk
    let day: PlanBoardDay
    let page: PlanDayPage
    let canEdit: Bool
    @FocusState private var cell: PlanCell?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s8) {
            ForEach(page.parts) { part in
                VStack(alignment: .leading, spacing: Tokens.s6) {
                    if let title = part.title { Text(title).font(Words.heading).foregroundStyle(Theme.accent).accessibilityAddTraits(.isHeader) }
                    ForEach(part.items) { item in itemView(item) }
                }
            }
        }
        .onChange(of: cell) { old, new in
            desk.isTyping = new != nil
            if let old, old != new { Task { await desk.commit(old) } }
        }
        .onDisappear { desk.isTyping = false }
    }

    private func itemView(_ item: PlanItem) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            PlanItemHead(desk: desk, item: item, day: day.id, canEdit: canEdit)
            PlanColumnHeads(unit: desk.unit)
            ForEach(item.rows) { row in
                PlanRowView(desk: desk, row: row, isNamed: item.superset != nil, canEdit: canEdit, cell: $cell) { below($0) }
            }
        }
        .padding(Tokens.s6)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        .overlay { RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.ruleHair, lineWidth: 1) }
    }

    /// Return: the same column one row down, in the order they are drawn.
    private func below(_ from: PlanCell) {
        let rows = page.parts.flatMap(\.items).flatMap(\.rows)
        guard let i = rows.firstIndex(where: { $0.id == from.row }) else { return }
        let next = rows[(i + 1)...].first { PlanCells.canType($0, from.field) }
        cell = next.map { PlanCell(row: $0.id, field: from.field) }
    }
}

enum PlanColumns {
    static func width(_ field: PlanField) -> CGFloat {
        switch field {
        case .sets: 40
        case .reps: 60
        case .load: 116
        case .rest: 60
        case .rpe: 48
        case .notes: 0
        }
    }

    static let fields: [PlanField] = [.sets, .reps, .load, .rest, .rpe]
}

struct PlanColumnHeads: View {
    let unit: LoadUnit

    var body: some View {
        HStack(spacing: Tokens.s4) {
            ForEach(PlanColumns.fields, id: \.self) { field in
                Text(field == .load ? "Load, \(unit.rawValue)" : field.title)
                    .font(Words.note).foregroundStyle(Theme.textDim).frame(width: PlanColumns.width(field), alignment: .leading)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The lift or the superset, and where it stands in the day.
struct PlanItemHead: View {
    let desk: PlanDesk
    let item: PlanItem
    let day: String
    let canEdit: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(item.superset ?? item.name).font(Words.strong).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Tokens.s4)
            if canEdit {
                arrow("arrow.up", "Move \(item.name) up", by: -1, isOn: item.canMoveUp)
                arrow("arrow.down", "Move \(item.name) down", by: 1, isOn: item.canMoveDown)
            }
        }
    }

    private func arrow(_ symbol: String, _ label: String, by direction: Int, isOn: Bool) -> some View {
        Button { Task { await desk.move(item.id, by: direction, in: day) } } label: {
            Image(systemName: symbol).frame(width: Theme.minTarget, height: Theme.minTarget).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isOn ? Theme.accent : Theme.textDim)
        .disabled(!isOn)
        .accessibilityLabel(label)
        .help(label)
    }
}

struct PlanRowView: View {
    let desk: PlanDesk
    let row: PlanBoardRow
    /// In a superset each row says whose it is.
    let isNamed: Bool
    let canEdit: Bool
    let cell: FocusState<PlanCell?>.Binding
    let below: (PlanCell) -> Void

    private var isWarmup: Bool { row.setType == .warmup }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            if isNamed || isWarmup { name }
            HStack(spacing: Tokens.s4) {
                ForEach(PlanColumns.fields, id: \.self) { field in value(field).frame(width: PlanColumns.width(field), alignment: .leading) }
                Spacer(minLength: 0)
                if canEdit { remove }
            }
            if row.loadPctTm != nil { said(PlanCells.shown(row, .load, unit: desk.unit)) }
            value(.notes)
            ForEach(refused, id: \.self) { trouble($0) }
        }
        .padding(.vertical, Tokens.s1)
    }

    private var name: some View {
        Text([isNamed ? row.exerciseName : nil, isWarmup ? "Warm-up" : nil].compactMap { $0 }.joined(separator: " · "))
            .font(Words.plainStrong).foregroundStyle(isNamed ? Theme.text : Theme.textDim)
    }

    private var refused: [PlanCell] { PlanField.allCases.map { PlanCell(row: row.id, field: $0) }.filter { desk.problems[$0] != nil } }

    private func trouble(_ which: PlanCell) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
            Text(desk.problems[which] ?? "").font(Words.note).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            if desk.canRetry(which) {
                Button("Try again") { Task { await desk.commit(which) } }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityLabel("Try again, \(row.exerciseName), \(which.field.title.lowercased())")
            }
        }
    }

    @ViewBuilder private func value(_ field: PlanField) -> some View {
        if canEdit, PlanCells.canType(row, field) {
            PlanCellField(desk: desk, row: row, field: field, cell: cell, below: below)
        } else {
            said(PlanCells.shown(row, field, unit: desk.unit))
        }
    }

    @ViewBuilder private func said(_ text: String) -> some View {
        if !text.isEmpty { Text(text).font(Words.plain).monospacedDigit().foregroundStyle(Theme.text) }
    }

    private var remove: some View {
        Button { desk.askToRemove(row) } label: {
            Image(systemName: "minus.circle").frame(width: Theme.minTarget, height: Theme.minTarget).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.textDim)
        .accessibilityLabel("Remove \(row.exerciseName)")
        .help("Remove this row")
    }
}

struct PlanCellField: View {
    let desk: PlanDesk
    let row: PlanBoardRow
    let field: PlanField
    let cell: FocusState<PlanCell?>.Binding
    let below: (PlanCell) -> Void

    private var id: PlanCell { PlanCell(row: row.id, field: field) }

    private var text: Binding<String> {
        Binding(get: { desk.text(row, field) }, set: { desk.type($0, in: id) })
    }

    private var edge: Color {
        if desk.problems[id] != nil { return Theme.danger }
        return cell.wrappedValue == id ? Theme.accent : Theme.ruleHair
    }

    var body: some View {
        TextField(field.title, text: text, prompt: Text(PlanCells.prompt(field)).foregroundStyle(Theme.placeholder))
            .textFieldStyle(.plain)
            .font(Words.plain)
            .monospacedDigit()
            .foregroundStyle(Theme.text)
            .focused(cell, equals: id)
            .onSubmit { below(id) }
            .onExitCommand {
                desk.forget(id)
                cell.wrappedValue = nil
            }
            .padding(.horizontal, Tokens.s3)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
            .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rSeg))
            .overlay { RoundedRectangle(cornerRadius: Tokens.rSeg).stroke(edge, lineWidth: 1) }
            .accessibilityLabel("\(row.exerciseName), \(field.title.lowercased())")
    }
}
