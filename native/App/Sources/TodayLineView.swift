// The line at the top of Today: what to do today and why (TodayLine.swift
// decides it). It is read beside the plan and never holds it up, and its place
// is kept from the first look, so nothing below it moves when it arrives.

import StrengthPresentation
import StrengthReads
import StrengthStore
import SwiftUI

/// What the line needs besides what Today reads already.
@MainActor @Observable
final class TodayLineSide {
    private(set) var adaptations: Cached<[Adaptation]>?
    private(set) var injuries: [TodayFacts.Injury]?
    /// The long runs, and which of them the server asks about.
    private(set) var fuel: Cached<[FuelRun]>?
    /// The first two were asked for, answered or not.
    private(set) var asked = false
    private var owner: String?
    private var lastRead = LastRead()

    /// `isShownAgain`: the page came back into sight, and what was read a moment ago stands.
    func load(_ app: AppModel, isShownAgain: Bool = false) async {
        let key = app.readKey
        if isShownAgain, lastRead.holds(key) { return }
        guard let account = app.account else { return }
        if owner != account.ownerId {
            // One person's body is never drawn for another.
            owner = account.ownerId
            adaptations = nil
            injuries = nil
            fuel = nil
            asked = false
        }
        let source = RunReads.source(for: app)
        // The line does not wait for the least of its reasons.
        let mine = owner
        Task {
            if let runs = await source?.fuelHistory(), mine == owner { fuel = runs }
        }
        async let waiting = Self.waiting(source)
        let known = await account.reads.injuries(ownerId: account.ownerId)
        let answers = await waiting
        guard !Task.isCancelled, owner == app.account?.ownerId else { return }
        adaptations = answers
        // A saved list still says what is tracked; the rest is not known from it.
        let open = known.map { Injuries.withPending($0.value, log: account.log).filter { $0.closedOn == nil }.map(Self.injury) }
        injuries = known?.stale != nil && open?.isEmpty == true ? nil : open
        asked = true
        lastRead.keep(key)
    }

    func decide(_ app: AppModel, id: String, accept: Bool) async throws {
        guard let source = RunReads.source(for: app) else { throw RunningPlanError.signedOut }
        try await source.decideAdaptation(id: id, accept: accept)
    }

    private static func waiting(_ source: RunReads.Source?) async -> Cached<[Adaptation]>? { await source?.adaptations() }

    nonisolated private static func injury(_ e: InjuryState) -> TodayFacts.Injury {
        TodayFacts.Injury(id: e.episodeId, label: e.label, openedOn: e.openedOn, lastOn: e.lastReportedOn, reports: e.reports)
    }
}

/// The line, or the place kept for it.
struct TodayLineSlot: View {
    let line: TodayLine?
    let open: (TodayLine) -> Void
    @Environment(\.tabIsShown) private var tabIsShown
    /// Kept while this look at Today lasts, whatever was found.
    @State private var isKept = true
    @ScaledMetric(relativeTo: .callout) private var height: CGFloat = 84

    var body: some View {
        Group {
            if let line {
                if line.opens {
                    Button { open(line) } label: { words(line) }
                        .buttonStyle(.plain)
                        .accessibilityHint(line.isSafety ? "Opens what is planned" : "Opens why, and your choices")
                        .accessibilityIdentifier("today-line")
                } else {
                    words(line)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("today-line")
                }
            } else if isKept {
                Color.clear.frame(height: height).accessibilityHidden(true)
            }
        }
        .onChange(of: tabIsShown) { _, isShown in if isShown { isKept = false } }
    }

    private func words(_ line: TodayLine) -> some View {
        HStack(spacing: Tokens.s5) {
            if line.isSafety {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger).accessibilityLabel("Safety")
            }
            VStack(alignment: .leading, spacing: Tokens.s1) {
                Text(verbatim: line.what).font(Words.strong).foregroundStyle(Theme.text)
                if !line.why.isEmpty { Text(verbatim: line.why).font(Words.plain).foregroundStyle(Theme.textDim) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if line.opens {
                Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Tokens.s8)
        .padding(.vertical, Tokens.s5)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .cardStyle(padding: 0, radius: Tokens.radiusCard)
        .contentShape(Rectangle())
    }
}

/// Why, and what the person can do about it. What opens another page is done
/// by Today once this one has closed.
struct TodayLineSheet: View {
    let line: TodayLine
    let canStart: Bool
    let decide: (String, Bool) async throws -> Void
    let act: (TodayLine.Action) -> Void
    let ignore: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var answer: String?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                Text(verbatim: line.what).font(Words.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                if !line.why.isEmpty { Text(verbatim: line.why).font(Words.body).foregroundStyle(Theme.text) }
                ForEach(line.details, id: \.self) { Text(verbatim: $0).font(Words.plain).foregroundStyle(Theme.textDim) }
                if let answer {
                    Text(answer).font(Words.strong).foregroundStyle(Theme.text).accessibilityIdentifier("today-line-answered")
                    Button("Done") { dismiss() }
                        .buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
                        .accessibilityIdentifier("today-line-done")
                } else {
                    choices
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.gutter)
            .padding(.vertical, Tokens.s9)
        }
        .background(Theme.paper.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder
    private var choices: some View {
        if let error {
            Text(error).font(Words.plain).foregroundStyle(Theme.danger).accessibilityIdentifier("today-line-error")
        }
        ForEach(Array(line.actions.enumerated()), id: \.offset) { _, action in button(action) }
        if line.canIgnore {
            Button("Ignore for today") {
                ignore()
                dismiss()
            }
            .buttonStyle(LinkButtonStyle(color: Theme.textDim))
            .disabled(busy)
            .accessibilityIdentifier("today-line-ignore")
        }
    }

    @ViewBuilder
    private func button(_ action: TodayLine.Action) -> some View {
        switch action {
        case .decide(let id):
            Button(busy ? "Saving…" : "Accept") { Task { await send(id, true) } }
                .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 18))
                .disabled(busy)
                .accessibilityIdentifier("today-line-accept")
            Button("No, keep the plan") { Task { await send(id, false) } }
                .buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
                .disabled(busy)
                .accessibilityIdentifier("today-line-no")
        case .openDay(_, let title):
            key("Open \(title)", action)
        case .start(_, let title):
            if canStart {
                Button("Start \(title)") { leave(action) }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 18))
                    .accessibilityIdentifier("today-line-start")
            }
        case .checkIn:
            key("Check in", action)
        case .addFuel:
            Button("Add what you took") { leave(action) }
                .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 18))
                .accessibilityIdentifier("today-line-fuel")
        case .skipFuel:
            key("Don’t ask about this run", action)
        }
    }

    private func key(_ title: String, _ action: TodayLine.Action) -> some View {
        Button(title) { leave(action) }.buttonStyle(KeyButtonStyle(height: Tokens.tap, size: 18))
    }

    private func leave(_ action: TodayLine.Action) {
        act(action)
        dismiss()
    }

    private func send(_ id: String, _ accept: Bool) async {
        busy = true
        defer { busy = false }
        do {
            try await decide(id, accept)
            error = nil
            answer = accept ? TodayLine.accepted : TodayLine.declined
        } catch {
            self.error = PlanWeekText.failure(error)
        }
    }
}
