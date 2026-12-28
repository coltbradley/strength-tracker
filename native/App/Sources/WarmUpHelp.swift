// "Warm up", where the plan gives none and the set is heavy: one line until it
// is wanted, then a row a step. Each is logged as an ordinary warm-up set, or
// not at all (StrengthCore's WarmUp; SessionModel.warmUpSteps).

import CoreBridge
import SwiftUI

struct WarmUpHelp: View {
    @Bindable var model: SessionModel
    let entry: Entry
    @State private var isOpen = false

    var body: some View {
        let steps = model.warmUpSteps(entry)
        if !steps.isEmpty {
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Warm up").eyebrow(weight: .bold)
                        Spacer(minLength: 0)
                        Button("Hide") { isOpen = false }.buttonStyle(LinkButtonStyle())
                            .accessibilityLabel("Hide the warm-up")
                    }
                    ForEach(steps, id: \.self) { row($0) }
                }
                .cardStyle(radius: Tokens.rPanel)
            } else {
                Button(WarmUp.line(steps)) { isOpen = true }
                    .buttonStyle(LinkButtonStyle())
                    .multilineTextAlignment(.leading)
                    .accessibilityHint("Shows steps you can log as warm-up sets")
                    .accessibilityIdentifier("warm-up")
            }
        }
    }

    func row(_ step: WarmUpStep) -> some View {
        let isDone = model.isLogged(step, for: entry)
        let load = SetWords.one(WrittenSet(kg: step.kg, entry: "total", enteredLoad: step.value, enteredUnit: step.unit.rawValue,
                                           reps: step.reps), model.unit)
        return Button { model.logWarmUp(step, for: entry) } label: {
            HStack(spacing: Tokens.s6) {
                Text(load).font(Typeface.mono(15, .bold)).foregroundStyle(isDone ? Theme.textDim : Theme.text)
                Spacer(minLength: 0)
                Text(isDone ? "✓" : "Log").font(Typeface.sans(15, .bold)).foregroundStyle(isDone ? Theme.text : Theme.accent)
            }
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDone || !model.ready || model.blockedReason != nil)
        .accessibilityLabel(isDone ? "\(load), warm-up logged" : "Log warm-up, \(load)")
        .accessibilityIdentifier("warm-up-\(jsNumberText(step.value))")
    }
}
