// The record on a big screen: everything done in one list beside the one that
// is open, a lift's page and a session's page. The iPhone has its own, which
// lay its log over the same models and the same cards (RecordCards.swift).

#if os(macOS)
import AppKit
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

// MARK: The list and what is open

public struct RecordScreen<Detail: View>: View {
    let reads: any AnalysisReads & EnduranceReads & RecordReads
    let timeZone: TimeZone
    let today: String
    let reload: Int
    /// nil: the newest one shows.
    let page: DeskPage?
    /// Goes up when the search is asked for.
    let search: Int
    let select: (DeskPage) -> Void
    let detail: (DeskPage) -> Detail

    @State private var timeline: RecordTimeline?
    /// Reads that gave neither an answer nor a saved copy, in words.
    @State private var missing: [String] = []
    @State private var banner: String?
    @State private var filter = RecordFilter.all
    @State private var words = ""
    /// How many runs the list asks for; "Show older" asks for more.
    @State private var asked = 200
    @FocusState private var isSearching: Bool

    public init(reads: any AnalysisReads & EnduranceReads & RecordReads, timeZone: TimeZone, today: String, reload: Int, page: DeskPage?, search: Int,
                select: @escaping (DeskPage) -> Void, @ViewBuilder detail: @escaping (DeskPage) -> Detail) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
        self.page = page
        self.search = search
        self.select = select
        self.detail = detail
    }

    public var body: some View {
        let weeks = timeline?.weeks(filter, search: words) ?? []
        let shown = page ?? weeks.first?.rows.first?.page
        HSplitView {
            VStack(spacing: 0) {
                tools
                list(weeks, shown)
            }
            .frame(minWidth: 290, idealWidth: 330, maxWidth: 440, maxHeight: .infinity)
            Group {
                if let shown {
                    // A new identity a page, so one never shows under another's name.
                    detail(shown).id(shown.key)
                } else {
                    Color.clear
                }
            }
            .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: [reload, asked, GivenNames.revision]) { await load() }
        // After this update: the pane may only just have been shown.
        .onChange(of: search, initial: true) { _, asked in if asked > 0 { Task { isSearching = true } } }
    }

    var tools: some View {
        VStack(spacing: Tokens.s4) {
            HStack(spacing: Tokens.s3) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                TextField("Search", text: $words, prompt: Text("Lift, name or day").foregroundStyle(Theme.placeholder))
                    .textFieldStyle(.plain)
                    .focused($isSearching)
                    .onExitCommand {
                        words = ""
                        isSearching = false
                    }
                    .accessibilityIdentifier("record-search")
                if !words.isEmpty {
                    Button { words = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textDim) }
                        .buttonStyle(.plain)
                        .help("Clear the search")
                        .accessibilityLabel("Clear search")
                }
            }
            .font(Words.body)
            .padding(.horizontal, Tokens.s4)
            .frame(height: 30)
            .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
            .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(isSearching ? Theme.accent : Theme.controlOutline, lineWidth: 1))
            Picker("Show", selection: $filter) {
                ForEach(RecordFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(Tokens.s6)
    }

    @ViewBuilder func list(_ weeks: [RecordTimeline.Week], _ shown: DeskPage?) -> some View {
        if let timeline {
            List(selection: selection(shown)) {
                ForEach(notes(weeks), id: \.self) { Text($0).font(Words.note).foregroundStyle(Theme.textDim) }
                ForEach(weeks) { week in
                    Section {
                        ForEach(week.rows) { RecordRowView(row: $0).tag($0.id) }
                    } header: {
                        Text(week.title).font(Words.noteStrong).foregroundStyle(Theme.textDim)
                    }
                }
                if timeline.hasOlder(filter) {
                    Button("Show older") { asked = ActivityListModel.more(than: asked) }.buttonStyle(LinkButtonStyle())
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Only what went wrong, or that there is nothing.
    func notes(_ weeks: [RecordTimeline.Week]) -> [String] {
        var out = [banner].compactMap { $0 } + missing
        if weeks.isEmpty, missing.isEmpty { out.append(words.isEmpty ? filter.nothing : "Nothing you have recorded matches “\(words)”.") }
        return out
    }

    /// Clicking beside the rows leaves the open one open.
    func selection(_ shown: DeskPage?) -> Binding<String?> {
        Binding(get: { shown?.key }, set: { id in
            guard let id, id != shown?.key, let row = timeline?.row(id) else { return }
            select(row.page)
        })
    }

    func load() async {
        let reads = reads, asked = asked, today = today, zone = timeZone
        async let history = reads.history(limit: nil)
        async let activities = reads.activities(limit: asked)
        async let lifts = reads.sessionLifts()
        let (h, a, l) = await (history, activities, lifts)
        // A long history is a few thousand dates to read: not on the main thread.
        let built = await Task.detached { RecordTimeline.build(history: h?.value, activities: a?.value, lifts: l?.value, today: today, timeZone: zone) }.value
        guard !Task.isCancelled else { return }
        timeline = built
        missing = [h == nil ? "Couldn’t load your sessions." : nil, a == nil ? "Couldn’t load your runs and ski days." : nil,
                   h != nil && l == nil ? "Couldn’t load which lifts each session holds." : nil].compactMap { $0 }
        banner = h.flatMap { Freshness.banner(stale: $0.stale, fetchedAt: $0.fetchedAt, timeZone: zone) }
            ?? a.flatMap { Freshness.banner(stale: $0.stale, fetchedAt: $0.fetchedAt, timeZone: zone) }
    }
}

struct RecordRowView: View {
    let row: RecordTimeline.Row

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
            Image(systemName: row.symbol).foregroundStyle(row.kind == .lifting ? Theme.accent : Theme.info)
                .frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Tokens.s1) {
                Text(row.title).font(Words.strong).foregroundStyle(Theme.text).lineLimit(1)
                Text(row.line).font(Words.note).foregroundStyle(Theme.textDim)
                if let detail = row.detail { Text(detail).font(Words.small).foregroundStyle(Theme.textDim).lineLimit(2) }
            }
        }
        .padding(.vertical, Tokens.s2)
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("\(row.title)\n\(row.line)" + (row.detail.map { "\n\($0)" } ?? ""), forType: .string)
            }
        }
    }
}

