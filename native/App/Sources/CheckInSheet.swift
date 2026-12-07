import StrengthStore
import SwiftUI

/// Check in (components/CheckInSheet.tsx): how you feel in words, tags and an
/// optional 1-5 energy, as one `checkins` row through the log. Every input is
/// optional; any one of them is a real check-in.
struct CheckInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var tags: [String] = []
    @State private var energy: Int?
    @State private var error: String?

    var draft: CheckinInsert? {
        guard let owner = model.account?.ownerId else { return nil }
        return CheckinInsert(userId: owner, recordedAt: ISOTime.string(Date()), note: note, energy: energy, tags: tags)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) {
                    Text("How are you feeling?").font(Typeface.sans(24, .heavy)).foregroundStyle(Theme.text)
                    TextField("Anything worth noting", text: $note, axis: .vertical)
                        .font(Typeface.sans(18)).lineLimit(2...5)
                        .padding(Tokens.s8)
                        .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                        .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
                        .accessibilityIdentifier("checkin-note")
                    Text("Tags").eyebrow(weight: .bold)
                    FlowRow(items: CheckinInsert.tags.map(\.value)) { value in
                        let label = CheckinInsert.tags.first { $0.value == value }!.label
                        Button(label) {
                            if tags.contains(value) { tags.removeAll { $0 == value } } else { tags.append(value) }
                        }
                        .buttonStyle(KeyButtonStyle(selected: tags.contains(value), size: 15))
                        .fixedSize()
                    }
                    Text("Energy").eyebrow(weight: .bold)
                    HStack(spacing: Tokens.s4) {
                        ForEach(1...5, id: \.self) { n in
                            Button("\(n)") { energy = energy == n ? nil : n }
                                .buttonStyle(KeyButtonStyle(selected: energy == n, size: 18))
                        }
                    }
                    if let error { Text(error).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
                    Button("Check in") { save() }
                        .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20, enabled: !(draft?.isEmpty ?? true)))
                        .disabled(draft?.isEmpty ?? true)
                        .accessibilityIdentifier("checkin-save")
                    Text("Pain and injury tracking are still in the web app for now.")
                        .font(Typeface.sans(13)).foregroundStyle(Theme.textDim)
                }
                .padding(Theme.gutter)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Check in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    func save() {
        guard let log = model.account?.log, let d = draft else { return }
        do {
            try SessionWrites.checkIn(log, d)
            model.flush()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Wraps chips onto as many rows as they need.
struct FlowRow<Item: Hashable, Content: View>: View {
    let items: [Item]
    @ViewBuilder let content: (Item) -> Content

    var body: some View {
        FlowLayout(spacing: Tokens.s4) { ForEach(items, id: \.self) { content($0) } }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
