// A coach's draft, read before it is answered: what it adds, what is already
// there and stays, and how each day differs from the planned one most like it.

import StrengthPresentation
import StrengthStyle
import SwiftUI

struct PlanDraftView: View {
    let desk: PlanDesk
    let draft: PlanDraftPage

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s8) {
            head
            ForEach(draft.warnings, id: \.self) { PlanWarningLine(text: $0) }
            if draft.needsAttest || !draft.guardrails.isEmpty { PlanGuardrails(desk: desk, draft: draft) }
            answer
            ForEach(draft.days) { day in PlanDraftDayView(day: day) }
        }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text("Draft from your coach").font(Words.plainStrong).foregroundStyle(Theme.accent)
            Text(draft.name).font(Words.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            Text(draft.lead).font(Words.strong).foregroundStyle(Theme.text)
            Text(PlanDraftPage.rule).font(Words.plain).foregroundStyle(Theme.textDim)
        }
    }

    private var answer: some View {
        HStack(spacing: Tokens.s6) {
            Button("Confirm") { Task { await desk.confirm(draft) } }
                .buttonStyle(PrimaryButtonStyle(height: Tokens.tapMin))
                .fixedSize()
                .disabled(!desk.canConfirm(draft) || desk.isWaiting)
            Button("Discard") { desk.askToDiscard(draft) }
                .buttonStyle(LinkButtonStyle(color: Theme.danger))
                .disabled(!desk.canChange || desk.isWaiting)
        }
    }
}

struct PlanWarningLine: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle").font(Words.plain).foregroundStyle(Theme.danger)
    }
}

/// What the safety rules say, and the lifter's own word when only they can know.
struct PlanGuardrails: View {
    let desk: PlanDesk
    let draft: PlanDraftPage

    private var attested: Binding<Bool> {
        Binding(get: { desk.isAttested(draft) }, set: { desk.attest(draft, $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            if draft.needsAttest { Text(PlanDraftPage.claim).font(Words.plain) }
            if !draft.guardrails.isEmpty {
                Text(draft.needsAttest ? "These rules flag it:" : "Heads up before you confirm:").font(Words.plainStrong)
                ForEach(draft.guardrails, id: \.self) { Text($0).font(Words.plain) }
            }
            if draft.needsAttest {
                Toggle(PlanDraftPage.attest, isOn: attested).toggleStyle(.checkbox).font(Words.plainStrong).frame(minHeight: Theme.minTarget)
            }
        }
        .foregroundStyle(Theme.text)
        .padding(Tokens.s6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceDanger, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        .accessibilityElement(children: .contain)
    }
}

struct PlanDraftDayView: View {
    let day: PlanDraftDayPage

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text(day.when).font(Words.plainStrong).foregroundStyle(Theme.accent)
            Text(day.title).font(Words.heading).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            ForEach(day.already, id: \.self) { PlanWarningLine(text: $0) }
            if let notes = day.notes { PlanNote(whose: "Coach", text: notes) }
            if let beside = day.beside {
                Text(beside).font(Words.note).foregroundStyle(Theme.textDim)
                ForEach(day.changes) { PlanChangeLine(change: $0) }
            } else {
                ForEach(day.lifts) { PlanDraftLift(lift: $0) }
            }
        }
        .cardStyle()
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PlanDraftLift: View {
    let lift: PlanCardLift

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(lift.name).font(Words.plainStrong).foregroundStyle(Theme.text)
            Text(lift.scheme).font(Words.plain).monospacedDigit().foregroundStyle(Theme.textDim)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Said in words as well as weight, so the difference never rests on colour.
struct PlanChangeLine: View {
    let change: PlanDraftChange

    private var isSame: Bool { change.kind == .same }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            HStack(alignment: .firstTextBaseline) {
                Text(change.name).font(isSame ? Words.plain : Words.plainStrong).foregroundStyle(isSame ? Theme.textDim : Theme.text)
                Spacer(minLength: Tokens.s4)
                Text(change.word).font(Words.note).foregroundStyle(isSame ? Theme.textDim : Theme.accent)
            }
            if !isSame, let before = change.before { scheme("Now", before, color: Theme.textDim) }
            if let after = change.after { scheme(isSame ? nil : "Draft", after, color: isSame ? Theme.textDim : Theme.text) }
        }
        .accessibilityElement(children: .combine)
    }

    private func scheme(_ label: String?, _ text: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
            if let label { Text(label).font(Words.note).foregroundStyle(Theme.textDim).frame(width: 40, alignment: .leading) }
            Text(text).font(Words.plain).monospacedDigit().foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
        }
    }
}
