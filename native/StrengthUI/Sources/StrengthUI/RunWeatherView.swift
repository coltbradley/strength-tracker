// The weather, where it mattered: one line on a run, opened for its figures, and
// one line before a run that the forecast changes. Decided and worded in
// StrengthPresentation (RunWeatherLine.swift); with nothing to say nothing is drawn.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

struct RunWeatherView: View {
    let line: RunWeatherLine

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                FactGrid(facts: line.facts)
                Text(line.basis).font(Words.plain).foregroundStyle(Theme.textDim)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
        } label: {
            Text(line.text).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .tint(Theme.textDim)
        .accessibilityIdentifier("run-weather")
    }
}

/// Reads the outlook itself, for a run planned on `day`. Takes no room when there is nothing to say.
public struct RunOutlookView: View {
    let reads: (any ConditionsReads)?
    let day: String
    let today: String
    @State private var outlook: [RunOutlook] = []

    public init(reads: (any ConditionsReads)?, day: String, today: String) {
        self.reads = reads
        self.day = day
        self.today = today
    }

    public var body: some View {
        // A VStack, so the task has something to hang on before there is a line.
        VStack(alignment: .leading, spacing: 0) {
            if let text = RunOutlookLine.text(outlook, day: day, today: today) {
                Text(text).font(Words.plainStrong).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("run-outlook")
            }
        }
        .task(id: day + today) {
            // Only of today and tomorrow is anything ever said.
            guard let reads, let a = Dates.dayNumber(day), let b = Dates.dayNumber(today), (0...1).contains(a - b) else { return }
            let found = await reads.runOutlook()?.value ?? []
            if !Task.isCancelled { outlook = found }
        }
    }
}
#endif
