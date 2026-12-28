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
                if page.runs > 0 { MeaningFold(lines: [page.model.hearts] + Fitness.meaning) }
            }
        }
    }

    @ViewBuilder private func cards(_ f: Fitness) -> some View {
        if f.held.isEmpty { CardFrame(title: Fitness.heldTitle) { NoteText(f.heldMissing) } }
        ForEach(f.held) { h in
            CardFrame(title: h.title) {
                HeldPaceCard(held: h, open: openRun)
                if h.kind == .easy, let suggestion = f.suggestion {
                    Divider()
                    CardLink(suggestion, action: openZones).accessibilityIdentifier("zone-suggestion")
                }
            }
        }
        CardFrame(title: Fitness.driftTitle) {
            if let t = f.drift { MonthsChart(trend: t, id: "fitness-drift", open: openRun) } else { NoteText(f.driftMissing) }
        }
        if !f.distances.isEmpty || !f.times.isEmpty { CardFrame(title: Fitness.effortsTitle) { BestEfforts(fitness: f, open: openRun) } }
        if let fact = f.criticalSpeed {
            FactView(fact: fact, prominent: true)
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

/// A sentence, one dot a run, and the runs as a list that opens them.
private struct MonthsChart: View {
    let trend: Fitness.Trend
    let id: String
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(trend.sentence).font(Words.plainStrong).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id)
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
            // Holding better is higher.
            .chartYScale(domain: .automatic(includesZero: true, reversed: true))
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text("\(Int(v.rounded()))%").font(Words.note) }
                    }
                }
            }
            .monthAxis(trend.axis)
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
    @State private var isByTime = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Best efforts by", selection: $isByTime) {
                Text("By distance").tag(false)
                Text("By time").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(minHeight: 44)
            .accessibilityIdentifier("efforts-by")
            ForEach(isByTime ? fitness.times : fitness.distances) { b in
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
            NoteText(Fitness.effortsNote)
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
                    Text(title).font(Words.noteStrong)
                    Text(text).font(Words.note).foregroundStyle(Theme.textDim).monospacedDigit()
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(Words.small).foregroundStyle(Theme.textDim).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the run")
    }
}

extension View {
    func monthAxis(_ axis: MonthAxis) -> some View {
        chartXScale(domain: axis.domain)
            .chartXAxis {
                AxisMarks(values: axis.ticks.map { Double($0.day) }) { value in
                    AxisGridLine()
                    AxisValueLabel(anchor: .topLeading) {
                        if let day = value.as(Double.self), let tick = axis.ticks.first(where: { Double($0.day) == day }) { Text(tick.label).font(Words.note) }
                    }
                }
            }
    }
}
#endif
