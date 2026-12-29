// "Running": are you getting fitter, how much, and how hard, in that order, over
// one range. Read-only; the numbers and words are decided in StrengthPresentation
// (Fitness.swift, LegsTrend.swift, RunIntensityTrend.swift). Each part reads for
// itself, so the weeks do not wait for the runs to be read.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct RunningScreen: View {
    let reads: any TrainingTrendsReads & FitnessReads
    let timeZone: TimeZone
    let today: String
    let reload: Int
    let openRun: (String) -> Void
    let openClimbs: () -> Void
    let openZones: () -> Void
    @AppStorage(LookBack.running.key) private var range = LookBack.running.start
    @State private var progress = FitnessProgress()

    /// `today` is the athlete's local date.
    public init(reads: any TrainingTrendsReads & FitnessReads, timeZone: TimeZone, today: String, reload: Int, openRun: @escaping (String) -> Void,
                openClimbs: @escaping () -> Void, openZones: @escaping () -> Void) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
        self.openRun = openRun
        self.openClimbs = openClimbs
        self.openZones = openZones
    }

    public var body: some View {
        // The range is part of every key, so changing it reads each part again.
        let reads = reads, window = range.window(today), key = range.key(reload)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(Fitness.title).font(Words.title).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                fitness
                CardFrame(title: "How far and how hilly") {
                    BlockRead(reload: key, timeZone: timeZone, holds: 480, load: { await reads.legsTrend(window) }) { LegsCard(model: LegsTrendModel.build($0)) }
                }
                CardFrame(title: "How hard the runs were") {
                    BlockRead(reload: key, timeZone: timeZone, holds: 240, load: { await reads.runIntensity(window) }) { data in
                        IntensityCard(data: data, timeZone: timeZone)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    CardLink("Your zones", action: openZones).accessibilityIdentifier("open-zones")
                    Divider()
                    CardLink(Climbs.title, action: openClimbs).accessibilityIdentifier("open-climbs")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .screenCard()
            }
            .padding(16)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) { LookBackBar(page: LookBack.running, range: $range, progress: progress) }
        .screenTitle("Running")
    }

    private var fitness: some View {
        let reads = reads, range = range, today = today, zone = timeZone, progress = progress
        return BlockRead(reload: range.key(reload), timeZone: timeZone, holds: 320,
                         load: { await FitnessLoad.fitness(reads, range: range, today: today, timeZone: zone) { done, all in progress.hear(done, all) } }) { page in
            VStack(alignment: .leading, spacing: 16) {
                if page.runs == 0 { NoteText(Fitness.empty) } else { cards(page.model) }
                if let note = page.note(isReading: progress.isReading) { NoteText(note) }
                if page.runs > 0 { MeaningFold(lines: [page.model.hearts] + Fitness.meaning + (page.model.power == nil ? [] : PowerTrend.meaning)) }
            }
        }
    }

    /// A change to the zones that waits; it is answered on the zones page.
    @ViewBuilder private func suggestion(_ f: Fitness) -> some View {
        if let suggestion = f.suggestion {
            Divider()
            CardLink(suggestion, action: openZones).accessibilityIdentifier("zone-suggestion")
        }
    }

    @ViewBuilder private func cards(_ f: Fitness) -> some View {
        if f.held.isEmpty {
            CardFrame(title: Fitness.heldTitle) {
                NoteText(f.heldMissing)
                suggestion(f)
            }
            if let watts = f.power?.trend { CardFrame(title: Fitness.wattsTitle) { MonthsChart(trend: watts, id: "fitness-power", unit: .watts, act: f.power?.act, open: openRun) } }
        }
        ForEach(f.held) { h in
            let watts = h.kind == .easy ? f.power?.trend : nil
            CardFrame(title: watts == nil ? h.title : h.isAtEdge ? Fitness.edgeTitle : Fitness.heartTitle) {
                SameHeart(held: h, watts: watts, act: f.power?.act, open: openRun)
                if h.kind == .easy { suggestion(f) }
            }
        }
        if let watch = f.watch { WatchVO2MaxCard(model: watch) }
        CardFrame(title: Fitness.driftTitle) {
            if let t = f.drift { MonthsChart(trend: t, id: "fitness-drift", unit: .share, open: openRun) } else { NoteText(f.driftMissing) }
        }
        if !f.distances.isEmpty || !f.times.isEmpty || f.power?.bests.isEmpty == false { CardFrame(title: Fitness.effortsTitle) { BestEfforts(fitness: f, open: openRun) } }
        if !f.criticals.isEmpty || f.power?.criticalAct != nil {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(f.criticals) { FactView(fact: $0, prominent: true) }
                if let act = f.power?.criticalAct { NoteText(act) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .screenCard()
        }
    }
}

/// How far the reading is, heard from other threads.
@MainActor @Observable final class FitnessProgress {
    private(set) var text: String?
    var isReading: Bool { text != nil }

