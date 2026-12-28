// A run as the workout it was (RepSession): the whole session as a skyline of
// pace, one set at a time on an oval with a lane for each rep, and the reps.

#if canImport(SwiftUI)
import StrengthPresentation
import StrengthReads
import StrengthStyle
import SwiftUI

struct RepSessionView: View {
    let session: RepSession
    let isTrack: Bool
    let id: String
    let reads: any EnduranceReads
    let timeZone: TimeZone
    /// The moment under the finger, shared with the charts below.
    @Binding var at: Double?
    @State private var set: String?
    @State private var earlier: [(day: String, session: RepSession)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.title).font(Words.title).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rep-session")
                if !session.strides.isEmpty {
                    Text("After \(session.strides.count) \(session.strides.count == 1 ? "stride" : "strides")").foregroundStyle(Theme.textDim)
                }
            }
            RepSkyline(session: session, shown: shown.map { Set($0.reps.map(\.id)) } ?? [], at: $at, pick: pick)
                .frame(height: 96)
            if session.groups.count > 1 {
                Picker("Set", selection: Binding(get: { shown?.label ?? "" }, set: { set = $0 })) {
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
        .task(id: id) { await compare() }
    }

    /// The set with the most reps opens first.
    private var shown: RepSession.Group? {
        session.groups.first { $0.label == set } ?? session.groups.max { $0.reps.count < $1.reps.count }
    }

    private func pick(_ rep: Int) {
        if let g = session.groups.first(where: { $0.reps.contains { $0.id == rep } }) { set = g.label }
    }

    @ViewBuilder private func detail(_ g: RepSession.Group) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(g.line).font(Words.strong.monospacedDigit())
            if let trend = g.trend { Text(trend) }
            if let before = RepSession.before(g.label, in: earlier) {
                Text("Last time, \(before)").foregroundStyle(Theme.textDim).accessibilityIdentifier("rep-before")
            }
        }
        .font(Words.plain)
        if isTrack, let oval = TrackOval.build(g.reps) { OvalView(oval: oval, name: g.label) }
        Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 6) {
            GridRow {
                ForEach(["Rep", "Time", "/km", "Peak bpm", "Rest"], id: \.self) { Text($0).foregroundStyle(Theme.textDim) }
            }
            ForEach(Array(g.reps.enumerated()), id: \.element.id) { i, r in
                GridRow {
                    Text("\(i + 1)")
                    Text(RepSession.clock(r.seconds)).font(Words.plainStrong)
                    Text(EnduranceText.pace(r.speed)?.replacingOccurrences(of: " /km", with: "") ?? "–")
                    Text(r.peakHr.map(EnduranceText.whole) ?? "–")
                    Text(r.rest.map(RepSession.clock) ?? "–")
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(Words.plain.monospacedDigit())
        let drops = g.reps.compactMap(\.hrDrop)
        if drops.count >= 2 {
            Text("Heart rate came down \(EnduranceText.whole(drops.min()!)) to \(EnduranceText.whole(drops.max()!)) beats in the minute after a rep.")
                .font(Words.plain).foregroundStyle(Theme.textDim)
        }
    }

    /// The latest other track sessions before this one. The page does not wait for them.
    private func compare() async {
        guard isTrack, earlier.isEmpty, let page = await reads.activities(limit: 800)?.value,
              let mine = page.activities.first(where: { $0.id == id }) else { return }
        var found: [(day: String, session: RepSession)] = []
        for a in page.activities.filter({ $0.sport == mine.sport && $0.startedAt < mine.startedAt }).prefix(6) {
            guard !Task.isCancelled else { return }
            guard let d = await reads.activity(id: a.id)?.value, let s = RepSession.build(d), let at = Dates.instant(a.startedAt) else { continue }
            found.append((Dates.shortDay(Dates.localDate(at, timeZone)), s))
        }
        if !Task.isCancelled { earlier = found }
    }
}

/// The session from start to end: fast parts tall, the set being looked at in colour.
private struct RepSkyline: View {
    let session: RepSession
    let shown: Set<Int>
    @Binding var at: Double?
    let pick: (Int) -> Void

    var body: some View {
        GeometryReader { box in
            Canvas { g, size in draw(g, size) }
                .overlay(alignment: .leading) {
                    if let at { Rectangle().fill(Theme.text).frame(width: 1).offset(x: size(box, at)) }
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    let t = Double(tap.location.x / max(1, box.size.width)) * session.length
                    at = t
                    // The nearest, within half a minute: a rep is narrow under a finger.
                    let near = session.reps.min { gap($0, t) < gap($1, t) }
                    if let near, gap(near, t) <= max(30, session.length * 0.03) { pick(near.id) }
                })
        }
        .accessibilityElement()
        .accessibilityLabel("Pace from start to end. \(session.reps.count) fast parts.")
    }

    private func size(_ box: GeometryProxy, _ t: Double) -> CGFloat { box.size.width * min(1, max(0, t / session.length)) }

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
            g.fill(Path(roundedRect: bar, cornerRadius: min(3, bar.width / 2)), with: .color(shown.contains(r.id) ? Theme.accent : Theme.info.opacity(0.55)))
        }
    }
}

