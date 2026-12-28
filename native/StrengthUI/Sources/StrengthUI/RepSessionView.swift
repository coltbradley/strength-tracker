// A run as the workout it was (RepSession): the whole session as a skyline of
// pace, the reps of a set raced against each other on a track, and each rep.

#if canImport(SwiftUI)
import Observation
import StrengthCore
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

/// What the page keeps while another of its parts is shown.
@MainActor @Observable final class RepSessionState {
    var set: String?
    /// The rep being looked at.
    var rep: Int?
    private(set) var earlier: [(day: String, session: RepSession)] = []
    @ObservationIgnored private var asked = false

    /// The latest other track sessions before this one. The page does not wait for them.
    func compare(_ id: String, _ reads: any EnduranceReads, _ timeZone: TimeZone) async {
        guard !asked, let found = await Self.before(id, reads, timeZone), !Task.isCancelled else { return }
        asked = true
        earlier = found
    }

    /// Away from the main thread: each is a whole run, worked out again.
    private nonisolated static func before(_ id: String, _ reads: any EnduranceReads, _ timeZone: TimeZone) async -> [(day: String, session: RepSession)]? {
        guard let page = await reads.activities(limit: 800)?.value,
              let mine = page.activities.first(where: { $0.id == id }) else { return nil }
        var found: [(day: String, session: RepSession)] = []
        for a in page.activities.filter({ $0.sport == mine.sport && $0.startedAt < mine.startedAt }).prefix(6) {
            guard !Task.isCancelled else { return nil }
            guard let d = await reads.activity(id: a.id)?.value, let s = RepSession.build(d), let at = Dates.instant(a.startedAt) else { continue }
            found.append((Dates.shortDay(Dates.localDate(at, timeZone)), s))
        }
        return found
    }
}

struct RepSessionView: View {
    let session: RepSession
    let isTrack: Bool
    let id: String
    let reads: any EnduranceReads
    let timeZone: TimeZone
    @Bindable var state: RepSessionState

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.title).font(Words.title).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rep-session")
                if !session.strides.isEmpty {
                    Text("After \(session.strides.count) \(session.strides.count == 1 ? "stride" : "strides")").foregroundStyle(Theme.textDim)
                }
            }
            RepSkyline(session: session, shown: Set(shown?.reps.map(\.id) ?? []), looked: state.rep, pick: pick).frame(height: 88)
            if session.groups.count > 1 {
                Picker("Set", selection: Binding(get: { shown?.label ?? "" }, set: { state.set = $0; state.rep = nil })) {
                    ForEach(session.groups) { Text($0.label).tag($0.label) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if let shown { detail(shown) }
            Text(session.basis).font(Words.small).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .task(id: id) { if isTrack { await state.compare(id, reads, timeZone) } }
    }

    /// The set with the most reps opens first.
    private var shown: RepSession.Group? {
        session.groups.first { $0.label == state.set } ?? session.groups.max { $0.reps.count < $1.reps.count }
    }

    private func pick(_ rep: Int) {
        guard let g = session.groups.first(where: { $0.reps.contains { $0.id == rep } }) else { return }
        state.set = g.label
        state.rep = state.rep == rep ? nil : rep
    }

    @ViewBuilder private func detail(_ g: RepSession.Group) -> some View {
        let before = state.earlier.first { e in e.session.groups.contains { $0.label == g.label } }
        let race = isTrack ? TrackRace.build(g, before: before) : nil
        VStack(alignment: .leading, spacing: 4) {
            Text(g.line).font(Words.strong.monospacedDigit())
            if let trend = g.trend { Text(trend) }
            if let last = RepSession.before(g.label, in: state.earlier) {
                Text("Last time, \(last)").foregroundStyle(Theme.textDim).accessibilityIdentifier("rep-before")
            }
        }
        .font(Words.plain)
        if let race { RaceView(race: race, looked: state.rep, pick: pick).id(g.label) }
        RepRows(group: g, race: race, looked: state.rep, pick: pick)
    }
}

/// Each rep as a bar as long as it took, the fastest in the accent. A tap says more.
private struct RepRows: View {
    let group: RepSession.Group
    let race: TrackRace?
    let looked: Int?
    let pick: (Int) -> Void

    var body: some View {
        // Reps of so many seconds differ in how far they went, the others in how long they took.
        let timed = group.reps.first?.isTimed == true
        let sizes = group.reps.map { timed ? $0.metres : $0.shownSeconds }, low = sizes.min() ?? 0, high = sizes.max() ?? 1
        let best = timed ? high : low
        // From a little under the least, or every bar would look the same.
        let floor = max(0, low - max(2, (high - low) * 1.5))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(group.reps.enumerated()), id: \.element.id) { i, r in
                let size = sizes[i]
                Button { pick(r.id) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            Text("\(i + 1)").foregroundStyle(Theme.textDim).frame(width: 22, alignment: .leading)
                            Text(timed ? DistanceUnit.track(size) : RepSession.clock(size)).font(Words.strong.monospacedDigit()).frame(width: 58, alignment: .leading)
                            GeometryReader { box in
                                Capsule().fill(size == best ? Theme.accent : Theme.info.opacity(looked == r.id ? 0.9 : 0.45))
                                    .frame(width: max(6, box.size.width * (size - floor) / max(0.1, high - floor)))
                            }
                            .frame(height: 8)
                            Text(r.peakHr.map { "\(EnduranceText.whole($0)) bpm" } ?? "").foregroundStyle(Theme.textDim)
                        }
                        if looked == r.id {
                            Text(more(r)).font(Words.plain).foregroundStyle(Theme.textDim).padding(.leading, 32)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("rep-\(i + 1)")
            }
        }
        .font(Words.plain)
    }

    private func more(_ r: RepSession.Rep) -> String {
        [EnduranceText.pace(r.speed), r.rest.map { "\(RepSession.clock($0)) rest after" },
         r.hrDrop.map { "heart rate down \(EnduranceText.whole($0)) in the first minute after" }].compactMap { $0 }.joined(separator: " · ")
            + (race?.lost(r.id).map { "\n\($0)" } ?? "")
    }
}

