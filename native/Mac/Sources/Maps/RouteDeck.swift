// The playhead under a map: the time, what the watch read there, and the
// heights, pace and heart rate it moves along. What a moment holds is decided
// in StrengthPresentation (RouteTimeline.swift).

import StrengthPresentation
import StrengthStyle
import SwiftUI

struct RouteDeck: View {
    let timeline: RouteTimeline
    @Binding var at: Double?
    @Binding var isPlaying: Bool
    /// The ski run brought out of the list.
    var picked: Int?
    /// On a page, whose own charts are below, only the heights.
    var isLarge = true
    /// The handle was taken while it played, so it plays on from where it is let go.
    @State private var playsOn = false

    var body: some View {
        let moment = timeline.moment(at: at ?? 0)
        VStack(alignment: .leading, spacing: Tokens.s4) {
            HStack(alignment: .center, spacing: Tokens.s8) {
                time(moment)
                facts(moment).opacity(at == nil ? 0 : 1).overlay(alignment: .leading) { if at == nil { hint } }
                Spacer(minLength: 0)
                if at != nil { round("xmark", "Put the playhead away", "playhead-clear") { stop(nil) } }
            }
            lines
            if !timeline.highlights.isEmpty { highlights }
        }
        .task(id: isPlaying) { await play() }
        .onDisappear { isPlaying = false }
    }

    private func stop(_ now: Double?) {
        isPlaying = false
        at = now
    }

    /// The whole day in 30 seconds, from where the playhead stands.
    private func play() async {
        guard isPlaying else { return }
        let from = at.map { $0 >= timeline.end * 0.995 ? 0 : $0 } ?? 0, clock = ContinuousClock(), start = clock.now
        while !Task.isCancelled {
            let gone = start.duration(to: clock.now) / .seconds(1), now = from + timeline.end * gone / 30
            at = min(timeline.end, now)
            if now >= timeline.end { break }
            try? await Task.sleep(for: .milliseconds(33))
        }
        if !Task.isCancelled { isPlaying = false }
    }

    // MARK: the words

    private func time(_ moment: RouteMoment) -> some View {
        HStack(spacing: Tokens.s4) {
            round(isPlaying ? "pause.fill" : "play.fill", isPlaying ? "Pause" : "Play the day along the map", "playhead-play") { isPlaying.toggle() }
            VStack(alignment: .leading, spacing: 1) {
                Text(at == nil ? "Any moment" : moment.elapsed + (moment.clock.map { " · \($0)" } ?? "")).font(Typeface.mono(16, .bold))
                if at != nil, let title = moment.title { Text(title).font(Words.small).foregroundStyle(Theme.textDim).lineLimit(1) }
            }
            .foregroundStyle(Theme.text)
        }
        .frame(width: 210, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var hint: some View {
        Text(isLarge ? "Drag along the lines, or use the arrow keys, to see where you were and what your watch read there."
            : "Drag the handle to see where you were and what your watch read there.")
            .font(Words.plain)
            .foregroundStyle(Theme.textDim)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 320, alignment: .leading)
    }

    private func facts(_ moment: RouteMoment) -> some View {
        HStack(alignment: .top, spacing: Tokens.s9) {
            ForEach(moment.facts) { fact in
                VStack(alignment: .leading, spacing: 0) {
                    Text(fact.label).font(Words.small).foregroundStyle(Theme.textDim)
                    Text(fact.value).font(Typeface.mono(isLarge ? 20 : 16, .bold)).foregroundStyle(Theme.text)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                // The figures keep their places while the numbers change.
                .frame(minWidth: isLarge ? 96 : 76, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .accessibilityHidden(at == nil)
    }

    private func round(_ symbol: String, _ name: String, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.text)
                .frame(width: 32, height: 32)
                .background(Theme.raised, in: Circle())
                .overlay(Circle().stroke(Theme.rule, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
    }

    // MARK: the lines

    private var lines: some View {
        VStack(alignment: .leading, spacing: 2) {
            HeightTrack(timeline: timeline, at: at, picked: picked).frame(height: isLarge ? 84 : 56)
            if isLarge {
                ForEach(timeline.tracks) { track in
                    TrackLine(track: track, end: timeline.end, at: at).frame(height: 40)
                        .overlay(alignment: .topLeading) { Text(track.label).font(Words.small).foregroundStyle(Theme.textDim) }
                }
            }
        }
        .contentShape(Rectangle())
        .overlay {
            GeometryReader { box in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        guard box.size.width > 0 else { return }
                        if isPlaying { playsOn = true }
                        stop(timeline.end * min(1, max(0, Double(drag.location.x / box.size.width))))
                    }.onEnded { _ in
                        // Let go at the end, the day is over: it does not begin again.
                        if playsOn, (at ?? 0) < timeline.end * 0.995 { isPlaying = true }
                        playsOn = false
                    })
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Moment of the day")
        .accessibilityValue(at == nil ? "Not chosen" : timeline.moment(at: at ?? 0).spoken)
        .accessibilityAdjustableAction { way in stop(timeline.step(from: at, back: way == .decrement, far: false)) }
        .accessibilityIdentifier("playhead")
    }

    /// The day's best moments; one click and the playhead stands there.
    private var highlights: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.s4) {
                ForEach(timeline.highlights) { h in
                    let isHere = at == h.at
                    Button { stop(h.at) } label: {
                        HStack(spacing: Tokens.s4) {
                            Image(systemName: h.symbol)
                            Text(h.label).font(Words.small)
                            Text(h.value).font(Typeface.mono(14, .bold))
                        }
                        .foregroundStyle(isHere ? Theme.onAccent : Theme.text)
                        .padding(.horizontal, Tokens.s8)
                        .frame(minHeight: Theme.minTarget)
                        .background(isHere ? Theme.accent : Theme.raised, in: Capsule())
                        .overlay(Capsule().stroke(Theme.rule, lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Shows where that was")
                    .accessibilityAddTraits(isHere ? .isSelected : [])
                }
            }
            .padding(.vertical, 1)
        }
    }
}

/// Pace or heart rate on the heights' own time axis; a gap is a gap.
private struct TrackLine: View {
    let track: RouteTimeline.Track
    let end: Double
    let at: Double?

    var body: some View {
        Canvas { g, size in
            let values = track.points.map(\.value), low = values.min() ?? 0, span = max(0.001, (values.max() ?? 0) - low)
            func place(_ p: ChartPoint) -> CGPoint { CGPoint(x: p.t / end * size.width, y: size.height - 3 - (p.value - low) / span * (size.height - 16)) }
            var line = Path(), run: Int?
            for p in track.points {
                if p.run == run { line.addLine(to: place(p)) } else { line.move(to: place(p)) }
                run = p.run
            }
            g.stroke(line, with: .color(Theme.info), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            guard let at else { return }
            let x = min(size.width - 1, max(1, at / end * size.width))
            g.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(Theme.text))
        }
        .accessibilityHidden(true)
    }
}