    nonisolated func hear(_ done: Int, _ all: Int) {
        Task { @MainActor in self.text = done < all ? FitnessLoad.progress(done, all) : nil }
    }
}

/// One name for it on every page.
struct MeaningFold: View {
    static let title = "How this is worked out"
    let lines: [String]
    var body: some View {
        FoldSection(Self.title, line: nil, fold: .list("fitness-meaning")) {
            VStack(alignment: .leading, spacing: 8) { ForEach(lines, id: \.self) { NoteText($0) } }
        }
    }
}

/// Pace on the level and power on the hills are two answers to one question, so one card holds both.
private struct SameHeart: View {
    let held: Fitness.Held
    let watts: Fitness.Trend?
    let act: String?
    let open: (String) -> Void
    @State private var isPower = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if watts != nil {
                Picker("Shown as", selection: $isPower) {
                    Text("Pace, on the level").tag(false)
                    Text(PowerTrend.choice).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(minHeight: 44)
                .accessibilityIdentifier("same-heart-by")
            }
            if watts == nil || !isPower {
                HeldPaceCard(held: held, open: open)
            } else if let watts {
                MonthsChart(trend: watts, id: "fitness-power", unit: .watts, act: act, open: open)
            }
        }
    }
}

/// A sentence, one dot a run, and the runs as a list that opens them.
private struct MonthsChart: View {
    let trend: Fitness.Trend
    let id: String
    enum Unit {
        case share, watts
        func text(_ v: Double) -> String {
            switch self {
            case .share: "\(Int(v.rounded()))%"
            case .watts: "\(Int(v.rounded())) W"
            }
        }
    }
    let unit: Unit
    /// What to do with it, under what it says.
    var act: String?
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(trend.sentence).font(Words.plainStrong).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id)
            if let act { Text(act).font(Words.plain).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("\(id)-act") }
            Chart {
                ForEach(trend.dots) { d in
                    PointMark(x: .value("Day", Double(d.day)), y: .value("Run", d.value)).symbolSize(32).foregroundStyle(TrendInk.run.opacity(trend.levels.isEmpty ? 1 : 0.55))
                }
                ForEach(trend.levels) { l in
                    RuleMark(xStart: .value("From", Double(l.from)), xEnd: .value("To", Double(l.to)), y: .value("Mean", l.value))
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(Theme.text)
                }
            }
            // Holding better and more watts are higher.
            .chartYScale(domain: .automatic(includesZero: unit == .share, reversed: unit == .share))
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(unit.text(v)).font(Words.note) }
                    }
                }
            }
            .monthAxis(trend.axis)
            .sideLabelRoom()
            .frame(height: 170)
            .chartSpoken(trend.spoken)
            NoteText(trend.key + (trend.levels.isEmpty ? "" : " The lines are the averages of the first and the last third of this time."))
            FoldSection("Run by run", line: Folds.span(trend.rows, "run"), fold: .list(id)) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(trend.rows) { row in
                        RunLine(title: row.title, text: row.text) { open(trend.dots[trend.dots.count - 1 - row.monday].id) }
                    }
                }
            }
        }
    }
}

private struct BestEfforts: View {
    let fitness: Fitness
    let open: (String) -> Void
    enum By: String { case distance, time, power }
    @State private var by = By.distance
    private var isPower: Bool { by == .power }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Best efforts by", selection: $by) {
                Text("By distance").tag(By.distance)
                Text("By time").tag(By.time)
                if fitness.power?.bests.isEmpty == false { Text("By power").tag(By.power) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(minHeight: 44)
            .accessibilityIdentifier("efforts-by")
            ForEach(isPower ? fitness.power?.bests ?? [] : by == .time ? fitness.times : fitness.distances) { b in
                Button { open(b.activityId) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(b.id).font(Words.plain)
                            Spacer(minLength: 8)
                            Text(b.value).font(Words.strong).monospacedDigit()
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack { Text(b.when); Spacer(minLength: 8); Text(b.pace).monospacedDigit() }
                            VStack(alignment: .leading) { Text(b.when); Text(b.pace).monospacedDigit() }
                        }
                        .font(Words.note)
                        .foregroundStyle(Theme.textDim)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens the run")
                .accessibilityIdentifier("effort-\(b.id)")
                Divider()
            }
            NoteText(isPower ? PowerTrend.bestsNote : Fitness.effortsNote)
        }
    }
}

/// A run in a list, and the way to its page.
struct RunLine: View {
    let title: String
    let text: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(kept: title).font(Words.noteStrong)
                    Text(kept: text).font(Words.note).foregroundStyle(Theme.textDim).monospacedDigit()
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(Words.small).foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            // Two lines of text fill the 44 points: without this, one row runs into the next.
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the run")
    }
}

#endif
