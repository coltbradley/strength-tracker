import StrengthPresentation
import StrengthReads
import StrengthStore
import StrengthSync
import SwiftUI

/// Check in: one tap for energy, one a tag, done. A note, and where a pain is,
/// open only when wanted. Pain threads onto the matching open episode or opens
/// one (the athlete's own, so confirmed); open episodes from earlier days are
/// asked about ("still there?" / "cleared up"). Every input is optional; any
/// one is a check-in, and there may be many a day. Once saved, the sheet gives
/// back one line from what was just read (CheckinHistory), or says only that
/// it saved.
struct CheckInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// Opened by Siri, a shortcut or the Action button (AskedCheckIn).
    var isAsked = false
    @State private var note = ""
    @State private var noteOpen = false
    @FocusState private var noteFocused: Bool
    @State private var tags: [String] = []
    @State private var energy: Int?
    @State private var pain = PainAnswer()
    /// Opened by the alert that asks how a pain feels this morning.
    @State private var isMorning = false
    /// False when the pain is one already tracked, so where it is needs no asking.
    @State private var placing = true
    @State private var injuries: [InjuryState] = []
    @State private var injuriesKnown = false
    @State private var injuriesRead = false
    /// When the injuries last came fresh from the server.
    @State private var injuriesAt: Date?
    @State private var answered: Set<String> = []
    @State private var error: String?
    @State private var past: PastCheckins?
    @State private var pastRead = false
    @State private var saved: SavedCheckin?

    var painOn: Bool { tags.contains("pain") }
    var match: InjuryState? {
        guard painOn, let r = pain.region else { return nil }
        return Injuries.match(injuries, region: r, side: pain.side ?? .na)
    }
    var asks: [InjuryState] { Injuries.stillThere(injuries, today: model.localDate).filter { !answered.contains($0.episodeId) } }
    var hasAnything: Bool { !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !tags.isEmpty || energy != nil }
    /// Only a pain with a place has to be matched to the injury history first.
    var canSave: Bool { hasAnything && (!painOn || pain.region == nil || injuriesKnown) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.s9) {
                    // What was said before is shown after answering, not while answering.
                    if saved == nil {
                        form
                    } else {
                        answer
                        strip
                    }
                }
                .padding(Theme.gutter)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Check in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if saved == nil { Button("Cancel") { dismiss() } }
                }
            }
            .task { await loadInjuries() }
            .task { await loadPast() }
        }
        .presentationDetents([.large])
        // Saved and pocketed: the next check-in starts empty.
        .onChange(of: scenePhase) { _, phase in if phase == .background, saved != nil { dismiss() } }
        .onChange(of: Asks.shared.place) { _, place in takeAsk(place) }
        .onChange(of: Asks.shared.isMorningPain, initial: true) { _, asked in
            guard asked else { return }
            Asks.shared.isMorningPain = false
            isMorning = true
        }
    }

    // MARK: Asking

    @ViewBuilder
    var form: some View {
        energyKeys
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Anything else?").eyebrow(weight: .bold)
            FlowRow(items: CheckinInsert.tags.map(\.value)) { value in tagKey(value) }
        }
        if painOn { painSection }
        ForEach(asks) { e in stillThere(e) }
        noteField
    }

    var energyKeys: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("How is your energy?").font(Words.title).foregroundStyle(Theme.text)
            HStack(spacing: Tokens.s4) {
                ForEach(1...5, id: \.self) { n in energyKey(n) }
            }
            HStack {
                Text("Drained")
                Spacer()
                Text("Full of it")
            }
            .font(Words.note).foregroundStyle(Theme.textDim)
            .accessibilityHidden(true)
        }
    }

    func energyKey(_ n: Int) -> some View {
        let end = n == 1 ? ", drained" : n == 5 ? ", full of it" : ""
        return Button("\(n)") { energy = energy == n ? nil : n }
            .buttonStyle(KeyButtonStyle(selected: energy == n, height: Tokens.tapLog, size: 24))
            .accessibilityLabel("Energy \(n) of 5\(end)")
            .accessibilityAddTraits(energy == n ? .isSelected : [])
            .accessibilityIdentifier("energy-\(n)")
    }

    func tagKey(_ value: String) -> some View {
        let label = CheckinInsert.tags.first { $0.value == value }?.label ?? value
        let isOn = tags.contains(value)
        return Button(label) { toggle(value) }
            .buttonStyle(KeyButtonStyle(selected: isOn, height: Tokens.tap, size: 16))
            .fixedSize()
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityIdentifier("tag-\(value)")
    }

    @ViewBuilder
    var noteField: some View {
        if noteOpen {
            TextField("Anything worth noting", text: $note, axis: .vertical)
                .font(Typeface.sans(18)).lineLimit(2...5)
                .focused($noteFocused)
                .padding(Tokens.s8)
                .background(Theme.input, in: RoundedRectangle(cornerRadius: Tokens.rCard))
                .overlay(RoundedRectangle(cornerRadius: Tokens.rCard).stroke(Theme.controlOutline, lineWidth: 1.5))
                .accessibilityIdentifier("checkin-note")
                .onAppear { noteFocused = true }
        } else {
            Button("Add a note") { noteOpen = true }
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("checkin-add-note")
        }
    }

    // MARK: Saved

    @ViewBuilder
    var answer: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Label("Saved", systemImage: "checkmark").font(Words.title).foregroundStyle(Theme.text)
                .accessibilityIdentifier("checkin-saved")
            if let line {
                Text(line).font(Words.heading).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("checkin-line")
            }
        }
    }

    /// Said only from a history that was just read; what it may say of an
    /// injury, only when those were too.
    var line: String? {
        guard let saved, let past, past.isFresh(at: saved.at) else { return nil }
        let known = injuriesAt.map { saved.at.timeIntervalSince($0) < CheckinHistory.freshFor } ?? false
        // About an injury whose history was not read afresh: nothing is claimed.
        if saved.pain != nil, !known { return nil }
        return past.history.line(for: saved.id, pain: saved.pain, open: known ? injuries.filter { $0.closedOn == nil }.map(Self.tracked) : [])
    }

    nonisolated static func tracked(_ e: InjuryState) -> TrackedPain {
        TrackedPain(label: e.label, openedOn: e.openedOn, reports: e.reports)
    }

    nonisolated static func opened(_ e: SymptomEpisodeInsert) -> TrackedPain {
        tracked(InjuryState(episodeId: e.id, bodyRegion: e.bodyRegion, side: e.side, openedOn: e.openedOn, closedOn: nil,
                            lastReportedAt: nil, lastReportedOn: nil, reports: 0, state: "active"))
    }

    @ViewBuilder
    var strip: some View {
        if let past {
            if !past.history.isEmpty {
                CheckinStrip(history: past.history)
                if let stale = past.stale { StaleNote(stale: stale, asOf: past.readAt) }
            }
        } else if pastRead {
            Text("Couldn’t load your last 14 days.").font(Words.note).foregroundStyle(Theme.textDim)
        }
    }

    /// The one button, always in reach.
    var bar: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            if let error { Text(error).font(Words.note).foregroundStyle(Theme.danger) }
            if saved == nil {
                Button("Check in") { save() }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20, enabled: canSave))
                    .disabled(!canSave)
                    .accessibilityIdentifier("checkin-save")
            } else {
                Button("Done") { dismiss() }
                    .buttonStyle(PrimaryButtonStyle(height: Tokens.tap, size: 20))
                    .accessibilityIdentifier("checkin-done")
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, Tokens.s6)
        .background(Theme.paper)
    }

    // MARK: Pain

    var painSection: some View {
        VStack(alignment: .leading, spacing: Tokens.s6) {
            if !injuriesKnown { injuriesMissing }
            if placing { painPlace }
            if pain.region != nil { painNumber }
            Text("Did it change training?").eyebrow(weight: .bold)
            HStack(spacing: Tokens.s4) {
                ForEach(TrainingImpact.allCases, id: \.self) { i in
                    Button(i.label) { pain.impact = pain.impact == i ? nil : i }
                        .buttonStyle(KeyButtonStyle(selected: pain.impact == i, size: 15))
                        .accessibilityIdentifier("impact-\(i.rawValue)")
                }
            }
            if let match {
                Text("Adds to \(match.label), being tracked since \(Dates.day(match.openedOn, today: model.localDate)).")
                    .font(Words.note).foregroundStyle(Theme.textDim)
                    .accessibilityIdentifier("pain-match")
            }
            if !placing {
                Button("Somewhere else") {
                    placing = true
                    pain.region = nil
                    pain.side = nil
                }
                .buttonStyle(LinkButtonStyle())
            }
        }
        .cardStyle(padding: Tokens.s6)
    }

    @ViewBuilder
    var injuriesMissing: some View {
        if injuriesRead {
            Text("Couldn’t load your injury history. Pain can be saved without a place, or try again.")
                .font(Words.note).foregroundStyle(Theme.danger)
            Button("Try again") { Task { await loadInjuries() } }.buttonStyle(KeyButtonStyle()).fixedSize()
        } else {
            Text("Loading your injury history…").font(Words.note).foregroundStyle(Theme.textDim)
        }
    }

    /// Asked of a pain with a place, the one it is kept with. The words are
    /// the server's own for it (`health_instrument_catalogue`).
    var painNumber: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text(isMorning ? "How does it feel this morning?" : "How much does it hurt?").eyebrow(weight: .bold)
            KeyGrid(values: Array(0...10)) { n in
                Button("\(n)") { pain.number = pain.number == n ? nil : n }
                    .buttonStyle(KeyButtonStyle(selected: pain.number == n, size: 18))
                    .accessibilityLabel("Pain \(n) of 10\(n == 0 ? ", no pain" : n == 10 ? ", worst pain" : "")")
                    .accessibilityAddTraits(pain.number == n ? .isSelected : [])
                    .accessibilityIdentifier("pain-\(n)")
            }
            Text("0 is no pain, 10 is the worst pain. Optional.")
                .font(Words.note).foregroundStyle(Theme.textDim)
        }
    }

    @ViewBuilder
    var painPlace: some View {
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
    }

    func stillThere(_ e: InjuryState) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            Text("Your \(e.label): still there?").font(Words.strong).foregroundStyle(Theme.text)
            HStack(spacing: Tokens.s4) {
                Button("Still there") {
                    answered.insert(e.episodeId)
                    if !tags.contains("pain") { toggle("pain") }
                    placing = false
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
        if value == "pain" && !tags.contains("pain") { // pain off clears its answers
            pain = PainAnswer()
            placing = true
        }
    }

    func loadInjuries() async {
        guard let account = model.account else { return }
        let read = await account.reads.injuries(ownerId: account.ownerId)
        // Nothing moves under an answer already saved.
        guard saved == nil else { return }
        injuriesRead = true
        injuriesKnown = read != nil
        injuriesAt = read.flatMap { $0.stale == nil ? $0.fetchedAt : nil }
        injuries = Injuries.withPending(read?.value ?? [], log: account.log)
    }

    /// The last 14 days, in the account's own calendar.
    func loadPast() async {
        let owner = model.account?.ownerId
        guard let owner, let source = RunReads.source(for: model) else {
            pastRead = true
            return
        }
        let zone = AccountDay.zone(await source.accountTimeZone())
        if let zone {
            let today = AccountDay(Date(), zone).today
            let read = await source.checkins(ownerId: owner, since: CheckinHistory.since(today))
            guard !Task.isCancelled, let account = model.account, account.ownerId == owner else { return }
            past = read.map { PastCheckins(server: $0.value, readAt: $0.stale == nil ? Date() : $0.fetchedAt, stale: $0.stale, zone: zone, log: account.log) }
        }
        pastRead = true
    }

    /// Asked for from outside while Today's own check-in is open: it is here already.
    func takeAsk(_ place: GlancePlace?) {
        guard !isAsked, place == .checkIn else { return }
        Asks.shared.place = nil
        if saved != nil { startOver() }
    }

    func startOver() {
        note = ""
        noteOpen = false
        tags = []
        energy = nil
        pain = PainAnswer()
        isMorning = false
        placing = true
        answered = []
        error = nil
        saved = nil
        Task { await loadInjuries() }
        Task { await loadPast() }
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
        guard saved == nil, let account = model.account else { return }
        let now = Date()
        let matched = match.map(Self.tracked)
        let w = Injuries.checkinWrites(ownerId: account.ownerId, now: ISOTime.string(now), today: model.localDate,
                                       note: note, tags: tags, energy: energy, pain: pain, phase: isMorning ? .nextMorning : .post, injuries: injuries)
        do {
            try SessionWrites.checkIn(account.log, episode: w.episode, checkin: w.checkin, painCheck: w.painCheck)
        } catch {
            self.error = error.localizedDescription
            return
        }
        model.flush()
        error = nil
        noteFocused = false
        past?.took(account.log, at: now)
        saved = SavedCheckin(id: w.checkin.id, at: now, pain: matched ?? w.episode.map(Self.opened))
        UIAccessibility.post(notification: .announcement, argument: ["Saved.", line].compactMap { $0 }.joined(separator: " "))
    }
}

