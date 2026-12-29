// The one or two lines a run gets at the top of its page. Read beside the page,
// which never waits for them; with no answer nothing is drawn, so their absence
// claims nothing. Today has the first line on the run's own row.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

/// Worded when drawn, so a change of unit shows at once.
struct RunStatusText: View {
    let status: RunStatus

    var body: some View {
        let line = RunStatusLine(status)
        VStack(alignment: .leading, spacing: 4) {
            Text(line.headline).font(Words.strong).foregroundStyle(Theme.text)
            if let support = line.support { Text(support).foregroundStyle(Theme.textDim) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("run-status")
    }
}
#endif
