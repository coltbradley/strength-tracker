// Pace at one heart rate over the months (`Fitness.Held`): the sentence first,
// then the band the pace most likely was in, one dot a run, and the months it is
// held against. Threshold is the same card made small.

#if canImport(SwiftUI)
import Charts
import StrengthCore
import StrengthPresentation
import StrengthStyle
import SwiftUI

struct HeldPaceCard: View {
    let held: Fitness.Held
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(held.sentence).font(Words.plainStrong).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(held.kind == .easy ? "fitness-speed" : "fitness-threshold")
            if !held.steps.isEmpty { HeldSteps(steps: held.steps) }
            if held.kind == .easy {
                picture
            } else {
                FoldSection("The months", line: nil, fold: .list("held-threshold")) { picture }
            }
            if let note = held.note { NoteText(note) }
        }
    }

    @ViewBuilder private var picture: some View {
        HeldChart(held: held)
        NoteText(held.key)
        FoldSection("Run by run", line: Folds.span(held.rows, "run"), fold: .list("held-runs-\(held.id)")) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(held.rows) { row in RunLine(title: row.title, text: row.text) { open(held.dots[held.dots.count - 1 - row.monday].id) } }
            }
        }
    }
}

/// "3 months ago  6:01 /km  9 s faster now", a row each.
private struct HeldSteps: View {
    let steps: [Fitness.Held.Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { s in
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(s.when).frame(width: 104, alignment: .leading)
                        Text(s.pace).monospacedDigit().foregroundStyle(Theme.textDim)
                        Spacer(minLength: 8)
                        change(s)
                    }
                    .lineLimit(1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(s.when), \(s.pace)").monospacedDigit()
                        change(s)
                    }
                }
                .font(Words.plain)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if s.id != steps.last?.id { Divider() }
            }
        }
    }

    private func change(_ s: Fitness.Held.Step) -> some View {
        Text(s.change).monospacedDigit().fontWeight(s.isClear ? .semibold : .regular).foregroundStyle(s.isClear ? Theme.text : Theme.textDim)
    }
}

private struct HeldChart: View {
    let held: Fitness.Held

    var body: some View {
        Chart {
            ForEach(held.lines) { line in
                ForEach(line.levels) { l in
                    AreaMark(x: .value("Day", Double(l.day)), yStart: .value("Faster", l.quick), yEnd: .value("Slower", l.slow), series: .value("Stretch", line.id))
                        .foregroundStyle(TrendInk.run.opacity(0.2))
                }
                ForEach(line.levels) { l in
                    LineMark(x: .value("Day", Double(l.day)), y: .value("Pace", l.value), series: .value("Stretch", line.id))
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .foregroundStyle(TrendInk.run)
                }
            }
            ForEach(held.dots) { d in
                PointMark(x: .value("Day", Double(d.day)), y: .value("Run", d.value)).symbolSize(18).foregroundStyle(Theme.textDim.opacity(0.6))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false, reversed: true))
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel { if let v = value.as(Double.self) { Text(DistanceUnit.current.pace(seconds: v)).font(Words.note) } }
            }
        }
        .chartLegend(.hidden)
        .monthAxis(held.axis)
        .frame(height: 180)
        .chartSpoken(held.spoken)
    }
}
#endif
