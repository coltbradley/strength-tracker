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

/// Reads the outlook itself, for a planned run. Takes no room when there is nothing to say.
public struct RunOutlookView: View {
    let reads: (any RunOutlookLine.Reads)?
    let run: PlannedRun
    let today: String
    let reload: String
    /// With the run it is about: never one run's line on the next one opened.
    @State private var found: (run: String, line: String?)?

    /// `reload` changes when something new was read or synced: the run may be done since.
    public init(reads: (any RunOutlookLine.Reads)?, run: PlannedRun, today: String, reload: String) {
        self.reads = reads
        self.run = run
        self.today = today
        self.reload = reload
    }

    public var body: some View {
        // A VStack, so the task has something to hang on before there is a line.
        VStack(alignment: .leading, spacing: 0) {
            if let found, found.run == run.id, let line = found.line {
                Text(line).font(Words.plainStrong).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("run-outlook")
            }
        }
        .task(id: "\(run.id)|\(run.content.plannedOn)|\(today)|\(reload)") {
            guard let reads else { return }
            let line = await RunOutlookLine.read(reads, run: run, today: today)
            if !Task.isCancelled { found = (run.id, line) }
        }
    }
}
#endif
