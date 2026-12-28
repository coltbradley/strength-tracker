// The route in colour: by steepness, by pace or speed, or by heart rate, in five
// steps each. Where a figure is unknown the route keeps its plain line; a ride on
// a lift is never coloured.

import Foundation
import StrengthReads

public enum TintKind: String, CaseIterable, Sendable, Identifiable {
    case steepness, speed, heartRate

    public var id: String { rawValue }

    public func label(skis: Bool) -> String {
        switch self {
        case .steepness: "Steepness"
        case .speed: skis ? "Speed" : "Pace"
        case .heartRate: "Heart rate"
        }
    }
}

public struct TintBand: Equatable, Sendable, Identifiable {
    public var id: String
    /// "Steep up", "Zone 2"; nil where the range says it all.
    public var label: String?
    public var range: String
    /// On a light map and on a dark one.
    var colours: (light: String, dark: String)

    public func hex(dark: Bool) -> String { dark ? colours.dark : colours.light }

    public static func == (a: TintBand, b: TintBand) -> Bool { a.id == b.id && a.label == b.label && a.range == b.range && a.colours == b.colours }

    /// From little to much. One goes on from the other in lightness, so the order shows without the colours.
    static let heat: [(light: String, dark: String)] = [
        ("#c98a00", "#8a63b8"), ("#d1601a", "#bf5a98"), ("#b8322f", "#ec6f63"), ("#7f1d55", "#faa552"), ("#3a0f52", "#fdea9b"),
    ]
}

public struct RouteTint: Equatable, Sendable, Identifiable {
    public struct Line: Equatable, Sendable {
        /// Which of `bands`.
        public var band: Int
        public var line: [RouteDrawing.Point]
        /// Where on the route it is.
        var on: RouteSpan?
    }

    public var kind: TintKind
    /// Always five, whether or not all of them were reached.
    public var bands: [TintBand]
    /// In the order they were passed.
    public var lines: [Line]
    public var notes: [String]
    public var id: String { kind.rawValue }

    /// How steep a run on foot was, as before.
    init?(_ grades: RouteGrades?) {
        guard let grades else { return nil }
        kind = .steepness
        let all = GradeBand.allCases
        bands = all.map { TintBand(id: $0.rawValue, label: $0.label, range: $0.range, colours: ($0.hex(dark: false), $0.hex(dark: true))) }
        lines = grades.lines.map { Line(band: all.firstIndex(of: $0.band)!, line: $0.line, on: $0.on) }
        notes = grades.notes
    }

    /// `edges` are the four values between the five bands, ascending.
    init?(_ kind: TintKind, route: RouteDrawing, samples: [(metres: Double, value: Double?)], edges: [Double], names: [(String?, String)], notes: [String]) {
        guard edges.count == 4, names.count == 5 else { return nil }
        self.kind = kind
        self.notes = notes
        bands = names.enumerated().map { TintBand(id: "\(kind.rawValue)-\($0)", label: $1.0, range: $1.1, colours: TintBand.heat[$0]) }
        lines = Self.stretches(samples.map { s in (s.metres, s.value.map { v in edges.filter { v >= $0 }.count }) }).flatMap { s in
            route.stretch(from: s.from, to: s.to).map { Line(band: s.band, line: $0.line, on: $0.on) }
        }
        if lines.isEmpty { return nil }
    }

    /// Neighbours in one band together. One shorter than 40 m goes with what came before it: a
    /// second's stumble is not a stripe.
    static func stretches(_ samples: [(metres: Double, band: Int?)]) -> [(from: Double, to: Double, band: Int)] {
        var out: [(from: Double, to: Double, band: Int)] = []
        var last: (metres: Double, band: Int?)?
        for s in samples {
            defer { last = s }
            guard let before = last, let a = before.band, let b = s.band, s.metres > before.metres else { continue }
            let mid = (before.metres + s.metres) / 2
            for (from, to, band) in [(before.metres, mid, a), (mid, s.metres, b)] {
                if let end = out.last, end.band == band, abs(end.to - from) < 0.5 { out[out.count - 1].to = to } else { out.append((from, to, band)) }
            }
        }
        var smooth: [(from: Double, to: Double, band: Int)] = []
        for s in out {
            if let end = smooth.last, abs(end.to - s.from) < 0.5, s.band == end.band || s.to - s.from < 40 {
                smooth[smooth.count - 1].to = s.to
            } else {
                smooth.append(s)
            }
        }
        return smooth
    }
}

