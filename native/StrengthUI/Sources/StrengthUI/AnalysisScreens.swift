// The Mac's analysis screens: training history, lift trends, and the season
// with the planned days around today. Read-only. Every number shown comes
// from a StrengthPresentation model; loads print through StrengthCore.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthReads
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
                Text(row.title).font(.headline)
                Text(Dates.shortDay(row.localDate)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if row.isOpen {
                Text("In progress").foregroundStyle(.orange)
            } else if let minutes = row.durationMinutes {
                Text("\(minutes) min").foregroundStyle(.secondary)
            }
            Text("\(row.workingSets) working · \(row.totalSets) sets")
                .monospacedDigit()
                .frame(minWidth: 140, alignment: .trailing)
            if let rpe = row.sessionRpe {
                Text("RPE \(rpe.formatted(.number.precision(.fractionLength(0...1))))")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: Lift trends

public struct TrendsScreen: View {
    let reads: any AnalysisReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let weeks: Int
    let reload: Int

    /// `weeks`: how far back the window reaches.
    public init(reads: any AnalysisReads, timeZone: TimeZone, unit: LoadUnit, weeks: Int, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.weeks = weeks
        self.reload = reload
    }

    public var body: some View {
        let reads = reads
        let weeks = weeks
        ReadView(reload: reload, timeZone: timeZone, load: { await reads.liftTrends(weeks: weeks) }) { data in
            let trends = LiftTrends.build(data, timeZone: timeZone)
            if trends.isEmpty {
                ContentUnavailableView("No working sets in this window", systemImage: "chart.xyaxis.line",
                                       description: Text("Estimated 1RM needs working sets of 1 to 8 reps."))
            } else {
                ScrollView {
                    LazyVGrid(columns: cardColumns(minimum: 380), spacing: 16) {
                        ForEach(trends) { LiftTrendCard(trend: $0, unit: unit) }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("Lift trends")
    }
}

struct LiftTrendCard: View {
    @Environment(\.screenColors) private var colors
    let trend: LiftTrend
    let unit: LoadUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(trend.name).font(.headline).lineLimit(1)
                Spacer()
                if let latest = trend.latestText(unit) {
                    Text(latest).font(.title3.monospacedDigit())
                }
            }
            HStack {
                if let change = trend.changeText(unit) { Text(change) }
                Spacer()
                if let best = trend.bestText(unit) { Text("Best \(best)") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Chart(trend.points) { p in
                LineMark(x: .value("Date", p.date), y: .value("e1RM (\(unit.rawValue))", LiftTrend.plotValue(p, unit)))
                PointMark(x: .value("Date", p.date), y: .value("e1RM (\(unit.rawValue))", LiftTrend.plotValue(p, unit)))
                    .symbolSize(18)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel("e1RM, \(unit.rawValue)")
            .frame(height: 160)
        }
        .padding(12)
        .background(colors.map { AnyShapeStyle($0.card) } ?? AnyShapeStyle(.background.secondary), in: RoundedRectangle(cornerRadius: 10))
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

struct DayStateBadge: View {
    let state: DayState
    var body: some View {
        Text(state.label)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.18), in: Capsule())
            // The system's colours on their own tint are too faint to read.
            .foregroundStyle(.primary)
    }

    var tint: Color {
        switch state {
        case .done: .green
        case .today: .blue
        case .upcoming: .secondary
        case .draft: .purple
        case .skipped, .notDone: .orange
        }
    }
}

struct SeasonTimelineView: View {
    let timeline: SeasonTimeline

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(timeline.objective).font(.title3.weight(.semibold))
                if !timeline.isConfirmed {
                    Text("Draft, not confirmed").font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                Text("\(Dates.shortDay(timeline.startsOn)) to \(Dates.shortDay(timeline.endsOn))")
                    .foregroundStyle(.secondary)
            }
            ForEach(timeline.lanes) { lane in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(lane.title).font(.subheadline.weight(.semibold))
                        if let current = lane.current {
                            Text("Now: \(current.phaseName)\(current.daysInPhase.map { ", day \($0)" } ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("No confirmed phase").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    LaneBar(lane: lane, todayFraction: timeline.todayFraction)
                        .frame(height: 34)
                }
            }
        }
    }
}

struct LaneBar: View {
    let lane: TimelineLane
    let todayFraction: Double?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                ForEach(lane.phases) { phase in
                    RoundedRectangle(cornerRadius: 6)
                        .fill(phase.isCurrent ? Color.accentColor.opacity(0.55) : Color.accentColor.opacity(0.22))
                        .overlay(alignment: .leading) {
                            Text(phase.name).font(.caption).lineLimit(1).padding(.horizontal, 6)
                        }
                        .frame(width: max(2, (phase.endFraction - phase.startFraction) * w - 2), height: geo.size.height)
                        .offset(x: phase.startFraction * w)
                        .help("\(phase.name): \(Dates.shortDay(phase.startsOn)) to \(Dates.shortDay(phase.endsOn))\(phase.focus.map { ". \($0)" } ?? "")")
                }
                if let today = todayFraction {
                    Rectangle().fill(.red).frame(width: 2, height: geo.size.height).offset(x: today * w - 1)
                        .accessibilityLabel("Today")
                }
            }
        }
    }
}
#endif
