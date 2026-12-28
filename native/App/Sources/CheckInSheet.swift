import StrengthStore
import StrengthSync
import SwiftUI

/// Check in (components/CheckInSheet.tsx): words, tags, an optional 1-5
/// energy, and Pain: where, which side, whether it changed training. Pain
/// threads onto the matching open episode or opens one (the athlete's own,
/// so confirmed); open episodes from earlier days are asked about ("still
/// there?" / "cleared up"). Every input is optional; any one is a check-in.
struct CheckInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var tags: [String] = []
    @State private var energy: Int?
    @State private var pain = PainAnswer()
    @State private var injuries: [InjuryState] = []
    @State private var injuriesKnown = false
    @State private var answered: Set<String> = []
    @State private var error: String?

    var painOn: Bool { tags.contains("pain") }
    var match: InjuryState? {
        guard painOn, let r = pain.region else { return nil }
        return Injuries.match(injuries, region: r, side: pain.side ?? .na)
    }
    var asks: [InjuryState] { Injuries.stillThere(injuries, today: model.localDate).filter { !answered.contains($0.episodeId) } }
    var hasAnything: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !tags.isEmpty || energy != nil }
    var canSave: Bool { hasAnything && (!painOn || injuriesKnown) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s8) {
                    ForEach(asks) { e in stillThere(e) }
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
                        Button(label) { toggle(value) }
                            .buttonStyle(KeyButtonStyle(selected: tags.contains(value), size: 15))
                            .fixedSize()
                            .accessibilityIdentifier("tag-\(value)")
                    }
                    if painOn { painSection }
                    Text("Energy").eyebrow(weight: .bold)
                    HStack(spacing: Tokens.s4) {
                        ForEach(1...5, id: \.self) { n in
                            Button("\(n)") { energy = energy == n ? nil : n }
                                .buttonStyle(KeyButtonStyle(selected: energy == n, size: 18))
                                .accessibilityLabel("Energy \(n) of 5")
                        }
                    }
                    HStack { Text("drained"); Spacer(); Text("full of it") }
                        .font(Typeface.mono(12)).foregroundStyle(Theme.textDim)
                    if let error { Text(error).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
                    Button("Check in") { save() }
                        .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20, enabled: canSave))
                        .disabled(!canSave)
                        .accessibilityIdentifier("checkin-save")
                }
                .padding(Theme.gutter)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Check in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await loadInjuries() }
        }
        .presentationDetents([.large])
    }

    var painSection: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            if !injuriesKnown {
                Text("Couldn’t load your injury history, so pain can’t be matched to it yet.")
                    .font(Typeface.sans(14)).foregroundStyle(Theme.danger)
                Button("Try again") { Task { await loadInjuries() } }.buttonStyle(KeyButtonStyle()).fixedSize()
            }
            Text("Where").eyebrow(weight: .bold)
            FlowRow(items: bodyRegions) { r in
                Button(r) { pain.region = pain.region == r ? nil : r }
                    .buttonStyle(KeyButtonStyle(selected: pain.region == r, size: 15)).fixedSize()
                    .accessibilityIdentifier("region-\(r)")
            }
            Text("Side").eyebrow(weight: .bold)
            HStack(spacing: Tokens.s4) {
                ForEach([(EpisodeSide.left, "Left"), (.right, "Right"), (.bilateral, "Both")], id: \.0) { side, label in
                    Button(label) { pain.side = pain.side == side ? nil : side }
                        .buttonStyle(KeyButtonStyle(selected: pain.side == side, size: 15))
                }
            }
            Text("Did it change training?").eyebrow(weight: .bold)
            HStack(spacing: Tokens.s4) {
                ForEach(TrainingImpact.allCases, id: \.self) { i in
                    Button(i.label) { pain.impact = pain.impact == i ? nil : i }
                        .buttonStyle(KeyButtonStyle(selected: pain.impact == i, size: 15))
                        .accessibilityIdentifier("impact-\(i.rawValue)")
                }
            }
            if let match {
                Text("Adds to \(match.label), being tracked since \(ProgramView.short(match.openedOn)).")
                    .font(Typeface.sans(14)).foregroundStyle(Theme.textDim)
                    .accessibilityIdentifier("pain-match")
            }
        }
        .padding(Tokens.s6)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Tokens.rCard))
    }

    func stillThere(_ e: InjuryState) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Your \(e.label): still there?").font(Typeface.sans(17, .bold)).foregroundStyle(Theme.text)
            HStack(spacing: Tokens.s4) {
                Button("Still there") {
                    answered.insert(e.episodeId)
                    if !tags.contains("pain") { toggle("pain") }
                    pain = PainAnswer(region: e.bodyRegion, side: e.side == .na ? nil : e.side, impact: pain.impact)
                }
                .buttonStyle(KeyButtonStyle(size: 15))
                Button("Cleared up") { clearedUp(e) }
                    .buttonStyle(KeyButtonStyle(size: 15))
                    .accessibilityIdentifier("cleared-\(e.episodeId)")
            }
        }
        .padding(Tokens.s6)
        .background(Theme.restSurface, in: RoundedRectangle(cornerRadius: Tokens.rCard))
    }

    func toggle(_ value: String) {
        if tags.contains(value) { tags.removeAll { $0 == value } } else { tags.append(value) }
        if value == "pain" && !tags.contains("pain") { pain = PainAnswer() } // pain off clears its answers
    }

    func loadInjuries() async {
        guard let account = model.account else { return }
        let read = await account.reads.injuries(ownerId: account.ownerId)
        injuriesKnown = read != nil
        injuries = Injuries.withPending(read?.value ?? [], log: account.log)
    }

    func clearedUp(_ e: InjuryState) {
        guard let log = model.account?.log else { return }
        do {
            try SessionWrites.closeEpisode(log, id: e.episodeId, on: model.localDate)
            answered.insert(e.episodeId)
            injuries = injuries.map { $0.episodeId == e.episodeId ? { var x = $0; x.closedOn = model.localDate; return x }($0) : $0 }
            model.flush()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func save() {
        guard let account = model.account else { return }
        let w = Injuries.checkinWrites(ownerId: account.ownerId, now: ISOTime.string(Date()), today: model.localDate,
                                       note: note, tags: tags, energy: energy, pain: pain, injuries: injuries)
        do {
            try SessionWrites.checkIn(account.log, episode: w.episode, checkin: w.checkin)
            model.flush()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// "Your coach noted…": injury history the coach proposed from chat, a fact
/// only once the athlete says yes. Online; a failed read shows nothing.
struct InjuryProposalCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tabIsShown) private var tabIsShown
    @State private var proposals: [InjuryProposal] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            ForEach(proposals) { p in
                VStack(alignment: .leading, spacing: Tokens.s4) {
                    Text("Your coach noted").eyebrow(weight: .bold)
                    Text(p.label.prefix(1).uppercased() + p.label.dropFirst()).font(Typeface.sans(18, .bold)).foregroundStyle(Theme.text)
                    Text(p.closedOn == nil ? "Since \(ProgramView.short(p.openedOn))" : "\(ProgramView.short(p.openedOn)) to \(ProgramView.short(p.closedOn!))")
                        .font(Typeface.mono(13)).foregroundStyle(Theme.textDim)
                    if let n = p.note { Text(verbatim: n).font(Typeface.sans(15)).foregroundStyle(Theme.text) }
                    Text("Add this to your injury history?").font(Typeface.sans(15)).foregroundStyle(Theme.textDim)
                    HStack(spacing: Tokens.s4) {
                        Button("Yes, that’s right") { Task { await decide(p, yes: true) } }
                            .buttonStyle(PrimaryButtonStyle(height: Tokens.tapMin, size: 16)).fixedSize()
                            .accessibilityIdentifier("proposal-yes")
                        Button("No") { Task { await decide(p, yes: false) } }
                            .buttonStyle(KeyButtonStyle(size: 16)).fixedSize()
                            .accessibilityIdentifier("proposal-no")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle(radius: Tokens.radiusCard)
            }
            if let error { Text(error).font(Typeface.sans(14)).foregroundStyle(Theme.danger) }
        }
        .task(id: tabIsShown) { if tabIsShown { await load() } }
    }

    func load() async {
        guard let a = model.account else { return }
        proposals = (try? await a.proposals.proposals(ownerId: a.ownerId)) ?? []
    }

    func decide(_ p: InjuryProposal, yes: Bool) async {
        guard let a = model.account else { return }
        do {
            if yes { try await a.proposals.confirm(p.episodeId) } else { try await a.proposals.dismiss(p.episodeId) }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        await load()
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
