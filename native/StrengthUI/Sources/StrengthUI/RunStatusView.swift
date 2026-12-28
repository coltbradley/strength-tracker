// The one or two lines a run gets, at the top of its page and on Today. It is
// read on its own: the page never waits for it, and with no answer nothing is
// drawn, so its absence claims nothing.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct RunStatusView: View {
    let reads: any EnduranceReads
    let id: String?
    let today: String?
    let reload: String?
    /// Worded when drawn, so a change of unit shows at once.
    @State private var status: RunStatus?

    /// One run's page.
    public init(reads: any EnduranceReads, id: String) {
        self.reads = reads
        self.id = id
        today = nil
        reload = nil
    }

    /// Today: the latest run, until the day after it. `reload` changes with the newest activity.
    public init(reads: any EnduranceReads, today: String, reload: String?) {
        self.reads = reads
        id = nil
        self.today = today
        self.reload = reload
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let line = status.flatMap({ RunStatusLine($0, today: today) }) {
                if let when = line.when { Text(when).foregroundStyle(Theme.textDim) }
                Text(line.headline).font(Words.strong).foregroundStyle(Theme.text)
                if let support = line.support { Text(support).foregroundStyle(Theme.textDim) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("run-status")
        .task(id: "\(id ?? "")|\(today ?? "")|\(reload ?? "")") {
            let answer = await reads.runStatus(id: id)
            guard !Task.isCancelled else { return }
            status = answer?.value
        }
    }
}
#endif
