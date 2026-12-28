// Fitness: speed at the same heart rate, heart rate over long runs, and best
// efforts, over the months chosen. Read-only; the numbers and words are decided
// in StrengthPresentation (Fitness.swift). Each card is a fact of its own.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct FitnessScreen: View {
    let reads: any FitnessReads
    let timeZone: TimeZone
    let today: String
    let reload: Int
    let openRun: (String) -> Void
    let openClimbs: () -> Void
    let openZones: (() -> Void)?
    @AppStorage(FitnessRange.key) private var range = FitnessRange.half
    @State private var progress = FitnessProgress()

    public init(reads: any FitnessReads, timeZone: TimeZone, today: String, reload: Int, openRun: @escaping (String) -> Void, openClimbs: @escaping () -> Void,
                openZones: (() -> Void)? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
        self.openRun = openRun
        self.openClimbs = openClimbs
        self.openZones = openZones
    }

    public var body: some View {
        let reads = reads, range = range, today = today, zone = timeZone, progress = progress
        ReadView(reload: reload * 10 + range.number, timeZone: timeZone,
                 load: { await FitnessLoad.fitness(reads, range: range, today: today, timeZone: zone) { done, all in progress.hear(done, all) } }) { page in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if page.runs == 0 { NoteText(Fitness.empty) } else { cards(page.model) }
                    CardLink(Climbs.title, action: openClimbs).screenCard().accessibilityIdentifier("open-climbs")
                    if let note = page.note(isReading: progress.isReading) { NoteText(note) }
                    MeaningFold(lines: [page.model.hearts] + Fitness.meaning)
                }
                .padding(16)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { FitnessRangeBar(range: $range, progress: progress) }
        .screenTitle(Fitness.title)
    }

    @ViewBuilder private func cards(_ f: Fitness) -> some View {
        CardFrame(title: Fitness.speedTitle) {
            if let t = f.speed { MonthsChart(trend: t, id: "fitness-speed", isPace: true, open: openRun) } else { NoteText(f.speedMissing) }
        }
        CardFrame(title: Fitness.driftTitle) {
            if let t = f.drift { MonthsChart(trend: t, id: "fitness-drift", isPace: false, open: openRun) } else { NoteText(f.driftMissing) }
        }
        if !f.distances.isEmpty || !f.times.isEmpty { CardFrame(title: Fitness.effortsTitle) { BestEfforts(fitness: f, open: openRun) } }
        if let fact = f.criticalSpeed {
            VStack(alignment: .leading, spacing: 10) {
                FactView(fact: fact, prominent: true)
                if let openZones {
                    Divider()
                    CardLink("Your thresholds and zones", action: openZones).accessibilityIdentifier("fitness-zones")
                }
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

/// Always in reach, over the page.
struct FitnessRangeBar: View {
    @Binding var range: FitnessRange
    let progress: FitnessProgress
    @Environment(\.screenColors) private var colors
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if typeSize.isAccessibilitySize { choices.pickerStyle(.menu) } else { choices.pickerStyle(.segmented) }
            }
            .labelsHidden()
            .frame(maxWidth: 560, minHeight: 44)
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            if let text = progress.text { NoteText(text).padding(.horizontal, 16).padding(.bottom, 6) }
            Divider()
        }
        .frame(maxWidth: .infinity)
        .background(colors?.page ?? Theme.paper)
    }

    private var choices: some View {
        Picker("How far back", selection: $range) {
            ForEach(FitnessRange.allCases) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier("fitness-range")
    }
}

struct MeaningFold: View {
    let lines: [String]
    var body: some View {
        FoldSection("How this is worked out", line: nil, fold: .list("fitness-meaning")) {
            VStack(alignment: .leading, spacing: 8) { ForEach(lines, id: \.self) { NoteText($0) } }
        }
    }
}

/// A sentence, one dot a run, and the runs as a list that opens them.
private struct MonthsChart: View {
    let trend: Fitness.Trend
    let id: String
    let isPace: Bool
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
            // Quicker, and holding better, is higher.
            .chartYScale(domain: .automatic(includesZero: !isPace, reversed: true))
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(isPace ? DistanceUnit.current.pace(seconds: v) : "\(Int(v.rounded()))%").font(Words.note) }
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