private struct OvalView: View {
    let oval: TrackOval
    let name: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Canvas { g, size in draw(g, size) }
                .aspectRatio(1.75, contentMode: .fit)
                .frame(maxWidth: 460)
                .accessibilityElement()
                .accessibilityLabel("\(name) on a track, one lane for each, from \(oval.slowest) to \(oval.fastest)")
                .accessibilityIdentifier("rep-oval")
            HStack(spacing: 6) {
                Text(oval.slowest)
                ForEach(0..<5, id: \.self) { Capsule().fill(colour($0)).frame(width: 18, height: 6) }
                Text(oval.fastest)
            }
            .font(Words.small.monospacedDigit())
            Text("First rep on the inside, every one ending at the line. Drawn from distance, not from GPS.")
                .font(Words.small).foregroundStyle(Theme.textDim)
        }
    }

    private func colour(_ band: Int?) -> Color { band.map { TintBand.pace($0, dark: scheme == .dark) }.flatMap(Color.init(hexText:)) ?? Theme.controlOutline }

    private func draw(_ g: GraphicsContext, _ size: CGSize) {
        // Ten lanes or two, the whole of them takes a quarter of the height.
        let whole = size.height * 0.24, lane = min(12, whole / CGFloat(max(2, oval.lanes))), width = Double(lane) * Double(oval.lanes) + 4
        func path(_ from: Double, _ to: Double, _ out: Double) -> Path {
            var p = Path()
            let n = max(1, Int(((to - from) / 4).rounded(.up)))
            for i in 0...n {
                // The end of the lap is the finish line, not its start again.
                let m = min(399.999, from + (to - from) * Double(i) / Double(n))
                let at = TrackOval.point(m, out: out, in: size, width: width)
                if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
            }
            return p
        }
        func middle(_ l: Int) -> Double { (Double(l) + 0.5) * Double(lane) }
        for l in 0..<oval.lanes {
            g.stroke(path(0, 400, middle(l)), with: .color(Theme.controlOutline.opacity(0.22)), lineWidth: max(1, lane - 2))
        }
        for p in oval.pieces {
            g.stroke(path(p.from, p.to, middle(p.lane)), with: .color(colour(p.band)), style: StrokeStyle(lineWidth: max(1, lane - 2), lineCap: .butt))
        }
        var line = Path()
        line.move(to: TrackOval.point(0, out: -4, in: size, width: width))
        line.addLine(to: TrackOval.point(0, out: Double(lane) * Double(oval.lanes) + 3, in: size, width: width))
        g.stroke(line, with: .color(Theme.text), lineWidth: 2)
    }
}

private extension Color {
    init?(hexText: String) {
        guard hexText.count == 7, let n = UInt32(hexText.dropFirst(), radix: 16) else { return nil }
        self.init(.sRGB, red: Double(n >> 16 & 255) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }
}
#endif
