// Running zones: proposed updates first, then the confirmed thresholds, then
// the zones they give. Every word is RunningZonesModel's. The one thing done
// here is answering a proposal (ZoneAnswer.swift).

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

public struct RunningZonesScreen: View {
    let reads: any RunningZonesReads
    let timeZone: TimeZone
    let reload: Int
    /// Answers given here: the zones are read again after each.
    @State private var answers = 0

    public init(reads: any RunningZonesReads, timeZone: TimeZone, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.reload = reload
    }

    public var body: some View {
        let reads = reads
        ReadView(reload: reload &* 1_000 &+ answers, timeZone: timeZone, load: { await reads.runningZones() }) { data in
            RunningZonesView(model: RunningZonesModel.build(data, timeZone: timeZone), answers: reads) { answers += 1 }
        }
        .screenTitle("Zones")
    }
}

struct RunningZonesView: View {
    let model: RunningZonesModel
    let answers: any ZoneProposalAnswers
    let answered: () -> Void
    private let columns = cardColumns(minimum: 340)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.proposals.isEmpty {
                    CardFrame(title: "Waiting for you") {
                        NoteText(RunningZonesModel.proposalNote)
                        ForEach(model.proposals) { proposal in
                            Divider()
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    TagText(RunningZonesModel.proposalLabel)
                                    Text(proposal.name).font(Words.strong)
                                }
                                Text(proposal.proposed).monospacedDigit()
                                Text(proposal.current).monospacedDigit()
                                ForEach(proposal.lines, id: \.self) { NoteText($0) }
                                ZoneAnswer(proposal: proposal, answers: answers, answered: answered)
                            }
                        }
                    }
                }
                Text("Your thresholds").font(Words.title).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(model.thresholds) { t in
                        CardFrame(title: t.name) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(t.value).font(Words.heading).monospacedDigit().foregroundStyle(t.isSet ? Theme.text : Theme.textDim)
                                if t.isStale { TagText("Stale") }
                            }
                            if let staleness = t.staleness { Text(staleness).font(Words.plain).fixedSize(horizontal: false, vertical: true) }
                            ForEach(t.lines, id: \.self) { NoteText($0) }
                        }
                    }
                }
                Text("The zones they give").font(Words.title).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(model.tables) { table in
                        CardFrame(title: table.title) {
                            ForEach(table.rows) { row in
                                HStack {
                                    Text(row.label)
                                    Spacer()
                                    Text(row.range).monospacedDigit()
                                }
                                .accessibilityElement(children: .combine)
                            }
                            ForEach(table.lines, id: \.self) { NoteText($0) }
                        }
                    }
                }
            }
            .foregroundStyle(Theme.text)
            .padding(16)
        }
    }
}
#endif
