// The bottom of a chart: AxisLabels decides which labels have room, from the
// width the chart is really drawn at and the size of the text.

#if canImport(SwiftUI)
import Charts
import StrengthPresentation
import StrengthStyle
import SwiftUI

struct ChartAxis: ViewModifier {
    enum Mark { case line, tick, none }

    let domain: ClosedRange<Double>
    let mark: Mark
    let isCentred: Bool
    let font: Font
    let color: Color?
    let grid: Color
    /// From the width of the drawing and of one letter.
    let ticks: (Double, Double) -> [AxisName]
    /// Until it is measured, a narrow phone's.
    @State private var width = 280.0
    @ScaledMetric private var letter: CGFloat

    init(domain: ClosedRange<Double>, mark: Mark = .line, isCentred: Bool = false, isSmall: Bool = false, color: Color? = nil,
         ticks: @escaping (Double, Double) -> [AxisName]) {
        self.domain = domain
        self.mark = mark
        self.isCentred = isCentred
        self.color = color
        grid = isSmall ? Theme.ruleHair : Theme.textDim.opacity(0.3)
        self.ticks = ticks
        font = isSmall ? Words.small : Words.note
        // About six tenths of the size of the text.
        _letter = ScaledMetric(wrappedValue: isSmall ? 7.2 : 8.4, relativeTo: isSmall ? .caption : .subheadline)
    }

    func body(content: Content) -> some View {
        let shown = ticks(width, Double(letter))
        content
            .chartXScale(domain: domain)
            .chartXAxis {
                AxisMarks(values: shown.map(\.at)) { value in
                    if mark == .line { AxisGridLine().foregroundStyle(grid) }
                    if mark == .tick { AxisTick() }
                    AxisValueLabel(anchor: isCentred ? .top : .topLeading) {
                        if let at = value.as(Double.self), let tick = shown.first(where: { $0.at == at }) {
                            Text(tick.label).font(font).foregroundStyle(color ?? Theme.textDim).lineLimit(1).fixedSize()
                        }
                    }
                }
            }
            .chartBackground { proxy in
                Color.clear.allowsHitTesting(false)
                    .onChange(of: Double(proxy.plotSize.width), initial: true) { _, new in if new > 0 { width = new } }
            }
    }
}

extension View {
    /// Labels made beforehand; those without room are left out.
    func chartAxis(_ all: [AxisName], in domain: ClosedRange<Double>, mark: ChartAxis.Mark = .line, isCentred: Bool = false, isSmall: Bool = false,
                   color: Color? = nil) -> some View {
        modifier(ChartAxis(domain: domain, mark: mark, isCentred: isCentred, isSmall: isSmall, color: color) {
            AxisLabels.fit(all, in: domain, width: $0, letter: $1, isCentred: isCentred)
        })
    }

    /// Even steps from nought, the smallest that have room.
    func chartAxis(steps: [Double], in domain: ClosedRange<Double>, mark: ChartAxis.Mark = .line, label: @escaping (Double) -> String) -> some View {
        modifier(ChartAxis(domain: domain, mark: mark, isCentred: true, isSmall: true) { AxisLabels.even(steps, in: domain, width: $0, letter: $1, label: label) })
    }

    /// Time run or skied, in seconds.
    func durationAxis(to end: Double) -> some View {
        chartAxis(steps: [60, 300, 600, 900, 1_800, 3_600, 7_200, 10_800, 21_600, 43_200], in: 0...max(end, 1)) { EnduranceText.duration($0) }
    }

    /// Months along the bottom, on the athlete's calendar.
    func weekAxis(_ axis: WeekAxis) -> some View {
        chartAxis(axis.ticks.map { AxisName(at: Double($0.day), label: $0.label) }, in: Double(axis.domain.lowerBound)...Double(axis.domain.upperBound))
    }

    func monthAxis(_ axis: MonthAxis) -> some View {
        chartAxis(axis.ticks.map { AxisName(at: Double($0.day), label: $0.label) }, in: axis.domain)
    }

    /// Room above for the upper half of the top label of the side, so it never touches the sentence over the chart.
    func sideLabelRoom() -> some View { modifier(SideLabelRoom()) }
}

private struct SideLabelRoom: ViewModifier {
    @ScaledMetric(relativeTo: .subheadline) private var room: CGFloat = 10
    func body(content: Content) -> some View { content.padding(.top, room) }
}

extension Text {
    /// A number stays beside its unit; VoiceOver and tests get the text as it is.
    init(kept text: String) { self = Text(verbatim: text.unbroken).accessibilityLabel(Text(verbatim: text)) }
}
#endif
