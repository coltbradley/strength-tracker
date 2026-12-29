// "On track": the card, its one line for Today, and "Is this week big?". Each
// reads for itself from any of the app's readers that can (`OnTrackReads`) and
// is not there while it has nothing to say. Every word and its order is decided
// in StrengthPresentation (OnTrack.swift, BigWeek.swift), off the main thread.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

private struct WeekStartKey: EnvironmentKey {
    static let defaultValue = PlanBoard.monday
}

extension EnvironmentValues {
    /// The day a week starts on, 0 for Sunday, as the settings have it. Monday where it is not set.
    public var trackWeekStart: Int {
        get { self[WeekStartKey.self] }
        set { self[WeekStartKey.self] = newValue }
    }
}

/// The whole card. `raceId`: the race of the page it stands on, else the next one.
public struct OnTrackCard: View {
    let reads: any Sendable
    let timeZone: TimeZone
    let today: String
    let reload: Int
    let raceId: String?

    @Environment(\.trackWeekStart) private var weekStart
    /// What was chosen to compare with, on this device.
    @AppStorage("on-track-beside") private var choice = ""
    @State private var answer: Cached<BuildUpData>?
    @State private var model: OnTrack?
    /// How the long runs held late, once it was read: it comes after the card.
    @State private var hold: [OnTrackHold] = []