/// The check-in this sheet has just put in the log.
struct SavedCheckin {
    let id: String
    let at: Date
    /// The injury it is about, as it was before it: one already open, or one it opened.
    let pain: TrackedPain?
}

/// The check-ins the server answered with, and this phone's own on top.
struct PastCheckins {
    let server: [CheckinRow]
    let readAt: Date
    let stale: StaleReason?
    let zone: TimeZone
    private(set) var history: CheckinHistory

    init(server: [CheckinRow], readAt: Date, stale: StaleReason?, zone: TimeZone, log: MutationLog) {
        self.server = server
        self.readAt = readAt
        self.stale = stale
        self.zone = zone
        history = Self.merged(server, zone, log, Date())
    }

    /// The log has changed: read it again, on the day it now is.
    mutating func took(_ log: MutationLog, at now: Date) {
        history = Self.merged(server, zone, log, now)
    }

    func isFresh(at now: Date) -> Bool { stale == nil && now.timeIntervalSince(readAt) < CheckinHistory.freshFor }

    private static func merged(_ server: [CheckinRow], _ zone: TimeZone, _ log: MutationLog, _ now: Date) -> CheckinHistory {
        let phone = ((try? log.all()) ?? []).filter { $0.name == .insertCheckin }.compactMap { m -> CheckinRow? in
            guard let c = try? m.decodeArgs(CheckinInsert.self) else { return nil }
            return CheckinRow(id: c.id, recordedAt: c.recordedAt, energy: c.energy, tags: c.tags)
        }
        return CheckinHistory(server: server, phone: phone, today: AccountDay(now, zone).today, zone: zone)
    }
}

