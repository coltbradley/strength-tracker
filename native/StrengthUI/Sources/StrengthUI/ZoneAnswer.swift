// The athlete's yes or no to a proposed threshold. Nothing else can give it: the
// server takes a confirmation only from the athlete's own session.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

struct ZoneAnswer: View {
    let proposal: ZoneProposalCard
    let answers: any ZoneProposalAnswers
    let answered: () -> Void
    @State private var isSending = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let problem { Text(problem).font(Words.note).foregroundStyle(Theme.danger).accessibilityIdentifier("zone-answer-problem") }
            HStack(spacing: 12) {
                Button { send(true) } label: { Text("Use this").frame(minHeight: 44) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Use this \(proposal.name.lowercased())")
                    .accessibilityIdentifier("zone-confirm")
                Button { send(false) } label: { Text("Decline").frame(minHeight: 44) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Decline this \(proposal.name.lowercased())")
                    .accessibilityIdentifier("zone-decline")
            }
            .disabled(isSending)
        }
    }

    private func send(_ isConfirmed: Bool) {
        isSending = true
        problem = nil
        Task {
            do throws(ZoneAnswerError) {
                try await answers.answerZoneProposal(id: proposal.id, isConfirmed: isConfirmed)
                answered()
            } catch {
                problem = error.message
            }
            isSending = false
        }
    }
}
#endif