    public init(reads: any Sendable, timeZone: TimeZone, today: String, reload: Int, raceId: String? = nil) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
        self.raceId = raceId
    }

    private struct Made: Equatable {
        var at: Date?
        var isStale: Bool
        var choice: String
        var weekStart: Int
        var today: String
        var raceId: String?
    }

    public var body: some View {
        // A place on the page, so the reading starts before there is a card.
        VStack(spacing: 0) {
            if let model {
                OnTrackFace(model: model, choice: $choice,
                            old: answer.flatMap { Freshness.banner(stale: $0.stale, fetchedAt: $0.fetchedAt, timeZone: timeZone) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(today)|\(reload)") {
            guard let reads = reads as? any OnTrackReads else { return }
            let today = today
            let read: @Sendable () async -> Cached<BuildUpData>? = { await reads.buildUp(today: today) }
            if answer == nil, let saved = await SavedCopy.of(read), !Task.isCancelled { answer = saved }
            let new = await read()
            if let new, !Task.isCancelled { answer = new }
        }
        .task(id: Made(at: answer?.fetchedAt, isStale: answer?.stale != nil, choice: choice, weekStart: weekStart, today: today, raceId: raceId)) {
            guard let data = answer?.value else { return }
            let facts = OnTrackFacts(data: data, today: today, timeZone: timeZone, weekStartsOn: weekStart, raceId: raceId, choice: choice, hold: hold)
            let made = await OnTrack.make(facts)
            guard !Task.isCancelled else { return }
            model = made
            guard let reads = reads as? any OnTrackReads, let more = await OnTrack.held(facts, reads) else { return }
            let whole = await OnTrack.make(more)
            guard !Task.isCancelled else { return }
            hold = more.hold
            model = whole
        }
    }
}

struct OnTrackFace: View {
    let model: OnTrack
    @Binding var choice: String
    var old: String?

    var body: some View {
        CardFrame(title: model.title) {
            if let old { NoteText(old) }
            Text(kept: model.headline).font(Words.strong).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("on-track-headline")
            NoteText(model.context)
            if let offer = model.offer {
                Button { choice = offer.id } label: {
                    Text(offer.offer).font(Words.plainStrong).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .accessibilityIdentifier("on-track-offer")
            }
            ForEach(model.lines) { line in
                Divider()
                OnTrackLineView(line: line)
            }
            if let same = model.same { NoteText(same) }
            if let key = model.key { Text(key).font(Words.small).foregroundStyle(Theme.textDim).accessibilityHidden(true) }
            if let next = model.next { Text(kept: next).font(Words.plain).fixedSize(horizontal: false, vertical: true) }
            if let note = model.note { NoteText(note) }
            if !model.options.isEmpty { compare }
        }
    }

    private var compare: some View {
        Menu {
            Picker("Compare with", selection: Binding(get: { model.chosen }, set: { choice = $0 })) {
                ForEach(model.options) { Text($0.title).tag($0.id) }
                Text("My own 6 weeks before").tag(OnTrack.ownWeeks)
            }
        } label: {
            Text("Compare with something else").font(Words.plainStrong).frame(minHeight: 44).contentShape(Rectangle())
        }
        .foregroundStyle(Theme.accent)
        .accessibilityIdentifier("on-track-compare")
    }
}

private struct OnTrackLineView: View {
    let line: OnTrack.Line
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Group {
            if size.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    words
                    if let picture = line.picture { OnTrackPicture(picture: picture).frame(height: 56) }
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    words
                    if let picture = line.picture { OnTrackPicture(picture: picture).frame(width: 104, height: 48) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.spoken)
        .accessibilityIdentifier("on-track-\(line.id)")
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.title).font(Words.noteStrong).foregroundStyle(Theme.textDim)
            Text(kept: line.now).font(Words.strong)
            if let beside = line.beside { Text(kept: beside).font(Words.plain) }
            if let ask = line.ask { Text(kept: ask).font(Words.plain) }
            if let detail = line.detail { Text(kept: detail).font(Words.note).foregroundStyle(Theme.textDim) }
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The weeks up to the race, in one ink: nothing here is good or bad.
private struct OnTrackPicture: View {
    let picture: OnTrack.Picture

    var body: some View {
        let p = picture
        Canvas { context, size in
            let inset: CGFloat = 5, step = (size.width - 2 * inset) / CGFloat(max(p.slots, 1))
            func x(_ slot: Int) -> CGFloat { inset + step * (CGFloat(slot) + 0.5) }
            func y(_ value: Double) -> CGFloat { size.height - 1 - (size.height - 2 * inset) * CGFloat(value / p.top) }
            context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(Theme.ruleHair))
            for bar in p.now {
                let top = y(bar.value), wide = min(step * 0.7, 10)
                context.fill(Path(CGRect(x: x(bar.slot) - wide / 2, y: top, width: wide, height: size.height - 1 - top)),
                             with: .color(bar.soFar ? Theme.textDim.opacity(0.5) : Theme.text))
            }
            for piece in p.then {
                var line = Path()
                line.addLines(piece.map { CGPoint(x: x($0.slot), y: y($0.value)) })
                if piece.count == 1, let only = piece.first { line.addEllipse(in: CGRect(x: x(only.slot) - 1, y: y(only.value) - 1, width: 2, height: 2)) }
                context.stroke(line, with: .color(Theme.info), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            if let race = p.race {
                let ring = Path(ellipseIn: CGRect(x: x(p.slots - 1) - 3.5, y: y(race) - 3.5, width: 7, height: 7))
                context.stroke(ring, with: .color(Theme.text), lineWidth: 1.5)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Today

/// From the card to the race it is about: its goal, its plan and "Edit race".
private struct OpenRaceLink: View {
    let race: String
    @Environment(\.openRace) private var openRace

    var body: some View {
        if let openRace { Button("Open race") { openRace(race) }.buttonStyle(KeyButtonStyle()).accessibilityIdentifier("on-track-open-race") }
    }
}

/// One line when a race is within reach, and the card behind it.
public struct OnTrackRow: View {
    let reads: (any Sendable)?
    let timeZone: TimeZone
    let today: String
    let reload: Int

    @Environment(\.trackWeekStart) private var weekStart
    @AppStorage("on-track-beside") private var choice = ""
    @State private var model: OnTrack?
    @State private var isOpen = false

    public init(reads: (any Sendable)?, timeZone: TimeZone, today: String, reload: Int) {
        self.reads = reads
        self.timeZone = timeZone
        self.today = today
        self.reload = reload
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let model, model.isForToday, let reads {
                Button { isOpen = true } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.title).font(Words.strong).foregroundStyle(Theme.text)
                            if let brief = model.brief { Text(brief).font(Words.note).foregroundStyle(Theme.textDim) }
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(Words.note).foregroundStyle(Theme.textDim)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("on-track-row")
                .sheet(isPresented: $isOpen) {
                    NavigationStack {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                OnTrackCard(reads: reads, timeZone: timeZone, today: today, reload: reload)
                                if let race = model.raceId { OpenRaceLink(race: race) }
                            }
                            .padding(16)
                        }
                            .racePages(reads, timeZone, today: today)
                            .background(Theme.paper)
                            .screenTitle("On track")
                            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { isOpen = false } } }
                    }
                }
            }
        }
        .task(id: "\(today)|\(reload)|\(choice)|\(weekStart)") {
            guard let reads = reads as? any OnTrackReads else { return }
            let today = today
            let read: @Sendable () async -> Cached<BuildUpData>? = { await reads.buildUp(today: today) }
            if model == nil, let saved = await SavedCopy.of(read) { await show(saved.value) }
            if let new = await read() { await show(new.value) }
        }
    }

    private func show(_ data: BuildUpData) async {
        let made = await OnTrack.make(OnTrackFacts(data: data, today: today, timeZone: timeZone, weekStartsOn: weekStart, choice: choice))
        if !Task.isCancelled { model = made }
    }
}

// MARK: The week

/// `monday`: the week shown. `saysHold`: this page does not say yet why running is held.
struct BigWeekCard: View {
    let reads: any Sendable
    let monday: String
    let today: String
    let timeZone: TimeZone
    let saysHold: Bool
    let reload: Int
    @State private var week: BigWeek? = nil

    var body: some View {
        VStack(spacing: 0) {
            if let week {
                CardFrame(title: week.title) {
                    Text(week.answer).font(Words.strong)
                    ForEach(week.lines, id: \.self) { Text(verbatim: $0).font(Words.plain) }
                }
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("big-week")
            }
        }
        .task(id: "\(monday)|\(today)|\(reload)") {
            guard let reads = reads as? any OnTrackReads else { return }
            let monday = monday, today = today, zone = timeZone, saysHold = saysHold
            let read: @Sendable () async -> Cached<BigWeek>? = { await BigWeek.read(reads, monday: monday, today: today, timeZone: zone, saysHold: saysHold) }
            if week == nil, let saved = await SavedCopy.of(read), !Task.isCancelled { week = saved.value }
            let new = await read()
            if let new, !Task.isCancelled { week = new.value }
        }
    }
}
#endif