/// The energy of the last 14 days: a dot a check-in, higher for more, today at
/// the right. Today's check-ins are written out below.
struct CheckinStrip: View {
    let history: CheckinHistory
    private static let height: CGFloat = 112
    private static let dot: CGFloat = 9

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s4) {
            if history.hasChart {
                Text("Energy, last 14 days").eyebrow(weight: .bold)
                HStack(alignment: .top, spacing: Tokens.s4) {
                    VStack(alignment: .leading) {
                        Text("Full of it")
                        Spacer(minLength: 0)
                        Text("Drained")
                    }
                    .font(Typeface.fixed(12)).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(height: Self.height)
                    VStack(spacing: Tokens.s2) {
                        GeometryReader { g in picture(g.size.width) }
                            .frame(height: Self.height)
                        HStack {
                            Text(history.firstDay)
                            Spacer()
                            Text("Today")
                        }
                        .font(Words.small).foregroundStyle(Theme.textDim)
                    }
                }
            }
            if let today = history.todayLine {
                Text(today).font(Words.note).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(history.spoken)
        .accessibilityIdentifier("checkin-strip")
    }

    /// A line for each energy from 5 down to 1, under the dots.
    private func picture(_ width: CGFloat) -> some View {
        let column = width / CGFloat(CheckinHistory.days)
        let edge: CGFloat = 8, room = Self.height - 2 * edge
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Tokens.rSeg).fill(Theme.surfaceCurrent)
                .frame(width: column, height: Self.height)
                .offset(x: width - column)
            ForEach(0..<5, id: \.self) { i in
                Rectangle().fill(Theme.ruleHair).frame(width: width, height: 1)
                    .offset(y: edge + CGFloat(i) / 4 * room)
            }
            ForEach(history.dots) { d in
                Circle().fill(Theme.accent).frame(width: Self.dot, height: Self.dot)
                    .position(x: CGFloat(d.x) * width, y: edge + CGFloat(1 - d.y) * room)
            }
        }
    }
}

/// "Your coach noted…": injury history the coach proposed from chat, a fact
/// only once the athlete says yes. Online; a failed read shows nothing.
struct InjuryProposalCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.tabIsShown) private var tabIsShown
    @State private var lastRead = LastRead()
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
                    FlowLayout(spacing: Tokens.s4) {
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
        .task(id: tabIsShown) { if tabIsShown, !lastRead.holds(model.readKey) { await load() } }
    }

    func load() async {
        guard let a = model.account else { return }
        let key = model.readKey
        defer { if !Task.isCancelled { lastRead.keep(key) } }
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

    /// As wide as it likes, and never wider than a line.
    private static func size(_ s: LayoutSubview, _ width: CGFloat) -> CGSize {
        let own = s.sizeThatFits(.unspecified)
        return own.width > width ? s.sizeThatFits(ProposedViewSize(width: width, height: nil)) : own
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let size = Self.size(s, width)
            if x + size.width > width, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = Self.size(s, bounds.width)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