// MARK: One lift

public struct LiftScreen: View {
    let reads: any RecordReads
    let id: String
    let name: String?
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    let openSession: (String) -> Void

    public init(reads: any RecordReads, id: String, name: String?, timeZone: TimeZone, unit: LoadUnit, today: String, reload: Int,
                openSession: @escaping (String) -> Void) {
        self.reads = reads
        self.id = id
        self.name = name
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.reload = reload
        self.openSession = openSession
    }

    public var body: some View {
        let reads = reads, id = id
        let charted = LiftPage.chartedFrom(today: today), weeks = LiftPage.firstWeek(today: today) ?? today
        ReadView(reload: reload, timeZone: timeZone, load: { await reads.lift(id: id, chartedFrom: charted, weeksFrom: weeks) }) { record in
            LiftPageView(name: record.name ?? name ?? RecordWords.unnamed, page: LiftPage.build(LiftFacts(record), unit: unit, today: today, timeZone: timeZone),
                         goal: record.goal.map { RecordWords.goal($0, unit: unit, today: today) }, openSession: openSession)
        }
    }
}

struct LiftPageView: View {
    let name: String
    let page: LiftPage
    let goal: String?
    let openSession: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                Text(name).font(Words.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                if let lead = page.lead { LiftLeadView(lead: lead) }
                if let goal { Text(goal).font(Words.body).foregroundStyle(Theme.textDim) }
                if page.lead == nil, page.sessions.isEmpty, page.allRecords.isEmpty {
                    Text(RecordWords.noSetsForLift).font(Words.body).foregroundStyle(Theme.textDim)
                }
                if let chart = page.chart { LiftChartView(chart: chart, height: 300).cardStyle(radius: Tokens.radiusCard) }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: Tokens.s8) {
                        sessions.frame(minWidth: 380, maxWidth: .infinity)
                        side.frame(width: 320)
                    }
                    VStack(alignment: .leading, spacing: Tokens.s8) {
                        sessions
                        side
                    }
                }
            }
            .padding(Tokens.s9)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }

    var sessions: some View { LiftSessionsCard(sessions: page.sessions, shown: 12, open: openSession) }

    var side: some View {
        VStack(spacing: Tokens.s8) {
            if let weeks = page.weeks { SetWeeksView(weeks: weeks).cardStyle(radius: Tokens.radiusCard) }
            LiftRecordsCard(page: page)
        }
    }
}

// MARK: One session

public struct SessionScreen: View {
    let reads: any RecordReads
    let id: String
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    let openLift: (String, String?) -> Void

    /// `openLift` gets the exercise's id, and its name where it is known.
    public init(reads: any RecordReads, id: String, timeZone: TimeZone, unit: LoadUnit, today: String, reload: Int, openLift: @escaping (String, String?) -> Void) {
        self.reads = reads
        self.id = id
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.reload = reload
        self.openLift = openLift
    }

    public var body: some View {
        let reads = reads, id = id
        ReadView(reload: reload, timeZone: timeZone, load: { await reads.session(id: id) }) { record in
            if let read = SessionRead.build(record, unit: unit, today: today, timeZone: timeZone) {
                SessionPageView(read: read, openLift: openLift)
            } else {
                ContentUnavailableView("This session is not here any more", systemImage: "dumbbell", description: Text("It may have been discarded on the iPhone."))
            }
        }
    }
}

struct SessionPageView: View {
    let read: SessionRead
    let openLift: (String, String?) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s8) {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text(read.title).font(Words.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                    Text(read.line).font(Words.body).foregroundStyle(Theme.textDim).accessibilityIdentifier("session-line")
                    if let note = read.note { Text(note).font(Words.body).foregroundStyle(Theme.text).padding(.top, Tokens.s4) }
                }
                if read.isEmpty { Text(RecordWords.noSetsInSession).font(Words.body).foregroundStyle(Theme.textDim) }
                LazyVGrid(columns: cardColumns(minimum: 330), alignment: .leading, spacing: 16) {
                    ForEach(read.page.lifts) { lift in
                        SessionLiftCard(lift: lift, name: read.names[lift.id]) { openLift(lift.id, read.names[lift.id]) }
                    }
                    if !read.skips.isEmpty { SessionSkipsCard(skips: read.skips) }
                }
            }
            .padding(Tokens.s9)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
    }
}
#endif
