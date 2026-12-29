// Climbs: those gone up more than once, each with the best and the latest
// time, and one of them time by time. Found on this device from the account's
// own routes (Climbs.swift), which go nowhere.

#if canImport(SwiftUI)
import Charts
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct ClimbsScreen: View {
    let reads: any FitnessReads
    let timeZone: TimeZone
    let today: String
    let reload: Int
    let openRun: (String) -> Void
    @AppStorage(LookBack.climbs.key) private var range = LookBack.climbs.start
    @State private var progress = FitnessProgress()
    /// The one that is open. The others stay in place, so going back finds the list as it was.
    @State private var opened: String?

    private static let shown = 8

    public init(reads: any FitnessReads, timeZone: TimeZone, today: String, reload: Int, openRun: @escaping (String) -> Void) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
        self.openRun = openRun
    }

    public var body: some View {
        let reads = reads, range = range, today = today, zone = timeZone, progress = progress
        ReadView(reload: range.key(reload), timeZone: timeZone,
                 load: { await FitnessLoad.climbs(reads, range: range, today: today, timeZone: zone) { done, all in progress.hear(done, all) } }) { page in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if page.model.climbs.isEmpty { NoteText(Climbs.empty) }
                    ForEach(page.model.climbs.prefix(Self.shown)) { row($0) }
                    if page.model.climbs.count > Self.shown {
                        FoldSection("More climbs", line: "\(page.model.climbs.count - Self.shown)", fold: .list("climbs")) {
                            VStack(alignment: .leading, spacing: 16) { ForEach(page.model.climbs.dropFirst(Self.shown)) { row($0) } }
                        }
                    }
                    NoteText([page.model.note, page.note(isReading: progress.isReading)].compactMap { $0 }.joined(separator: " "))
                    MeaningFold(lines: Climbs.meaning)
                }
                .padding(16)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { LookBackBar(page: LookBack.climbs, range: $range, progress: progress) }
        .screenTitle(Climbs.title)
    }

    private func row(_ c: Climbs.Climb) -> some View {
        let isOpen = opened == c.id
        return VStack(alignment: .leading, spacing: 10) {
            Button { opened = isOpen ? nil : c.id } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(c.title).font(Words.heading).monospacedDigit()
                        Spacer(minLength: 8)
                        Image(systemName: isOpen ? "chevron.up" : "chevron.down").foregroundStyle(Theme.textDim).accessibilityHidden(true)
                    }
                    Text("\(c.about) · \(c.count)").font(Words.note).foregroundStyle(Theme.textDim)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 24) { times(c) }
                        VStack(alignment: .leading, spacing: 8) { times(c) }
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(c.spoken)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("climb-\(c.id)")
            if isOpen { attempts(c) }
        }
        .foregroundStyle(Theme.text)
        .screenCard()
    }

    @ViewBuilder private func times(_ c: Climbs.Climb) -> some View {
        time(c.best.id == c.latest.id ? "Best, and your latest" : "Best", c.best)
        if c.best.id != c.latest.id { time("Latest", c.latest) }
    }

    private func time(_ name: String, _ p: Climbs.Pass) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(Words.small).foregroundStyle(Theme.textDim)
            Text(p.time).font(Words.strong).monospacedDigit()
            Text("\(p.rate) up").font(Words.note).monospacedDigit()
            Text(p.when.components(separatedBy: " · ")[0]).font(Words.note).foregroundStyle(Theme.textDim)
        }
        .fixedSize()
    }

    private func passes(_ all: ArraySlice<Climbs.Pass>) -> some View {
        ForEach(all) { p in
            RunLine(title: p.when, text: "\(p.time) · \(p.rate) up · \(p.against ?? "your best")") { openRun(p.activityId) }
                .accessibilityIdentifier("climb-pass-\(p.id)")
        }
    }

    @ViewBuilder private func attempts(_ c: Climbs.Climb) -> some View {
        Divider()
        if c.passes.count > 2 {
            Chart(c.passes) { p in
                PointMark(x: .value("Day", Double(p.day)), y: .value("Minutes", p.seconds / 60))
                    .symbol(p.isBest ? BasicChartSymbolShape.diamond : .circle)
                    .symbolSize(p.isBest ? 90 : 32)
                    .foregroundStyle(p.isBest ? Theme.text : TrendInk.run)
            }
            .chartYScale(domain: .automatic(includesZero: false, reversed: true))
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel { if let v = value.as(Double.self) { Text(EnduranceText.duration(v * 60)).font(Words.note) } }
                }
            }
            .monthAxis(c.axis)
            .sideLabelRoom()
            .frame(height: 130)
            .chartSpoken(c.spoken)
            NoteText("Each dot is one time up; the diamond is your best. Higher is quicker.")
        }
        VStack(alignment: .leading, spacing: 0) {
            let first = c.passes.count > 7 ? 5 : c.passes.count
            passes(c.passes.prefix(first))
            if c.passes.count > first {
                FoldSection("Earlier times", line: "\(c.passes.count - first)", fold: .list("climb-passes")) {
                    VStack(alignment: .leading, spacing: 0) { passes(c.passes.dropFirst(first)) }
                }
            }
        }
        NoteText("Open a run to set the whole of it beside others on the same ground, on the map.")
    }
}
#endif
