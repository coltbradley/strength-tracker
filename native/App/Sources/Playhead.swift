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

    @State private var isPlaying = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        // The figures keep their places before the first touch, so nothing moves under the finger.
        let moment = timeline.moment(at: at ?? 0)
        VStack(alignment: .leading, spacing: Tokens.s4) {
            head(moment)
            facts(moment)
                .opacity(at == nil ? 0 : 1)
                .overlay { if at == nil { hint } }
            HeightTrack(timeline: timeline, at: at, picked: picked)
                .frame(height: 56)
                .contentShape(Rectangle())
                .overlay {
                    GeometryReader { box in
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(Scrub { move(to: $0, of: box.size.width) })
                            .onTapGesture { move(to: $0.x, of: box.size.width) }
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
            if !timeline.highlights.isEmpty { highlights }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .sensoryFeedback(.selection, trigger: at.flatMap { timeline.leg(at: $0)?.id })
        .task(id: isPlaying) { await play() }
        .onDisappear { isPlaying = false }
    }

    // MARK: moving

    private func move(to x: CGFloat, of width: CGFloat) {
        guard width > 0 else { return }
        isPlaying = false
        at = timeline.end * min(1, max(0, Double(x / width)))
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

    private func head(_ moment: RouteMoment) -> some View {
        HStack(spacing: Tokens.s4) {
            round(isPlaying ? "pause.fill" : "play.fill", isPlaying ? "Pause" : "Play the day along the map", "playhead-play") { isPlaying.toggle() }
            VStack(alignment: .leading, spacing: 1) {
                Text(at == nil ? "Any moment" : moment.elapsed + (moment.clock.map { " · \($0)" } ?? ""))
                    .font(Typeface.mono(16, .bold, relativeTo: .body))
                if at != nil, let title = moment.title {
                    Text(title).font(Typeface.sans(14, relativeTo: .callout)).foregroundStyle(Theme.textDim).lineLimit(1)
                }
            }
            .foregroundStyle(Theme.text)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("playhead-time")
            Spacer(minLength: 0)
            if at != nil {
                round("xmark", "Put the playhead away", "playhead-clear") {
                    isPlaying = false
                    at = nil
                }
            }
        }
        .frame(minHeight: Theme.minTarget)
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

    /// The day's best moments; one tap and the playhead stands there.
    private var highlights: some View {
        ScrollView(.horizontal, showsIndicators: false) {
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
                                Text(h.label).font(Typeface.sans(12, relativeTo: .caption))
                                Text(h.value).font(Typeface.mono(14, .bold, relativeTo: .callout))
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
    }

    private var hint: some View {
        Text("Drag along the heights to see where you were and what your watch read there.")
            .font(Typeface.sans(14, relativeTo: .callout))
            .foregroundStyle(Theme.textDim)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .minimumScaleFactor(0.7)
    }

    private func facts(_ moment: RouteMoment) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: Tokens.s4, alignment: .topLeading), count: type.isAccessibilitySize ? 2 : 3)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: Tokens.s4) {
            ForEach(moment.facts) { fact in
                VStack(alignment: .leading, spacing: 0) {
                    Text(fact.label).font(Typeface.sans(12, relativeTo: .caption)).foregroundStyle(Theme.textDim)
                    Text(fact.value).font(Typeface.mono(17, .bold, relativeTo: .body)).foregroundStyle(Theme.text)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("playhead-\(fact.label)")
            }
        }
        .accessibilityHidden(at == nil)
    }
}

/// The heights of the day, what is behind the playhead in colour, and the ski runs underlined.
private struct HeightTrack: View {
    let timeline: RouteTimeline
    let at: Double?
    let picked: Int?

    var body: some View {
        Canvas { g, size in
            let end = timeline.end, foot = size.height - 7
            func x(_ t: Double) -> Double { t / end * size.width }
            let values = timeline.heights.map(\.value), low = values.min() ?? 0, span = max(20, (values.max() ?? 0) - low)
            func y(_ v: Double) -> Double { foot - 6 - (v - low) / span * (foot - 16) }
            if let leg = timeline.legs.first(where: { $0.id == picked }) {
                g.fill(Path(CGRect(x: x(leg.span.lowerBound), y: 0, width: max(2, x(leg.span.upperBound) - x(leg.span.lowerBound)), height: foot)), with: .color(Theme.ruleHair))
            }
            var hill = Path()
            if values.isEmpty {
                hill.addRect(CGRect(x: 0, y: foot - 10, width: size.width, height: 10))
            } else {
                for part in Self.parts(timeline.heights) {
                    guard let first = part.first, let last = part.last else { continue }
                    hill.move(to: CGPoint(x: x(first.t), y: foot))
                    for p in part { hill.addLine(to: CGPoint(x: x(p.t), y: y(p.value))) }
                    hill.addLine(to: CGPoint(x: x(last.t), y: foot))
                    hill.closeSubpath()
                }
            }
            g.fill(hill, with: .color(Theme.controlOutline.opacity(0.45)))
            for leg in timeline.legs where leg.kind != .lift {
                let bar = CGRect(x: x(leg.span.lowerBound), y: foot + 2, width: max(2, x(leg.span.upperBound) - x(leg.span.lowerBound) - 1), height: 4)
                g.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(Theme.accent))
            }
            guard let at else { return }
            var done = g
            done.clip(to: Path(CGRect(x: 0, y: 0, width: x(at), height: foot)))
            done.fill(hill, with: .color(Theme.accent.opacity(0.75)))
            let line = min(size.width - 1, max(1, x(at)))
            g.fill(Path(CGRect(x: line - 1, y: 0, width: 2, height: foot)), with: .color(Theme.text))
            let near = timeline.heights.min { abs($0.t - at) < abs($1.t - at) }
            let middle = CGPoint(x: min(size.width - 8, max(8, line)), y: near.map { y($0.value) } ?? foot - 10)
            let knob = Path(ellipseIn: CGRect(x: middle.x - 8, y: middle.y - 8, width: 16, height: 16))
            g.fill(knob, with: .color(Theme.accent))
            g.stroke(knob, with: .color(Theme.raised), lineWidth: 3)
        }
    }

    /// One run of points per unbroken piece.
    private static func parts(_ points: [ChartPoint]) -> [[ChartPoint]] {
        var out: [[ChartPoint]] = []
        for p in points {
            if let last = out.last?.last, last.run == p.run { out[out.count - 1].append(p) } else { out.append([p]) }
        }
        return out
    }
}

/// A finger along the bar. Up and down stays the page's own, and going back
/// waits for this.
private struct Scrub: UIGestureRecognizerRepresentable {
    let moved: (CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.state == .began || recognizer.state == .changed { moved(context.converter.localLocation.x) }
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
