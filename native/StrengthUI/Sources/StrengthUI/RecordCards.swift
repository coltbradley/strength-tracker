// The parts of a lift's page and a session's page that every device shows: the
// iPhone puts them in a column, the Mac side by side. They only draw what
// `LiftPage` and `SessionPage` decided.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthStyle
import SwiftUI

// MARK: A lift

/// The one number, what it is and the best there has been.
public struct LiftLeadView: View {
    let lead: LiftPage.Lead
    public init(lead: LiftPage.Lead) { self.lead = lead }

    public var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(lead.figure).font(Words.figure).foregroundStyle(Theme.text)
            Text(lead.label).font(Words.body).foregroundStyle(Theme.text)
            Text(lead.best).font(Words.body).foregroundStyle(Theme.textDim)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("lift-lead")
    }
}

/// The lift's sessions, newest first; a row opens its session.
public struct LiftSessionsCard: View {
    let sessions: [LiftPage.Session]
    let shown: Int
    let open: (String) -> Void
    @State private var isWhole = false

    public init(sessions: [LiftPage.Session], shown: Int, open: @escaping (String) -> Void) {
        self.sessions = sessions
        self.shown = shown
        self.open = open
    }

    public var body: some View {
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(RecordWords.recentSessions).eyebrow(weight: .bold).accessibilityAddTraits(.isHeader)
                ForEach(isWhole ? sessions : Array(sessions.prefix(shown))) { s in
                    Button { open(s.id) } label: { row(s) }
                        .buttonStyle(RowButtonStyle())
                        .accessibilityIdentifier("lift-session")
                }
                if sessions.count > shown {
                    MoreButton(closed: "Show \(sessions.count - shown) more", open: "Show the newest \(shown)", isOpen: $isWhole).buttonStyle(RowButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle(radius: Tokens.radiusCard)
        }
    }

    func row(_ s: LiftPage.Session) -> some View {
        HStack {
            #if os(macOS)
            Text(s.day).font(Words.note).foregroundStyle(Theme.textDim).frame(width: 110, alignment: .leading)
            Text(s.sets).font(Words.strong).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
            #else
            VStack(alignment: .leading, spacing: Tokens.s1) {
                Text(s.day).font(Words.note).foregroundStyle(Theme.textDim)
                Text(s.sets).font(Words.strong).foregroundStyle(Theme.text)
            }
            .multilineTextAlignment(.leading)
            #endif
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(Theme.textDim).accessibilityHidden(true)
        }
        .padding(.vertical, Tokens.s4)
        .frame(minHeight: Theme.minTarget)
        .contentShape(Rectangle())
    }
}

/// The best set at each load, or only the ones no heavier set has beaten.
public struct LiftRecordsCard: View {
    let page: LiftPage
    @State private var allLoads = false
    public init(page: LiftPage) { self.page = page }

    public var body: some View {
        if !page.records.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(allLoads ? RecordWords.everyLoad : RecordWords.recordsOnly).eyebrow(weight: .bold).padding(.bottom, Tokens.s4)
                    .accessibilityAddTraits(.isHeader)
                ForEach(allLoads ? page.allRecords : page.records) { r in
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.set).font(Typeface.mono(15, .bold)).foregroundStyle(Theme.text)
                        Spacer()
                        Text(r.day).font(Words.note).foregroundStyle(Theme.textDim)
                    }
                    .frame(minHeight: 32)
                    .accessibilityElement(children: .combine)
                }
                if page.allRecords.count > page.records.count {
                    Button(allLoads ? "Records only" : "All loads") { allLoads.toggle() }.buttonStyle(LinkButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle(radius: Tokens.radiusCard)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("rep-records")
        }
    }
}

// MARK: A session

/// One lift of a session: what was done, planned, noted and not yet saved. It
/// folds to its name and a line where the page passes `isOpen`, but never with
/// sets that are not saved.
public struct SessionLiftCard: View {
    let lift: SessionPage.Lift
    let name: String?
    /// What a line about sets that need looking at ends with; only a device that logs has them.
    let review: String?
    /// What the session set as a best, in words.
    let best: String?
    /// The lift against its last time, where that is known.
    let last: LastTime?
    let isOpen: Binding<Bool>?
    /// Opens one set to be fixed; nil where none can be.
    let fix: ((String) -> Void)?
    let open: () -> Void

