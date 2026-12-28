// The one or two lines a run gets, at the top of its page and, when they are a
// finding, on Today. Read beside the page, which never waits for them; with no
// answer nothing is drawn, so their absence claims nothing.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

/// The lines themselves, worded when drawn, so a change of unit shows at once.
struct RunStatusText: View {
    let status: RunStatus
    /// Set on Today, which says which day's run it is.
    var today: String?

    var body: some View {
        if let line = RunStatusLine(status, today: today) {
            VStack(alignment: .leading, spacing: 4) {
                if let when = line.when { Text(when).foregroundStyle(Theme.textDim) }
                Text(line.headline).font(Words.strong).foregroundStyle(Theme.text)
                if let support = line.support { Text(support).foregroundStyle(Theme.textDim) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("run-status")
        }
    }
}

/// Today: what the latest run found, until the day after it. `reload` changes with the newest activity.
public struct RunStatusView: View {
    let reads: any EnduranceReads
    let today: String
    let reload: String?
    /// The space Today leaves above it, taken back while there is nothing to say.
    let above: CGFloat
    @State private var status: RunStatus?

    public init(reads: any EnduranceReads, today: String, reload: String?, above: CGFloat = 0) {
        self.reads = reads
        self.today = today
        self.reload = reload
        self.above = above
    }

    private var isShown: Bool {
        status.map { RunStatusLine.isForToday($0) && RunStatusLine($0, today: today) != nil } ?? false
    }

    public var body: some View {
        // A place on the page, so the reading starts before there is a line.
        VStack(spacing: 0) {
            if let status, isShown { RunStatusText(status: status, today: today) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, isShown ? 0 : -above)
        .task(id: "\(today)|\(reload ?? "")") {
            let answer = await reads.runStatus(id: nil)
            guard !Task.isCancelled else { return }
            status = answer?.value
        }
    }
}
#endif
