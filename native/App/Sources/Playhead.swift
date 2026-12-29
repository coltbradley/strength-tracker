// The playhead under a route's map: drag along the day's heights and the map
// marks where that was, with what the watch read there. What a moment holds is
// decided in StrengthPresentation (RouteTimeline.swift).

import StrengthPresentation
import SwiftUI

struct PlayheadBar: View {
    let timeline: RouteTimeline
    @Binding var at: Double?
    /// The ski run brought out of the list.
    var picked: Int?
    /// Under an open map, whose words stop growing before they cover it.
    var isOnMap = false
    /// A sideways map leaves it two short rows.
    var isSlim = false
    /// The open map's 3D view, which goes along while it plays.
    var terrain: TerrainAsks?

    @State private var isPlaying = false
    /// The handle was taken while it played, so it plays on from where it is let go.
    @State private var playsOn = false
    /// Bumped to play on from a new place.
    @State private var starts = 0
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        // The figures keep their places before the first touch, so nothing moves under the finger.
        let moment = timeline.moment(at: at ?? 0)
        VStack(alignment: .leading, spacing: Tokens.s4) {
            if isSlim {
                slim(moment)
            } else {
                head(moment)
                facts(moment)
                    .opacity(at == nil ? 0 : 1)
                    .overlay { if at == nil { hint } }
            }
            HeightTrack(timeline: timeline, at: at, picked: picked)
                .frame(height: isSlim ? Theme.minTarget : 64)
                .contentShape(Rectangle())
                .overlay {
                    GeometryReader { box in
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(Scrub(moved: { drag(to: $0, of: box.size.width) }, ended: letGo))
                            .onTapGesture {
                                drag(to: $0.x, of: box.size.width)
                                letGo()
                            }
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Moment of the day")
                .accessibilityValue(at == nil ? "Not chosen" : moment.spoken)
                .accessibilityAdjustableAction { way in
                    isPlaying = false
                    let step = timeline.end / 50, now = at ?? 0
                    at = min(timeline.end, max(0, way == .increment ? now + step : now - step))
                }
                .accessibilityIdentifier("playhead")
            if !isOnMap, !timeline.highlights.isEmpty { ScrollView(.horizontal, showsIndicators: false) { highlights } }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .sensoryFeedback(.detent, trigger: at.flatMap { timeline.leg(at: $0)?.id })
        .task(id: isPlaying ? starts : -1) { await play() }
        .onChange(of: isPlaying) { _, plays in if !plays { terrain?.play = nil } }
        .onDisappear {
            isPlaying = false
            playsOn = false
            terrain?.play = nil
        }
    }

    // MARK: moving

    private func drag(to x: CGFloat, of width: CGFloat) {
        if isPlaying { playsOn = true }
        move(to: x, of: width)
    }

    private func letGo() {
        // Let go at the end, it is over: it does not begin again by itself.
        if playsOn, !isAtEnd {
            starts += 1
            isPlaying = true
        }
        playsOn = false
    }

    private func move(to x: CGFloat, of width: CGFloat) {
        guard width > 0 else { return }
        isPlaying = false
        at = timeline.end * min(1, max(0, Double(x / width)))
    }

    private var isAtEnd: Bool { at.map { $0 >= timeline.end * 0.995 } ?? false }

    /// The whole day in 30 seconds, from where the playhead stands.
    private func play() async {
        guard isPlaying else { return }
        let from = isAtEnd ? 0 : at ?? 0, clock = ContinuousClock(), start = clock.now
        terrain?.play = RoutePlay(timeline, from: from, started: start)
        while !Task.isCancelled {
            let gone = start.duration(to: clock.now) / .seconds(1), now = from + timeline.end * gone / RoutePlay.whole
            at = min(timeline.end, now)
            if now >= timeline.end { break }
            try? await Task.sleep(for: .milliseconds(33))
        }
        if !Task.isCancelled { isPlaying = false }
    }

    // MARK: the words

    private func sans(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle) -> Font {
        isOnMap ? Typeface.map(size, weight) : Typeface.sans(size, weight, relativeTo: style)
    }

    private func mono(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
        isOnMap ? Typeface.map(size, .bold, isMono: true) : Typeface.mono(size, .bold, relativeTo: style)
    }

    private func head(_ moment: RouteMoment) -> some View {
        HStack(spacing: Tokens.s4) {
            playButton
            time(moment)
            Spacer(minLength: 0)
            ends
        }
        .frame(minHeight: Theme.minTarget)
    }

    /// One row, its facts to be swiped.
    private func slim(_ moment: RouteMoment) -> some View {
        HStack(spacing: Tokens.s4) {
            playButton
            time(moment).fixedSize().frame(minWidth: 104, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.s6) {
                    if at != nil { ForEach(moment.facts) { fact($0).fixedSize() } }
                }
            }
            ends
        }
        .frame(minHeight: Theme.minTarget)
    }

    private var playButton: some View {
        // Held while it plays, it still says Pause.
        let plays = isPlaying || playsOn
        return round(plays ? "pause.fill" : "play.fill", plays ? "Pause" : "Play the day along the map", "playhead-play") {
            isPlaying = !plays
            if !plays { terrain?.isFree = false }
            playsOn = false
        }
    }

    private func time(_ moment: RouteMoment) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(at == nil ? "Any moment" : moment.elapsed + (moment.clock.map { " · \($0)" } ?? ""))
                .font(mono(16, relativeTo: .body))
            if at != nil, let title = moment.line {
                Text(title).font(sans(14, relativeTo: .callout)).foregroundStyle(Theme.textDim).lineLimit(1)
            }
        }
        .foregroundStyle(Theme.text)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("playhead-time")
    }

    @ViewBuilder private var ends: some View {
        if at != nil {
            round("xmark", "Take the marker off the map", "playhead-clear") {
                isPlaying = false
                at = nil
                terrain?.isFree = false
            }
        }
        if isOnMap, !timeline.highlights.isEmpty { best }
    }

    private func round(_ symbol: String, _ name: String, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .background(Theme.raised, in: Circle())
                .overlay(Circle().stroke(Theme.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
    }

    /// The day's best moments behind one button, where the map needs the room.
    private var best: some View {
        Menu("Best moments", systemImage: "star") {
            ForEach(timeline.highlights) { h in
                Button("\(h.label), \(h.value)", systemImage: h.symbol) {
                    isPlaying = false
                    at = h.at
                }
            }
        }
        .menuOrder(.fixed)
        .menuStyle(.button)
        .buttonStyle(MapIcon())
        .accessibilityIdentifier("playhead-best")
    }

    /// The day's best moments; one tap and the playhead stands there.
    private var highlights: some View {
        HStack(spacing: Tokens.s4) {
            ForEach(timeline.highlights) { h in
                let isHere = at == h.at
                Button {
                    isPlaying = false
                    at = h.at
                } label: {
                    HStack(spacing: Tokens.s4) {
                        Image(systemName: h.symbol).font(.system(size: 14, weight: .semibold))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(h.label).font(sans(12, relativeTo: .caption))
                            Text(h.value).font(mono(14, relativeTo: .callout))
                        }
                    }
                    .foregroundStyle(isHere ? Theme.onAccent : Theme.text)
                    .padding(.horizontal, Tokens.s8)
                    .frame(minHeight: Theme.minTarget)
                    .background(isHere ? Theme.accent : Theme.raised, in: Capsule())
                    .overlay(Capsule().stroke(Theme.rule, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows where that was")
                .accessibilityAddTraits(isHere ? .isSelected : [])
                .accessibilityIdentifier("highlight-\(h.label)")
            }
        }
        .padding(.vertical, 1)
    }

    private var hint: some View {
        Text("Drag the handle to see where you were and what your watch read there.")
            .font(sans(14, relativeTo: .callout))
            .foregroundStyle(Theme.textDim)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .minimumScaleFactor(0.7)
    }

    private func facts(_ moment: RouteMoment) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: Tokens.s4, alignment: .topLeading), count: type.isAccessibilitySize && !isOnMap ? 2 : 3)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: Tokens.s4) {
            ForEach(moment.facts) { fact($0) }
        }
        .accessibilityHidden(at == nil)
    }

    private func fact(_ fact: Fact) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(fact.label).font(sans(12, relativeTo: .caption)).foregroundStyle(Theme.textDim)
            Text(fact.value).font(mono(17, relativeTo: .body)).foregroundStyle(Theme.text)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("playhead-\(fact.label)")
    }
}

/// A finger along the bar. Up and down stays the page's own, and going back
/// waits for this.
private struct Scrub: UIGestureRecognizerRepresentable {
    let moved: (CGFloat) -> Void
    let ended: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.state == .began || recognizer.state == .changed { moved(context.converter.localLocation.x) }
        if recognizer.state == .ended || recognizer.state == .cancelled { ended() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }
}

/// The marker on the painted map and the 3D view: solid in sight, a ring behind a hill.
final class PlayheadDot: UIView {
    /// The older run beside this one: hollow.
    private let isRival: Bool

    init(isRival: Bool = false) {
        self.isRival = isRival
        super.init(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        isHidden = true
        layer.cornerRadius = 12
        layer.borderWidth = 4
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.45
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    func put(_ at: CGPoint?, isSeen: Bool) {
        isHidden = at == nil
        guard let at else { return }
        center = at
        let accent = UIColor(Theme.accent).resolvedColor(with: traitCollection)
        let fill = isRival ? UIColor.white : accent, edge = isRival ? accent : UIColor.white
        backgroundColor = isSeen ? fill : fill.withAlphaComponent(0.2)
        layer.borderColor = isSeen ? edge.cgColor : edge.withAlphaComponent(0.8).cgColor
    }
}