    public init(lift: SessionPage.Lift, name: String?, review: String? = nil, best: String? = nil, last: LastTime? = nil,
                isOpen: Binding<Bool>? = nil, fix: ((String) -> Void)? = nil, open: @escaping () -> Void) {
        self.lift = lift
        self.isOpen = lift.staysOpen ? nil : isOpen
        self.name = name
        self.review = review
        self.best = best
        self.last = last
        self.fix = fix
        self.open = open
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            if let isOpen {
                FoldHeader(name ?? RecordWords.unnamed, line: lift.line(best: best, last: last), isOpen: isOpen.wrappedValue, face: .lift) {
                    isOpen.wrappedValue.toggle()
                }
                .accessibilityIdentifier("fold-lift-\(lift.id)")
            } else {
                Text(name ?? RecordWords.unnamed).font(Words.strong).foregroundStyle(Theme.text).frame(minHeight: Theme.minTarget)
                    .accessibilityAddTraits(.isHeader)
            }
            if isOpen?.wrappedValue ?? true { details }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(radius: Tokens.radiusCard)
    }

    @ViewBuilder var details: some View {
        ForEach(lift.lines) { line($0) }
        if let best { Text(best).font(Words.noteStrong).foregroundStyle(Theme.accent).accessibilityIdentifier("session-best") }
        if let last { LastTimeView(last: last) }
        if let planned = lift.planned { dim(planned) }
        ForEach(lift.notes) { n in
            VStack(alignment: .leading, spacing: 0) {
                Text("Note on \(n.set)").font(Words.small).foregroundStyle(Theme.textDim)
                Text(n.text).font(Words.plain).foregroundStyle(Theme.text)
            }
        }
        ForEach(lift.unsaved, id: \.self) { u in
            let isReview = review.map(u.hasSuffix) ?? false
            Text("\(isReview ? "!" : "◐") \(u)").font(Typeface.mono(13)).foregroundStyle(isReview ? Theme.danger : Theme.textDim)
                .accessibilityLabel(u)
        }
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Tokens.s9) { ways }
            VStack(alignment: .leading, spacing: 0) { ways }
        }
    }

    @ViewBuilder var ways: some View {
        Button("Lift history", action: open)
            .buttonStyle(LinkButtonStyle())
            .accessibilityLabel("History of \(name ?? RecordWords.unnamed)")
            .accessibilityIdentifier("session-lift-\(lift.id)")
        if let fix, !lift.sets.isEmpty {
            Menu {
                ForEach(lift.sets) { s in Button(s.words) { fix(s.id) } }
            } label: {
                Text("Fix a set").font(Typeface.sans(16, .bold)).foregroundStyle(Theme.accent)
                    .frame(minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Fix a set of \(name ?? RecordWords.unnamed)")
            .accessibilityIdentifier("fix-set-\(lift.id)")
        }
    }

    func line(_ l: SessionPage.Line) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            if let label = l.label { Text(label).font(Words.small).foregroundStyle(Theme.textDim) }
            Text(l.words).font(l.label == nil ? Words.heading : Words.body).foregroundStyle(Theme.text)
            if let rpe = l.rpe { dim(rpe) }
        }
        .accessibilityElement(children: .combine)
    }

    func dim(_ s: String) -> some View { Text(s).font(Words.note).foregroundStyle(Theme.textDim) }
}

/// "+2.5 kg at the same reps" with its mark, and what it is read against.
struct LastTimeView: View {
    let last: LastTime

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            if let headline = last.headline {
                // The mark goes under the words where they need the whole line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Tokens.s6) {
                        words(headline)
                        Spacer(minLength: 0)
                        mark
                    }
                    VStack(alignment: .leading, spacing: Tokens.s4) {
                        words(headline)
                        mark
                    }
                }
            }
            if let detail = last.detail { Text(detail).font(Words.note).foregroundStyle(Theme.textDim) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("session-last-time")
    }

    func words(_ s: String) -> some View { Text(s).font(Words.plainStrong).foregroundStyle(Theme.text) }

    /// The ring in the middle is last time, the dot is this session: to its right is more.
    @ViewBuilder var mark: some View {
        if let offset = last.offset {
            ZStack {
                Capsule().fill(Theme.rule).frame(height: 2)
                Circle().fill(Theme.card).overlay(Circle().stroke(Theme.textDim, lineWidth: 1.5)).frame(width: 10, height: 10)
                Circle().fill(Theme.completed).frame(width: 10, height: 10).offset(x: offset * 31)
            }
            .frame(width: 72, height: 12)
            .accessibilityHidden(true)
        }
    }
}

public struct SessionSkipsCard: View {
    let skips: [SessionRead.Skip]
    public init(skips: [SessionRead.Skip]) { self.skips = skips }

    public var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text(RecordWords.skipped).eyebrow(weight: .bold).accessibilityAddTraits(.isHeader)
            ForEach(skips) { Text($0.words).font(Words.body).foregroundStyle(Theme.text) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(radius: Tokens.radiusCard)
        .accessibilityIdentifier("session-skips")
    }
}
#endif
