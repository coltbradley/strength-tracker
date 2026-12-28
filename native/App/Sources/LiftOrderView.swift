// The workout as a short list whose order can be changed, for when the rack is
// taken: drag by the handle, or the arrows. What may go where is LiftOrder's
// (StrengthCore), through SessionModel. This session's order only, never the plan's.

import CoreBridge
import SwiftUI
import UIKit

struct LiftOrderView: View {
    @Bindable var model: SessionModel
    let done: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text("Today’s order").font(Words.heading).foregroundStyle(Theme.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("The plan stays the same.").font(Words.note).foregroundStyle(Theme.textDim)
                    if let error = model.error {
                        Text(error).font(Words.note).foregroundStyle(Theme.danger)
                    }
                }
                Spacer(minLength: 0)
                Button("Done", action: done).buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("order-done")
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s6)
            List {
                ForEach(model.liftUnits) { unit in
                    row(unit)
                        .moveDisabled(unit.isDone)
                        .listRowBackground(Theme.paper)
                        .listRowSeparatorTint(Theme.rule)
                        .listRowInsets(EdgeInsets(top: Tokens.s4, leading: Theme.gutter, bottom: Tokens.s4, trailing: Tokens.s4))
                }
                .onMove { from, to in
                    // `to` is the gap it was dropped in, counted before it left its own place.
                    guard let start = from.first else { return }
                    say(model.move(from: start, to: to > start ? to - 1 : to))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // Shows the system's drag handles.
            .environment(\.editMode, .constant(.active))
        }
    }

    func row(_ unit: LiftUnit) -> some View {
        // At the largest sizes the arrows go under the name, which needs the width.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.s4)) : AnyLayout(HStackLayout(spacing: Tokens.s4))
        return VStack(alignment: .leading, spacing: Tokens.s4) {
            if let heading = unit.entries.first.flatMap(model.heading) {
                Text(heading).eyebrow(weight: .bold)
            }
            layout {
                VStack(alignment: .leading, spacing: Tokens.s4) {
                    ForEach(unit.entries) { line($0, isDone: unit.isDone) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !unit.isDone {
                    HStack(spacing: 0) {
                        arrow("up", .up, unit, unit.canMoveUp)
                        arrow("down", .down, unit, unit.canMoveDown)
                    }
                }
            }
        }
    }

    func line(_ e: Entry, isDone: Bool) -> some View {
        let name = [model.supersetLabel(e), e.name].compactMap { $0 }.joined(separator: " ")
        return VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(name).font(Words.strong).foregroundStyle(isDone ? Theme.textDim : Theme.text)
            Text(state(e)).font(Words.note).foregroundStyle(Theme.textDim)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("order-\(e.exerciseId)")
    }

    func state(_ e: Entry) -> String {
        if model.skips[e.id]?.scope == .exercise { return "Skipped" }
        return e.brackets.isEmpty && model.isFinished(e) ? "Done" : model.step(e)
    }

    func arrow(_ word: String, _ direction: SessionOrder.Direction, _ unit: LiftUnit, _ isAllowed: Bool) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { say(model.move(unit, direction)) }
        } label: {
            Image(systemName: "chevron.\(word)").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isAllowed ? Theme.accent : Theme.textDim.opacity(0.4))
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .contentShape(Rectangle())
        }
        // Its own button: with the automatic style the whole row would take the tap.
        .buttonStyle(.borderless)
        .disabled(!isAllowed)
        .accessibilityLabel("Move \(SessionWords.together(unit.names)) \(word)")
        .accessibilityIdentifier("move-\(word)-\(unit.entries.first?.exerciseId ?? "")")
    }

    private func say(_ words: String?) {
        if let words { UIAccessibility.post(notification: .announcement, argument: words) }
    }
}

/// "Do later", beside the lift on screen: the next one comes up, and this one after it.
struct DoLaterButton: View {
    let model: SessionModel
    let entry: Entry

    var body: some View {
        if model.canDoLater(entry) {
            Button("Do later") {
                Keyboard.hide()
                if let words = model.doLater(entry) { UIAccessibility.post(notification: .announcement, argument: words) }
            }
            .buttonStyle(LinkButtonStyle())
            .accessibilityLabel("Do \(SessionWords.together(model.unitNames(entry))) later")
            .accessibilityHint("Opens the next lift")
            .accessibilityIdentifier("do-later")
        }
    }
}