extension RouteDrawing {
    /// What lies between two distances run, as far as it can be told.
    func stretch(from: Double, to: Double) -> [(line: [Point], on: RouteSpan)] {
        guard to > from else { return [] }
        var out: [(line: [Point], on: RouteSpan)] = [], open: (line: Int, from: Double, to: Double)?
        func close() {
            if let o = open, o.to > o.from {
                let line = piece(o.line, o.from, o.to)
                if line.count > 1 { out.append((line, RouteSpan(line: o.line, from: o.from, to: o.to))) }
            }
            open = nil
        }
        for m in Array(Swift.stride(from: from, to: to, by: 10)) + [to] {
            guard let at = position(atMetres: m), point(atMetres: m) != nil else { close(); continue }
            if let o = open, o.line == at.line, at.along >= o.to { open?.to = at.along } else {
                close()
                open = (at.line, at.along, at.along)
            }
        }
        close()
        return out
    }
}

// MARK: - From the samples

extension RouteTimeline {
    static let later = "Where you passed twice, the later pass shows."

    /// Every way this route can be coloured, in the order of `TintKind`.
    func tints(grades onFoot: RouteGrades?, zones: HRZoneTime?) -> [RouteTint] {
        [skis ? slope() : RouteTint(onFoot), speeds(), hearts(zones)].compactMap { $0 }
    }

    /// Down is what a skier skis: the share of the way that is height.
    private func slope() -> RouteTint? {
        let values = along { _, m in self.slope(at: m).map(abs) }
        return RouteTint(.steepness, route: route, samples: values, edges: [0.1, 0.25, 0.4, 0.55],
                         names: [(nil, "under 10%"), (nil, "10 to 25%"), (nil, "25 to 40%"), (nil, "40 to 55%"), (nil, "over 55%")],
                         notes: [RouteGrades.smoothed, Self.later])
    }

    private func speeds() -> RouteTint? {
        let values = along { t, _ in self.speed(at: t) }
        if skis {
            return RouteTint(.speed, route: route, samples: values, edges: [15, 30, 45, 60].map { $0 / 3.6 },
                             names: [(nil, "under 15 km/h"), (nil, "15 to 30"), (nil, "30 to 45"), (nil, "45 to 60"), (nil, "over 60")], notes: [Self.later])
        }
        // Against this run itself: a trail and a track have nothing in common.
        let moving = values.compactMap(\.value).filter { $0 >= 0.5 }.sorted()
        guard moving.count >= 10 else { return nil }
        let low = moving[moving.count / 10], high = moving[moving.count * 9 / 10]
        guard high - low > 0.15 else { return nil }
        let edges = (1...4).map { low + (high - low) * Double($0) / 5 }
        let paces = edges.map { (EnduranceText.pace($0) ?? "").replacingOccurrences(of: " /km", with: "") }
        return RouteTint(.speed, route: route, samples: values, edges: edges,
                         names: [(nil, "over \(paces[0]) /km")] + (0..<3).map { (nil, "\(paces[$0 + 1]) to \(paces[$0])") } + [(nil, "under \(paces[3])")],
                         notes: ["Slow to fast within this run.", Self.later])
    }

    private func hearts(_ zones: HRZoneTime?) -> RouteTint? {
        let values = along { t, _ in self.heart(at: t) }
        // The athlete's own zones, when all five are set.
        if let z = zones, z.outcome == "ok", z.zones.count == 5 {
            let all = z.zones.sorted { $0.zone < $1.zone }
            return RouteTint(.heartRate, route: route, samples: values, edges: all.dropFirst().map(\.low),
                             names: all.map { ("Zone \($0.zone)", ZoneTimeModel.range($0)) }, notes: ["Your zones as they are now.", Self.later])
        }
        let known = values.compactMap(\.value).sorted()
        guard known.count >= 10 else { return nil }
        let low = known[known.count / 20], high = known[known.count * 19 / 20]
        guard high - low >= 10 else { return nil }
        let edges = (1...4).map { (low + (high - low) * Double($0) / 5).rounded() }
        let e = edges.map(EnduranceText.whole)
        return RouteTint(.heartRate, route: route, samples: values, edges: edges,
                         names: [(nil, "under \(e[0]) bpm"), (nil, "\(e[0]) to \(e[1])"), (nil, "\(e[1]) to \(e[2])"), (nil, "\(e[2]) to \(e[3])"), (nil, "over \(e[3])")],
                         notes: ["Low to high within this activity.", Self.later])
    }
}
