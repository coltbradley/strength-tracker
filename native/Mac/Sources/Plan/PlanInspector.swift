// A planned day opened beside the board: its notes, its parts and its table.
// Closed for editing the moment a session points at it.

import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

struct PlanInspector: View {
    let desk: PlanDesk
    let day: PlanBoardDay
    let page: PlanDayPage

    private var canEdit: Bool { desk.canEdit(day) }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s8) {
            head
            if let lock = page.lock { PlanLock(text: lock) }
            ForEach(page.problems, id: \.self) { Text($0).font(Words.plain).foregroundStyle(Theme.danger) }
            if let note = page.coachNotes { PlanNote(whose: "Coach", text: note) }
            if let note = page.ownNote { PlanNote(whose: "Your note", text: note) }
            if let empty = page.empty { Text(empty).font(Words.plain).foregroundStyle(Theme.textDim) }
            PlanTable(desk: desk, day: day, page: page, canEdit: canEdit)
            if canEdit { PlanAddExercise(desk: desk, day: day.id) }
        }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            HStack {
                Text(page.when).font(Words.plainStrong).foregroundStyle(Theme.accent)
                if !page.mark.word.isEmpty, page.mark.word != page.when { Text(page.mark.word).font(Words.plainStrong).foregroundStyle(Theme.textDim) }
            }
            Text(page.title).font(Words.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            if !page.facts.isEmpty { Text(page.facts).font(Words.plain).foregroundStyle(Theme.textDim) }
            if desk.canChange, !day.rows.isEmpty { PlanCopyMenu(desk: desk, day: day) }
        }
    }
}

struct PlanLock: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "lock")
            .font(Words.plain)
            .foregroundStyle(Theme.text)
            .padding(Tokens.s6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surfaceDanger, in: RoundedRectangle(cornerRadius: Tokens.rCard))
    }
}

struct PlanNote: View {
    let whose: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(whose).font(Words.plainStrong).foregroundStyle(Theme.text)
            Text(text).font(Words.plain).foregroundStyle(Theme.text).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Copy, to the same weekday or to any date.
struct PlanCopyMenu: View {
    let desk: PlanDesk
    let day: PlanBoardDay
    @State private var isPicking = false
    @State private var picked = Date()

    var body: some View {
        HStack(spacing: Tokens.s8) {
            if let next = PlanMoves.date(day, by: 7), next >= desk.today {
                Button("Copy to \(Dates.shortDay(next))") { desk.askToCopy(day, to: next) }.buttonStyle(LinkButtonStyle())
            }
            Button("Copy to a date") { open() }
                .buttonStyle(LinkButtonStyle())
                .popover(isPresented: $isPicking) { picker }
        }
    }

    private var picker: some View {
        VStack(alignment: .trailing, spacing: Tokens.s4) {
            DatePicker("Copy to", selection: $picked, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .environment(\.timeZone, .gmt)
            Button("Copy here", action: copy).buttonStyle(LinkButtonStyle())
        }
        .padding(Tokens.s8)
    }

    /// Whole days, counted in UTC, so no clock change moves one.
    private func open() {
        picked = Date(timeIntervalSince1970: Double(Dates.dayNumber(desk.today) ?? 0) * 86_400 + 43_200)
        isPicking = true
    }

    private func copy() {
        isPicking = false
        desk.askToCopy(day, to: Dates.localDate(picked, .gmt))
    }
}

/// Pick a lift; it starts as three sets of eight and is made right in the table.
struct PlanAddExercise: View {
    let desk: PlanDesk
    let day: String
    @State private var query = ""
    @State private var isOpen = false
    @FocusState private var hasKeyboard: Bool

    private var found: [PlanExercise] {
        query.trimmingCharacters(in: .whitespaces).isEmpty ? [] : Array(Fuzzy.rank(desk.exercises, query) { $0.name }.prefix(8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            if isOpen {
                search
                ForEach(found) { exercise in result(exercise) }
            } else {
                Button("Add exercise") {
                    isOpen = true
                    hasKeyboard = true
                }
                .buttonStyle(LinkButtonStyle())
                .disabled(desk.isWaiting)
            }
        }
    }

    private var search: some View {
        HStack {
            TextField("Exercise", text: $query, prompt: Text("Find an exercise"))
                .textFieldStyle(.plain)
                .font(Words.body)
                .focused($hasKeyboard)
                .onSubmit { if let first = found.first { add(first) } }
                .onExitCommand(perform: close)
                .padding(.horizontal, Tokens.s4)
                .frame(minHeight: Theme.minTarget)
                .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rSeg))
                .overlay { RoundedRectangle(cornerRadius: Tokens.rSeg).stroke(Theme.controlOutline, lineWidth: 1) }
            Button("Cancel", action: close).buttonStyle(LinkButtonStyle())
        }
        .onChange(of: hasKeyboard) { _, isTyping in desk.isTyping = isTyping }
        .onDisappear { desk.isTyping = false }
    }

    private func result(_ exercise: PlanExercise) -> some View {
        Button { add(exercise) } label: {
            Text(exercise.name).font(Words.plain).foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(exercise.name)")
    }

    private func add(_ exercise: PlanExercise) {
        close()
        Task { await desk.add(exercise, to: day) }
    }

    private func close() {
        query = ""
        isOpen = false
        hasKeyboard = false
    }
}
