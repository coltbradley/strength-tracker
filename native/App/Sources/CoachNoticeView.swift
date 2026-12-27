import StrengthSync
import SwiftUI

/// What the coach sends, to whom, and who can read it, before the first turn
/// (ST-172, CoachConsentSheet.tsx). Closing it is not an answer: nothing is
/// sent and it asks again. The words are `CoachNotice`'s.
struct CoachNoticeView: View {
    let saving: Bool
    let error: String?
    let answer: (Bool) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                Text(CoachNotice.title).font(Typeface.sans(24, .heavy)).foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("coach-notice")
                Text(CoachNotice.intro)
                ForEach(CoachNotice.sent, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: Tokens.s4) {
                        Text("•").accessibilityHidden(true)
                        Text(item)
                    }
                }
                ForEach(CoachNotice.rest, id: \.self) { paragraph in Text(paragraph) }
                if let error {
                    Text(error).foregroundStyle(Theme.danger).accessibilityIdentifier("coach-notice-error")
                }
                buttons
            }
            .font(Typeface.sans(16)).foregroundStyle(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.gutter)
        }
    }

    var buttons: some View {
        VStack(spacing: Tokens.s4) {
            Button(CoachNotice.accept) { answer(true) }
                .buttonStyle(PrimaryButtonStyle(enabled: !saving))
                .accessibilityIdentifier("coach-accept")
            Button(CoachNotice.decline) { answer(false) }
                .buttonStyle(KeyButtonStyle())
                .accessibilityIdentifier("coach-decline")
        }
        .disabled(saving)
        .padding(.top, Tokens.s4)
    }
}

/// The coach after a no: closed, with the way back to the notice.
struct CoachOffView: View {
    let review: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            Text(CoachNotice.off).font(Typeface.sans(16)).foregroundStyle(Theme.text)
                .accessibilityIdentifier("coach-off")
            Button("Change your answer", action: review)
                .buttonStyle(KeyButtonStyle())
                .accessibilityIdentifier("coach-change-answer")
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(Theme.gutter)
    }
}