/// The session from start to end: fast parts tall, the set being looked at in colour.
private struct RepSkyline: View {
    let session: RepSession
    let shown: Set<Int>
    let looked: Int?
    let pick: (Int) -> Void

    var body: some View {
        GeometryReader { box in
            Canvas { g, size in draw(g, size) }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    let t = Double(tap.location.x / max(1, box.size.width)) * session.length
                    // The nearest, within half a minute: a rep is narrow under a finger.
                    let near = session.reps.min { gap($0, t) < gap($1, t) }
                    if let near, gap(near, t) <= max(30, session.length * 0.03) { pick(near.id) }
                })
        }
        .accessibilityElement()
        .accessibilityLabel("Pace from start to end. \(session.reps.count) fast parts.")
    }

    private func gap(_ r: RepSession.Rep, _ t: Double) -> Double { t < r.start ? r.start - t : t > r.end ? t - r.end : 0 }

    private func draw(_ g: GraphicsContext, _ size: CGSize) {
        let top = max(session.reps.map(\.speed).max() ?? 1, session.easy) * 1.12, x = size.width / session.length
        var under = Path()
        under.move(to: CGPoint(x: 0, y: size.height))
        for (i, v) in session.outline.enumerated() {
            under.addLine(to: CGPoint(x: (Double(i) * 5 + 2.5) * x, y: size.height * (1 - min(1, v / top))))
        }
        under.addLine(to: CGPoint(x: size.width, y: size.height))
        g.fill(under, with: .color(Theme.controlOutline.opacity(0.35)))
        for r in session.reps {
            let high = size.height * min(1, r.speed / top)
            let bar = CGRect(x: r.start * x, y: size.height - high, width: max(2, r.seconds * x), height: high)
            let colour = r.id == looked ? Theme.text : shown.contains(r.id) ? Theme.accent : Theme.info.opacity(0.55)
            g.fill(Path(roundedRect: bar, cornerRadius: min(3, bar.width / 2)), with: .color(colour))
        }
    }
}

// MARK: The race

/// One lane and one numbered runner for each rep, and a clock to drag or play.
private struct RaceView: View {
    let race: TrackRace
    let looked: Int?
    let pick: (Int) -> Void
    /// Opens at the moment the fastest came home: how far back each other was.
    @State private var clock: Double
    /// When the clock was at zero, while it runs.
    @State private var began: Date?
    /// It still stands where it opened.
    @State private var untouched = true

    init(race: TrackRace, looked: Int?, pick: @escaping (Int) -> Void) {
        self.race = race
        self.looked = looked
        self.pick = pick
        _clock = State(initialValue: race.best.seconds)
    }

