// The card for VO2 max, the watch's and ours, on the Running page. Read-only; words and
// numbers are decided in StrengthPresentation (WatchVO2Max.swift).

#if canImport(SwiftUI)
import Charts
import StrengthPresentation
import StrengthStyle
import SwiftUI

struct WatchVO2MaxCard: View {
    let model: WatchVO2Max

    var body: some View {
        CardFrame(title: WatchVO2Max.title) {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.sentence).font(Words.plainStrong).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("fitness-vo2max")
                if let beside = model.beside { Text(beside).font(Words.plain).fixedSize(horizontal: false, vertical: true) }
                if let next = model.next { Text(next).font(Words.plain).fixedSize(horizontal: false, vertical: true) }
                // Without a line there is nothing to see in a few dots.
                if !model.line.isEmpty || !model.own.isEmpty {
                    chart
                    NoteText(model.key)
                }
                NoteText(model.ours)
                if let last = model.last { NoteText(last) }
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(model.line) { p in
                AreaMark(x: .value("Day", Double(p.day)), yStart: .value("Low", p.low), yEnd: .value("High", p.high))
                    .foregroundStyle(TrendInk.run.opacity(0.16))
            }
            ForEach(model.dots) { d in
                PointMark(x: .value("Day", Double(d.day)), y: .value("Reading", d.value)).symbolSize(12).foregroundStyle(TrendInk.run.opacity(0.55))
            }
            ForEach(model.line) { p in
                LineMark(x: .value("Day", Double(p.day)), y: .value("Average", p.mean), series: .value("Whose", "watch"))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(TrendInk.run)
            }
            ForEach(Array(model.own.enumerated()), id: \.offset) { i, line in
                ForEach(line) { p in
                    LineMark(x: .value("Day", Double(p.day)), y: .value("Average", p.mean), series: .value("Whose", "ours \(i)"))
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [6, 5]))
                        .foregroundStyle(Theme.text)
                }
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel { if let v = value.as(Double.self) { Text("\(Int(v.rounded()))").font(Words.note) } }
            }
        }
        .monthAxis(model.axis)
        .frame(height: 150)
        .chartSpoken(model.spoken)
    }
}
#endif
