// The analysis screens: every lift's trend, and the season
// with the planned days around today. Read-only. Every number shown comes
// from a StrengthPresentation model; loads print through StrengthCore.

#if canImport(SwiftUI)
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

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
        let reads = reads, weeks = weeks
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
                OneWeightCard(reads: reads, timeZone: timeZone, unit: unit, today: today, reload: reload, openLift: openLift)
            }
            .padding(16)
        }
        .screenTitle("All lifts")
    }
}

/// Holds, one-side reps and hops, at the end of a page of every lift. Without any it is not there.
public struct OneWeightCard: View {
    let reads: any TrainingTrendsReads
    let timeZone: TimeZone
    let unit: LoadUnit
    let today: String
    let reload: Int
    let openLift: ((String, String) -> Void)?

    /// `openLift` gets an exercise's id and name.
    public init(reads: any TrainingTrendsReads, timeZone: TimeZone, unit: LoadUnit, today: String, reload: Int, openLift: ((String, String) -> Void)? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.reload = reload
        self.openLift = openLift
    }

    public var body: some View {
        // The main lifts' own read, so it is asked for once.
        let reads = reads, window = MainLifts.window(today)
        BlockRead(reload: reload, timeZone: timeZone, holds: 44, load: { await reads.strengthPanel(window) }) { data in
            let rows = OneWeight.rows(data, unit: unit)
            if !rows.isEmpty {
                CardFrame(title: OneWeight.title) {
                    NoteText(OneWeight.about)
                    LiftRows(rows: rows, openLift: openLift)
                }
            }
        }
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
    let openBlock: ((BlockRow) -> Void)?

    @State private var gates = GateCheck.loading
    @State private var gatesBanner: String?

    /// `today` and the calendar range are local dates (YYYY-MM-DD) in the
    /// user's zone. `openBlock` gets a phase that has started, for its report.
    public init(reads: any AnalysisReads, timeZone: TimeZone, unit: LoadUnit, today: String, calendarFrom: String, calendarTo: String, reload: Int,
                openBlock: ((BlockRow) -> Void)? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.unit = unit
        self.today = today
        self.calendarFrom = calendarFrom
        self.calendarTo = calendarTo
        self.reload = reload
        self.openBlock = openBlock
    }

    public var body: some View {
        ScrollView {
            #if os(macOS)
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    onTrack
                    seasonPane
                }
                .frame(maxWidth: .infinity)
                VStack(spacing: 0) {
                    races
                    calendarPane
                }
                .frame(width: 340).padding(.top, 16)
            }
            .frame(maxWidth: 1240)
            #else
            VStack(spacing: 0) {
                onTrack
                races
                seasonPane
                calendarPane
            }
            #endif
        }
        .screenTitle("Season")
    }

    private var races: some View {
        RacesCard(reads: reads, timeZone: timeZone, today: today, reload: reload).racePages(reads, timeZone, today: today)
    }

    private var onTrack: some View {
        OnTrackCard(reads: reads, timeZone: timeZone, today: today, reload: reload).padding([.horizontal, .top], 16)
    }

    var seasonPane: some View {
        let reads = reads
        return ReadView(reload: reload, timeZone: timeZone, load: { await reads.season() }) { snapshot in
            if let timeline = SeasonTimeline.build(snapshot, today: today) {
                season(timeline, snapshot)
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
                SeasonDetailView(detail: detail, gatesBanner: gatesBanner, openBlock: openBlock)
            }
        }
        .foregroundStyle(Theme.text)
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
