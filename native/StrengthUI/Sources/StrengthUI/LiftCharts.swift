// A lift's two charts, on its page on every device.

#if canImport(SwiftUI)
import Charts
import StrengthPresentation
import StrengthStyle
import SwiftUI

/// A dot a session, the best one named, the goal as a dashed line.
public struct LiftChartView: View {
    let chart: LiftChart
    let height: CGFloat
    @State private var day: Double?

    public init(chart: LiftChart, height: CGFloat = 190) {
        self.chart = chart
        self.height = height
    }

    var picked: LiftChart.Point? { day.flatMap { chart.nearest($0) } }

    public var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text(chart.title).font(Words.strong).foregroundStyle(Theme.text)
            Text(picked?.words ?? chart.caption).font(Words.note).foregroundStyle(Theme.textDim)
            Chart {
                goalMark
                dots
                if let picked {
                    RuleMark(x: .value("Day", x(picked))).foregroundStyle(Theme.textDim).lineStyle(StrokeStyle(lineWidth: 1))
                    // Which dot the words are about.
                    PointMark(x: .value("Day", x(picked)), y: .value(chart.title, picked.value)).symbolSize(110).foregroundStyle(Theme.text)
                }
            }
            .chartXScale(domain: Double(chart.days.lowerBound)...Double(chart.days.upperBound))
            .chartYScale(domain: chart.values)
            .chartXAxis { months }
            .chartYAxis { loads }
            .chartXSelection(value: $day)
            .frame(height: height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(chart.spoken)
            .accessibilityIdentifier("lift-chart")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func x(_ p: LiftChart.Point) -> Double { Double(p.day) + 0.5 }

    @ChartContentBuilder var goalMark: some ChartContent {
        if let goal = chart.goal {
            RuleMark(y: .value("Goal", goal))
                .foregroundStyle(Theme.text)
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .annotation(position: .top, alignment: .leading, spacing: 2) {
                    Text(chart.goalLabel ?? "Goal").font(Words.smallStrong).foregroundStyle(Theme.text)
                }
        }
    }

    @ChartContentBuilder var dots: some ChartContent {
        ForEach(chart.points) { p in
            PointMark(x: .value("Day", x(p)), y: .value(chart.title, p.value))
                .symbolSize(p.isBest ? 90 : 36)
                .foregroundStyle(Theme.accent)
        }
        ForEach(chart.points.filter(\.isBest)) { p in
            PointMark(x: .value("Day", x(p)), y: .value(chart.title, p.value))
                .symbolSize(0)
                .annotation(position: .bottom, spacing: 4) {
                    Text("Best").font(Words.smallStrong).foregroundStyle(Theme.text)
                }
        }
    }

    @AxisContentBuilder var months: some AxisContent {
        AxisMarks(values: chart.ticks.map { Double($0.day) }) { value in
            AxisGridLine().foregroundStyle(Theme.ruleHair)
            AxisValueLabel(anchor: .topLeading) {
                if let day = value.as(Double.self), let tick = chart.ticks.first(where: { Double($0.day) == day }) {
                    Text(tick.label).font(Words.small).foregroundStyle(Theme.textDim)
                }
            }
        }
    }

    @AxisContentBuilder var loads: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
            AxisGridLine().foregroundStyle(Theme.ruleHair)
            AxisValueLabel().font(Words.small).foregroundStyle(Theme.textDim)
        }
    }
}

/// Working sets a week, this week last, with the count over each bar.
public struct SetWeeksView: View {
    let weeks: LiftPage.Weeks
    public init(weeks: LiftPage.Weeks) { self.weeks = weeks }

    var top: Double { Double(weeks.bars.map(\.sets).max() ?? 1) }

    public var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Working sets a week").font(Words.strong).foregroundStyle(Theme.text)
            Text("\(weeks.headline) · last \(weeks.bars.count) weeks").font(Words.note).foregroundStyle(Theme.textDim)
            Chart(weeks.bars) { w in
                RectangleMark(xStart: .value("From", Double(w.id) + 0.8), xEnd: .value("To", Double(w.id) + 6.2),
                              yStart: .value("Sets", 0.0), yEnd: .value("Sets", Double(w.sets)))
                    .foregroundStyle(Theme.accent)
                    .annotation(position: .top, spacing: 2) {
                        Text(w.sets == 0 ? "" : "\(w.sets)").font(Words.small).foregroundStyle(Theme.textDim)
                    }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            // Days are counted from 1970, and a scale left to itself starts at nought.
            .chartXScale(domain: Double(weeks.bars.first?.id ?? 0)...Double((weeks.bars.last?.id ?? 0) + 7))
            .chartYScale(domain: 0...(top * 1.35))
            .frame(height: 84)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(weeks.spoken)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
