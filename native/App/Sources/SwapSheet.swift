// "Do something else": the rack is taken, so another lift takes this one's
// place for today. The planned lift is skipped and the new one added, both as
// they always are (SessionModel.swap); the plan is never edited.

import CoreBridge
import StrengthSync
import SwiftUI

/// The short list first, the whole library under it. Sits in a sheet's own
/// NavigationStack, opened from the menu or from the skip sheet.
struct SwapList: View {
    let model: SessionModel
    let entry: Entry
    /// The lifter's words from the skip sheet, kept with the skip.
    var reason: String?
    let done: () -> Void
    /// nil while it is being worked out.
    @State private var found: [Alternative]?
    /// Why the last pick was not taken (the new-exercise sheet lists every lift).
    @State private var refusal: String?

    var body: some View {
        FormPage {
            if let refusal { Text(refusal).foregroundStyle(Theme.danger).accessibilityIdentifier("swap-refused") }
            suggestions
            ExercisePicker(account: model.account, fieldId: "swap-search", isQuiet: true,
                           choice: { model.swapChoice(entry, $0.id) }, onLoad: suggest) { choose($0) }
        }
        .navigationTitle("Do something else")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    var suggestions: some View {
        if let found, !found.isEmpty {
            Section {
                ForEach(found) { x in
                    Button { choose(x.exercise) } label: { AlternativeRow(x: x) }
                        .accessibilityIdentifier("swap-\(x.id)")
                }
            } header: {
                FormHead("In place of \(entry.name)")
            }
        }
    }

    /// Worked out once: the list does not move under a thumb when the server's copy lands.
    func suggest(_ library: [ExerciseInfo]) {
        guard found?.isEmpty ?? true else { return }
        Task {
            let next = await model.alternatives(to: entry, in: library)
            if found?.isEmpty ?? true { found = next }
        }
    }

    func choose(_ x: ExerciseInfo) {
        refusal = model.swapChoice(entry, x.id).refusal(x.name)
        if refusal == nil, model.swap(entry, for: x, reason: reason) { done() }
    }
}

/// A lift that would do, and what was done of it last.
struct AlternativeRow: View {
    let x: Alternative

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(x.exercise.name).font(Words.strong).foregroundStyle(Theme.text)
            if let line = x.last ?? x.exercise.equipment {
                Text(line).font(Words.note).foregroundStyle(Theme.textDim)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The list as a sheet of its own, from the session's menu.
struct SwapSheet: View {
    let model: SessionModel
    let entry: Entry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SwapList(model: model, entry: entry) { dismiss() }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
