// The analysis screens: training history, every lift's trend, and the season
// with the planned days around today. Read-only. Every number shown comes
// from a StrengthPresentation model; loads print through StrengthCore.

#if canImport(SwiftUI)
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

// MARK: History

public struct HistoryScreen: View {
    let reads: any AnalysisReads
    let timeZone: TimeZone
    let reload: Int

    public init(reads: any AnalysisReads, timeZone: TimeZone, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.reload = reload
    }

    public var body: some View {
        let reads = reads
        ReadView(reload: reload, timeZone: timeZone, load: { await reads.history(limit: nil) }) { page in
            let weeks = HistoryModel.weeks(page, timeZone: timeZone)
            if weeks.isEmpty {
                ContentUnavailableView("No sessions yet", systemImage: "dumbbell",
                                       description: Text("Sessions logged on the iPhone appear here."))
            } else {
                List {
                    ForEach(weeks) { week in
                        Section("Week of \(Dates.shortDay(week.id))") {
                            ForEach(week.rows) { HistoryRowView(row: $0) }
                        }
                    }
                }
            }
        }
        .navigationTitle("History")
    }
}

struct HistoryRowView: View {
    let row: HistoryRow
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(Words.strong)
                Text(Dates.shortDay(row.localDate)).font(Words.note).foregroundStyle(Theme.textDim)
            }
            Spacer()
            if row.isOpen {
                Text("In progress").foregroundStyle(Theme.accent)
            } else if let minutes = row.durationMinutes {
                Text("\(minutes) min").foregroundStyle(Theme.textDim)
            }
            Text("\(row.workingSets) working · \(row.totalSets) sets")
                .monospacedDigit()
                .frame(minWidth: 140, alignment: .trailing)
            if let rpe = row.sessionRpe {
                Text("RPE \(rpe.formatted(.number.precision(.fractionLength(0...1))))")
                    .foregroundStyle(Theme.textDim)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: All lifts

/// Every lift of the window in the rows Trends uses, then the ones done at a
/// fixed weight.
public struct TrendsScreen: View {
    let reads: any AnalysisReads & TrainingTrendsReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let weeks: Int
    let reload: Int
    let openLift: ((String, String) -> Void)?

    /// `weeks`: how far back the window reaches. `today`: the athlete's local date.
    public init(reads: any AnalysisReads & TrainingTrendsReads, timeZone: TimeZone, unit: LoadUnit, today: String, weeks: Int, reload: Int,
                openLift: ((String, String) -> Void)? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.weeks = weeks
        self.reload = reload
        self.openLift = openLift
    }

    public var body: some View {
        let reads = reads, weeks = weeks, window = TrendWindow.ending(today, weeks: 26)
        ScrollView {
            LazyVGrid(columns: cardColumns(minimum: 420), spacing: 16) {
                CardFrame(title: "Estimated max") {
                    BlockRead(reload: reload, timeZone: timeZone, load: { await reads.liftTrends(weeks: weeks) }) { data in
                        let rows = LiftTrends.rows(data, timeZone: timeZone, unit: unit, today: today)
                        if rows.isEmpty { NoteText(LiftTrends.empty) } else {
                            NoteText(LiftTrends.about(weeks: weeks))
                            LiftRows(rows: rows, openLift: openLift)
                        }
                    }
                }
                CardFrame(title: "At one weight") {
                    BlockRead(reload: reload, timeZone: timeZone, load: { await reads.strengthPanel(window) }) { data in
                        let rows = StrengthPanelModel.build(data, unit: unit).benchmarks
                        NoteText(rows.isEmpty ? StrengthPanelModel.noBenchmarks : StrengthPanelModel.aboutBenchmarks)
                        LiftRows(rows: rows, openLift: openLift)
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle("All lifts")
    }
}

// MARK: Season and plan

public struct SeasonScreen: View {
    let reads: any AnalysisReads
    let timeZone: TimeZone
    let today: String
    let calendarFrom: String
    let calendarTo: String
    let unit: LoadUnit
    let reload: Int

    @State private var gates = GateCheck.loading
    @State private var gatesBanner: String?

    /// `today` and the calendar range are local dates (YYYY-MM-DD) in the
    /// user's zone.
    public init(reads: any AnalysisReads, timeZone: TimeZone, unit: LoadUnit, today: String, calendarFrom: String, calendarTo: String, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.calendarFrom = calendarFrom
        self.calendarTo = calendarTo
        self.reload = reload
    }

    public var body: some View {
        #if os(macOS)
        VSplitView {
            seasonPane
            calendarPane
        }
        .navigationTitle("Season")
        #else
        // One page to scroll: two panes would each get half a phone.
        ScrollView {
            VStack(spacing: 0) {
                seasonPane
                calendarPane
            }
        }
        .navigationTitle("Season")
        #endif
    }

    var seasonPane: some View {
        let reads = reads
        return ReadView(reload: reload, timeZone: timeZone, load: { await reads.season() }) { snapshot in
            if let timeline = SeasonTimeline.build(snapshot, today: today) {
                #if os(macOS)
                ScrollView { season(timeline, snapshot) }
                #else
                season(timeline, snapshot)
                #endif
            } else {
                ContentUnavailableView("No season plan", systemImage: "calendar",
                                       description: Text("A plan drafted with the coach shows here once it exists."))
            }
        }
        .frame(minHeight: 280)
        // Its own read: refused, the season above still shows.
        .task(id: reload) {
            let answer = await reads.phaseGates()
            guard !Task.isCancelled else { return }
            gates = answer.map { .loaded($0.value) } ?? .unavailable
            gatesBanner = answer.flatMap { Freshness.banner(stale: $0.stale, fetchedAt: $0.fetchedAt, timeZone: timeZone) }
        }
    }

    func season(_ timeline: SeasonTimeline, _ snapshot: SeasonSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            SeasonTimelineView(timeline: timeline)
            if let detail = SeasonDetail.build(snapshot, gates: gates, today: today, unit: unit, timeZone: timeZone) {
                SeasonDetailView(detail: detail, gatesBanner: gatesBanner)
            }
        }
        .padding(16)
    }

    var calendarPane: some View {
        let reads = reads
        let from = calendarFrom
        let to = calendarTo
        return ReadView(reload: reload, timeZone: timeZone, load: { await reads.calendar(from: from, to: to) }) { calendar in
            let rows = PlanCalendarModel.rows(calendar, today: today)
            if rows.isEmpty {
                ContentUnavailableView("No planned days", systemImage: "list.bullet.rectangle",
                                       description: Text("Nothing is scheduled from \(Dates.shortDay(from)) to \(Dates.shortDay(to))."))
            } else {
                #if os(macOS)
                Table(rows) {
                    TableColumn("Date") { Text(Dates.shortDay($0.date)) }
                    TableColumn("Day") { Text($0.title) }
                    TableColumn("Exercises") { row in Text(row.exerciseCount.map(String.init) ?? "") }
                    TableColumn("State") { DayStateBadge(state: $0.state) }
                }
                #else
                // A table on a phone shows its first column only.
                CardFrame(title: "Planned days") {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider() }
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.title)
                                NoteText([Dates.shortDay(row.date), row.exerciseCount.map { $0 == 1 ? "1 exercise" : "\($0) exercises" }]
                                    .compactMap { $0 }.joined(separator: " · "))
                            }
                            Spacer()
                            DayStateBadge(state: row.state)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding([.horizontal, .bottom], 16)
                #endif
            }
        }
        .frame(minHeight: 180)
    }
}

/// Filled is done, an outline is not, as on Week.
struct DayStateBadge: View {
    let state: DayState
    var body: some View {
        Text(state.label)
            .font(Words.smallStrong)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(Theme.text)
            .background(state == .done ? Theme.key : Color.clear, in: Capsule())
            .overlay(Capsule().strokeBorder(state == .today ? Theme.text : Theme.controlOutline))
    }
}

struct SeasonTimelineView: View {
    let timeline: SeasonTimeline

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(timeline.objective).font(Words.heading).fixedSize(horizontal: false, vertical: true)
                if !timeline.isConfirmed { TagText("Draft, not confirmed") }
                NoteText("\(Dates.shortDay(timeline.startsOn)) to \(Dates.shortDay(timeline.endsOn))")
            }
            ForEach(timeline.lanes) { LaneView(lane: $0, todayFraction: timeline.todayFraction) }
            if timeline.todayFraction != nil { NoteText("The upright line is today.") }
        }
    }
}

