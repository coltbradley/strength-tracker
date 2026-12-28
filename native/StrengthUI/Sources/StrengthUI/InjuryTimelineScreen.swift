// Injuries, week by week, over the training load of the same weeks. Read-only;
// what is said and what is left out is decided in InjuryTimeline.swift.

#if canImport(SwiftUI)
import Charts
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct InjuryTimelineScreen: View {
    let reads: any InjuryTimelineReads
    let timeZone: TimeZone
    let today: String
    let reload: Int
    @State private var weeks = 26

    public init(reads: any InjuryTimelineReads, timeZone: TimeZone, today: String, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
    }

    public var body: some View {
        let reads = reads, window = TrendWindow.ending(today, weeks: weeks)
        ReadView(reload: reload * 100 + weeks, timeZone: timeZone, load: { await reads.injuryTimeline(window) }) { data in
            let model = InjuryTimeline.build(data, timeZone: timeZone)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    WindowPicker(weeks: $weeks)
                    if data.episodes.isEmpty {
                        NoteText(InjuryTimeline.empty)
                    } else {
                        timeline(model)
                        ForEach(model.episodes) { episode($0) }
                        if let scale = model.painScale { NoteText(scale).accessibilityIdentifier("injury-pain-scale") }
                    }
                    if !model.flags.isEmpty { flags(model.flags) }
                    if !model.earlier.isEmpty { TextList(label: "Before that", one: "injury", chart: "injuries-earlier", rows: model.earlier) }
                    if !data.episodes.isEmpty { FoldSection("How this is made", line: nil, fold: .list("injuries-meaning")) { VStack(alignment: .leading, spacing: 8) { ForEach(model.meaning, id: \.self) { NoteText($0) } } } }
                }
                .padding(16)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .screenTitle(InjuryTimeline.title)
    }

    private func timeline(_ m: InjuryTimeline) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if m.episodes.isEmpty { NoteText(InjuryTimeline.none) }
            ForEach(m.episodes) { e in
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.title).font(Words.noteStrong)
                    Chart(e.weeks) { w in
                        // How tall says how much it changed; the outline is a week nothing was said in.
                        RectangleMark(xStart: .value("Week", barStart(w.monday)), xEnd: .value("Week", barEnd(w.monday)), yStart: .value("Training", 0), yEnd: .value("Training", Self.height(w.impact)))
                            .foregroundStyle(w.impact == .unsaid ? Theme.controlOutline : Theme.text)
                    }
                    .chartYScale(domain: 0...3)
                    .chartYAxis(.hidden)
                    .chartXScale(domain: Double(m.axis.domain.lowerBound)...Double(m.axis.domain.upperBound))
                    .chartXAxis(.hidden)
                    .frame(height: 26)
                    .chartSpoken(e.spoken)
                    .accessibilityIdentifier("injury-weeks-\(e.id)")
                }
            }
            Text(InjuryTimeline.loadTitle).font(Words.noteStrong)
            Chart(m.bars) { b in
                RectangleMark(xStart: .value("Week", barStart(b.monday)), xEnd: .value("Week", barEnd(b.monday)), yStart: .value("Load", 0), yEnd: .value("Load", b.rated))
                    .foregroundStyle(TrendInk.other)
                if b.estimated > 0 {
                    RectangleMark(xStart: .value("Week", barStart(b.monday)), xEnd: .value("Week", barEnd(b.monday)), yStart: .value("Load", b.rated), yEnd: .value("Load", b.rated + b.estimated))
                        .foregroundStyle(TrendInk.striped)
                }
            }
            .chartYScale(domain: 0...m.loadTop)
            .chartYAxis(.hidden)
            .weekAxis(m.axis)
            .frame(height: 110)
            .chartSpoken(InjuryTimeline.loadTitle)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(m.impacts.reversed()) { i in
                    KeyItem(label: i.label) {
                        Rectangle().fill(i == .unsaid ? Theme.controlOutline : Theme.text).frame(width: 8, height: 3.3 * Self.height(i)).frame(height: 10, alignment: .bottom)
                    }
                }
                if m.hasEstimates { KeyItem(label: LoadTrendModel.Part.estimate.label) { Rectangle().fill(TrendInk.striped) } }
            }
            NoteText(InjuryTimeline.beside)
        }
        .foregroundStyle(Theme.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .screenCard()
    }

    static func height(_ i: InjuryTimeline.Impact) -> Double {
        switch i {
        case .unsaid: 0.3
        case .normal: 1
        case .changed: 2
        case .stopped: 3
        }
    }

    private func episode(_ e: InjuryTimeline.Episode) -> some View {
        CardFrame(title: e.title) {
            Text(e.dates).font(Words.plain)
            if e.rows.isEmpty { NoteText("Nothing was said about it in this time.") } else { TextList(label: "Week by week", one: "week", chart: "injury-weeks", rows: e.rows) }
            if let note = e.note { NoteText(note) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("injury-\(e.id)")
    }

    private func flags(_ all: [InjuryTimeline.Flag]) -> some View {
        CardFrame(title: InjuryTimeline.flagsTitle) {
            ForEach(all) { f in
                VStack(alignment: .leading, spacing: 1) {
                    Text(f.when).font(Words.noteStrong)
                    ForEach(f.answers, id: \.self) { Text($0).font(Words.plain) }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("injury-flags")
    }
}
#endif