    /// Any length is over in about seven seconds. By the best, which stays the
    /// same when the last time's runner joins.
    private var speed: Double { race.best.seconds / 6.5 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your reps against each other").font(Words.strong)
            TimelineView(.animation(paused: began == nil)) { frame in
                let t = now(frame.date)
                VStack(alignment: .leading, spacing: 8) {
                    track(t)
                    HStack(spacing: 10) {
                        Button { play() } label: {
                            Image(systemName: began == nil ? "play.fill" : "pause.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel(began == nil ? "Play" : "Pause")
                        .accessibilityIdentifier("race-play")
                        Slider(value: Binding(get: { t }, set: { began = nil; clock = $0; untouched = false }), in: 0...race.length)
                            .tint(Theme.accent)
                            .accessibilityLabel("Clock")
                            .accessibilityValue(RepSession.clock(t))
                            .accessibilityIdentifier("race-clock")
                        Text(RepSession.clock(t)).monospacedDigit().frame(minWidth: 44, alignment: .trailing)
                    }
                    Text(race.words(at: t, of: looked)).font(Words.plain).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
                        .accessibilityIdentifier("race-words")
                }
                .onChange(of: t >= race.length) { _, over in
                    if over, began != nil {
                        clock = race.length
                        began = nil
                    }
                }
            }
            Text(race.runners.contains(where: \.isBefore) ? "The ring is your best from last time. Placed by pace, not by GPS." : "Placed by pace, not by GPS.")
                .font(Words.small).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: 520, alignment: .leading)
    }

    private func now(_ date: Date) -> Double {
        guard let began else { return clock }
        return min(race.length, max(0, date.timeIntervalSince(began) * speed))
    }

    private func play() {
        defer { untouched = false }
        if let was = began {
            clock = min(race.length, Date().timeIntervalSince(was) * speed)
            began = nil
        } else {
            // From the start again, unless it stands part way through.
            let from = untouched || clock >= race.length ? 0 : clock
            began = Date().addingTimeInterval(-from / speed)
        }
    }

    private func lane(_ size: CGSize) -> Double { min(18, Double(size.height) * 0.3 / Double(race.runners.count)) }

    private func shape(_ size: CGSize) -> TrackShape { TrackShape(size, width: lane(size) * Double(race.runners.count) + 8) }

    private func track(_ t: Double) -> some View {
        GeometryReader { box in
            Canvas { g, size in draw(g, size, t) }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    let shape = shape(box.size), wide = lane(box.size)
                    let near = race.runners.enumerated().map { i, r in
                        let p = shape.point(race.place(race.done(r, at: t)), out: (Double(i) + 0.5) * wide)
                        return (r.id, hypot(p.x - tap.location.x, p.y - tap.location.y))
                    }.min { $0.1 < $1.1 }
                    if let near, near.0 >= 0, near.1 < 30 { pick(near.0) }
                })
        }
        .aspectRatio(1.7, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(race.words(at: t, of: looked))
        .accessibilityIdentifier("rep-race")
    }

    /// The middle of a lane as one closed line, its bends true half circles.
    private func ring(_ s: TrackShape, _ out: Double) -> Path {
        let r = s.radius + out, c = s.centre
        var p = Path()
        p.move(to: CGPoint(x: c.x - s.half, y: c.y + r))
        p.addLine(to: CGPoint(x: c.x + s.half, y: c.y + r))
        p.addArc(center: CGPoint(x: c.x + s.half, y: c.y), radius: r, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
        p.addLine(to: CGPoint(x: c.x - s.half, y: c.y - r))
        p.addArc(center: CGPoint(x: c.x - s.half, y: c.y), radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: true)
        p.closeSubpath()
        return p
    }

    private func draw(_ g: GraphicsContext, _ size: CGSize, _ t: Double) {
        let s = shape(size), wide = lane(size), count = Double(race.runners.count), best = race.best.id
        g.stroke(ring(s, wide * count / 2), with: .color(Theme.controlOutline.opacity(0.16)), lineWidth: wide * count)
        for i in 0...race.runners.count { g.stroke(ring(s, Double(i) * wide), with: .color(Theme.controlOutline.opacity(0.45)), lineWidth: 0.7) }
        var line = Path()
        line.move(to: s.point(0, out: -3))
        line.addLine(to: s.point(0, out: wide * count + 3))
        g.stroke(line, with: .color(Theme.text), lineWidth: 2)

        for (i, r) in race.runners.enumerated() {
            let middle = (Double(i) + 0.5) * wide, done = race.done(r, at: t), at = race.place(done)
            let colour = r.id == best ? Theme.accent : r.id == looked ? Theme.text : Theme.info
            if !r.isBefore, done > 0 {
                // The last stretch run, as one line, so it has no seams in the bends.
                var tail = Path()
                let from = at - min(done, 90), steps = max(2, Int((at - from) / 2))
                tail.move(to: s.point(from, out: middle))
                for k in 1...steps { tail.addLine(to: s.point(from + (at - from) * Double(k) / Double(steps), out: middle)) }
                g.stroke(tail, with: .color(colour.opacity(0.32)), style: StrokeStyle(lineWidth: wide * 0.55, lineCap: .round, lineJoin: .round))
            }
            let p = s.point(at, out: middle), size = min(20, max(9, wide * 1.15))
            let dot = Path(ellipseIn: CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size))
            if r.isBefore {
                g.fill(dot, with: .color(Theme.paper))
                g.stroke(dot, with: .color(Theme.text), lineWidth: 2)
            } else {
                g.fill(dot, with: .color(colour))
                g.stroke(dot, with: .color(Theme.paper), lineWidth: 1.5)
                // Too narrow for a number at a readable size: the tap and the rows say which.
                if size >= 15 { g.draw(Text(r.name).font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.paper), at: p) }
            }
        }
    }
}
#endif