/// A side's phases to scale, numbered, with their names in full underneath: a
/// short phase has no room for its own.
struct LaneView: View {
    let lane: TimelineLane
    let todayFraction: Double?

    var ink: Color { lane.id == "running" ? Theme.info : Theme.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(lane.title).font(Words.noteStrong)
            LaneBar(lane: lane, todayFraction: todayFraction, ink: ink).frame(height: 30).accessibilityHidden(true)
            Text(lane.names).font(Words.note).fixedSize(horizontal: false, vertical: true)
            NoteText(lane.now)
        }
        .accessibilityElement(children: .combine)
    }
}

struct LaneBar: View {
    let lane: TimelineLane
    let todayFraction: Double?
    let ink: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Theme.key)
                ForEach(Array(lane.phases.enumerated()), id: \.element.id) { i, phase in
                    segment(phase, "\(i + 1)")
                        .frame(width: max(2, (phase.endFraction - phase.startFraction) * w - 2), height: geo.size.height)
                        .offset(x: phase.startFraction * w)
                        .help("\(phase.name): \(Dates.shortDay(phase.startsOn)) to \(Dates.shortDay(phase.endsOn))\(phase.focus.map { ". \($0)" } ?? "")")
                }
                if let today = todayFraction {
                    Rectangle().fill(Theme.text).frame(width: 2, height: geo.size.height).offset(x: today * w - 1)
                }
            }
        }
    }

    func segment(_ phase: TimelinePhase, _ number: String) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(ink.opacity(phase.isCurrent ? 1 : 0.3))
            .overlay {
                Text(number).font(Words.smallStrong).lineLimit(1).minimumScaleFactor(0.9)
                    .foregroundStyle(phase.isCurrent ? Theme.onAccent : Theme.text)
            }
    }
}
#endif
