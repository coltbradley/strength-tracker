// The filters over the record: the side, the dates, and the second row with
// what can be chosen of that side. What each one keeps is `RecordChoice`.

import StrengthPresentation
import StrengthSync
import SwiftUI

struct RecordFilters: View {
    @Binding var choice: RecordChoice
    /// What there is to choose from.
    let shown: RecordList.Shown?
    let today: String
    let pickLift: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if size >= .xxLarge {
                // Three words side by side do not fit; nothing here is cut short.
                FlowLayout(spacing: Tokens.s4) {
                    ForEach(RecordChoice.Side.allCases) { side in
                        FilterChip(title: side.rawValue, isOn: choice.side == side) { choice.show(side) }
                    }
                    dates
                    AddActivityButton()
                    chips
                    if choice.isNarrowed { clear }
                }
                .padding(.vertical, Tokens.s4)
                .padding(.horizontal, size.isAccessibilitySize ? 0 : Theme.gutter)
            } else {
                HStack(spacing: Tokens.s2) {
                    sides
                    dates
                    AddActivityButton()
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, Tokens.s4)
                if choice.side != .all || choice.isNarrowed {
                    HStack(spacing: 0) {
                        ScrollView(.horizontal) { HStack(spacing: Tokens.s4) { chips } }
                            .scrollIndicators(.hidden)
                            .contentMargins(.horizontal, Theme.gutter, for: .scrollContent)
                        if choice.isNarrowed { clear.padding(.trailing, Theme.gutter) }
                    }
                }
            }
        }
        .background(Theme.paper)
    }

    // MARK: the first row

    /// The system's segments are lower than a finger.
    private var sides: some View {
        HStack(spacing: 0) {
            ForEach(RecordChoice.Side.allCases) { side in
                let isOn = choice.side == side
                Button { choice.show(side) } label: {
                    Text(side.rawValue).font(Words.noteStrong).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(isOn ? Theme.text : Theme.textDim)
                        .frame(maxWidth: .infinity, minHeight: Theme.minTarget - Tokens.s3)
                        .background { if isOn { RoundedRectangle(cornerRadius: Tokens.rCard).fill(Theme.card) } }
                        .overlay { if isOn { RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1) } }
                        .padding(.vertical, Tokens.s3 / 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.horizontal, Tokens.s3 / 2)
        .background(Theme.key, in: RoundedRectangle(cornerRadius: Tokens.rCard + Tokens.s3 / 2))
    }

    private var dates: some View {
        Menu {
            Picker("Dates", selection: $choice.span) {
                Text("Any time").tag(RecordChoice.Span?.none)
                ForEach([RecordChoice.Span.thisMonth, .lastThreeMonths] + (shown?.years ?? []).map { .year($0) }, id: \.self) {
                    Text($0.title(today: today)).tag(RecordChoice.Span?.some($0))
                }
            }
        } label: {
            Image(systemName: "calendar")
                .font(Typeface.sans(20, .bold))
                .foregroundStyle(choice.span == nil ? Theme.text : Theme.accent)
                .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Dates")
        .accessibilityValue(choice.span?.title(today: today) ?? "Any time")
        .accessibilityIdentifier("record-dates")
    }

    // MARK: the second row

    /// What is chosen, which a tap takes away; then what else there is.
    @ViewBuilder private var chips: some View {
        ForEach(choice.chips(today: today)) { chip in
            FilterChip(title: chip.title, trailing: "xmark", isOn: true) { choice.remove(chip.part) }
                .accessibilityHint("Takes this filter away")
                .accessibilityIdentifier("filter-on-\(chip.part.rawValue)")
        }
        switch choice.side {
        case .all: EmptyView()
        case .endurance:
            if choice.kind == nil {
                ForEach(RecordChoice.Kind.allCases) { kind in FilterChip(title: kind.rawValue) { choice.choose(kind) } }
            } else if choice.kind == .runs, choice.ground == nil {
                ForEach(shown?.grounds ?? []) { ground in FilterChip(title: ground.title) { choice.choose(ground) } }
            }
        case .strength:
            if choice.lift == nil {
                FilterChip(title: "Lift", trailing: "chevron.down", action: pickLift)
                    .accessibilityHint("Shows the workouts with one lift")
                    .accessibilityIdentifier("filter-lift")
            }
            if choice.workout == nil, let names = shown?.workouts, !names.isEmpty {
                Menu {
                    ForEach(names.prefix(40), id: \.self) { name in Button(name) { choice.choose(workout: name) } }
                } label: {
                    FilterFace(title: "Workout", trailing: "chevron.down", isOn: false)
                }
                .accessibilityIdentifier("filter-workout")
            }
        }
    }

    private var clear: some View {
        Button { choice.clear() } label: {
            Text("Clear").font(Words.noteStrong).foregroundStyle(Theme.accent).fixedSize()
                .padding(.leading, Tokens.s4)
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear filters")
        .accessibilityIdentifier("filters-clear")
    }
}

private struct FilterChip: View {
    let title: String
    var trailing: String?
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { FilterFace(title: title, trailing: trailing, isOn: isOn) }
            .buttonStyle(RowButtonStyle())
            .accessibilityLabel(title)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Smaller than the room it answers in, which is a finger's.
private struct FilterFace: View {
    let title: String
    let trailing: String?
    let isOn: Bool
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        HStack(spacing: Tokens.s3) {
            Text(title).font(Words.noteStrong).lineLimit(size.isAccessibilitySize ? nil : 1).multilineTextAlignment(.leading)
            if let trailing { Image(systemName: trailing).font(Words.smallStrong).accessibilityHidden(true) }
        }
        .foregroundStyle(isOn ? Theme.onAccent : Theme.text)
        .padding(.horizontal, Tokens.s6)
        .padding(.vertical, Tokens.s3)
        .background(isOn ? Theme.accent : Theme.key, in: Capsule())
        .frame(minHeight: Theme.minTarget)
        .contentShape(Rectangle())
    }
}

/// One lift to show the workouts of, found by its name.
struct RecordLiftPicker: View {
    /// Every lift there is, the last done first.
    let lifts: [RecordRow]
    let pick: (RecordChoice.Lift) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model

    var body: some View {
        let words = SearchWords.key(search).split(separator: " ")
        let found = lifts.filter { r in
            let key = SearchWords.key(r.name)
            return words.allSatisfy { key.contains($0) }
        }
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if found.isEmpty { Text(lifts.isEmpty ? "No lifts logged yet." : "No lift is called that.").font(Words.body).foregroundStyle(Theme.textDim).padding(.top, Tokens.s8) }
                    ForEach(found) { r in
                        Button {
                            pick(.init(id: r.exerciseId, name: r.name))
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: Tokens.s1) {
                                Text(r.name).font(Words.strong).foregroundStyle(Theme.text)
                                Text(RecordText.lift(r, today: model.localDate, timeZone: .current)).font(Words.note).foregroundStyle(Theme.textDim)
                            }
                            .multilineTextAlignment(.leading)
                            .padding(.vertical, Tokens.s4)
                            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
                            .contentShape(Rectangle())
                            .overlay(alignment: .bottom) { Rectangle().fill(Theme.ruleHair).frame(height: 1) }
                        }
                        .buttonStyle(RowButtonStyle())
                        .accessibilityIdentifier("pick-lift-\(r.exerciseId)")
                    }
                }
                .padding(.horizontal, Theme.gutter)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(Theme.paper.ignoresSafeArea())
            .safeAreaInset(edge: .top, spacing: 0) {
                RecordSearchField(text: $search, prompt: "Find a lift", id: "pick-lift-search")
                    .padding(.horizontal, Theme.gutter).padding(.vertical, Tokens.s4)
                    .background(Theme.paper)
            }
            .navigationTitle("Workouts with a lift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
        }
    }
}

struct RecordSearchField: View {
    @Binding var text: String
    let prompt: String
    let id: String
    @FocusState private var isTyping: Bool

    var body: some View {
        HStack(spacing: Tokens.s4) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Theme.placeholder))
                .font(Words.body).foregroundStyle(Theme.text)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($isTyping)
                .accessibilityIdentifier(id)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark").foregroundStyle(Theme.textDim)
                        .frame(width: Theme.minTarget, height: Theme.minTarget)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, Tokens.s6)
        .frame(minHeight: Theme.minTarget)
        .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
        .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1))
        // The whole box, not the line of text in it.
        .contentShape(Rectangle())
        .onTapGesture { isTyping = true }
    }
}
