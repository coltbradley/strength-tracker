import Foundation
@testable import StrengthPresentation
@testable import StrengthReads
import Testing

@Suite("A still picture of a run or ski day")
struct RoutePictureTests {
    private static let utc = TimeZone(identifier: "UTC")!

    private static func route(_ id: String) async throws -> RouteDrawing {
        let d = try #require(await FixtureReads().activity(id: id)).value
        return try #require(ActivityDetailModel.build(d, timeZone: utc)?.route)
    }

    private static func all() -> [PictureChoice] {
        PictureChoice.Layout.allCases.flatMap { layout in
            PictureChoice.Shape.allCases.map { shape in
                var c = PictureChoice()
                (c.layout, c.shape) = (layout, shape)
                return c
            }
        }
    }

    @Test("a run says what was measured, a ski day only what was skied")
    func figures() async throws {
        let run = try #require(try await Self.route("a-trail").picture), ski = try #require(try await Self.route("a-ski").picture)
        #expect(run.figures.map(\.kind).starts(with: [.distance, .time, .climb, .pace]))
        #expect(!run.heights.isEmpty && !run.splits.isEmpty && !run.isSkiDay)
        #expect(ski.isSkiDay && ski.splits.isEmpty)
        #expect(ski.figures.contains { $0.kind == .skied } && !ski.figures.contains { [.distance, .descent, .pace].contains($0.kind) })
        #expect(run.figures.allSatisfy { !$0.value.contains("unknown") })
        #expect(run.fileName.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == " " })
        #expect(run.spoken(PictureChoice()).contains(run.title))
    }

    @Test("the map keeps the larger part, and everything has its own place", arguments: all())
    func frame(_ start: PictureChoice) async throws {
        let run = try #require(try await Self.route("a-trail").picture)
        var choice = start
        for count in 0...run.figures.count {
            for band in PictureChoice.Band.allCases {
                choice.figures = Set(run.figures.prefix(count).map(\.kind))
                choice.band = band
                let f = run.frame(choice), shown = run.shown(choice)
                #expect(shown.count <= f.figures && shown.count <= count)
                #expect(f.map.x >= 0 && f.map.x + f.map.width <= PictureFrame.width && f.map.y + f.map.height <= f.height)
                #expect(f.map.height * (1 - f.covered) >= f.height * 0.33, "\(choice.layout) \(choice.shape) \(count) \(band)")
                if !choice.layout.fills { #expect(f.map.y + f.map.height <= f.height - f.foot) }
            }
        }
    }

    @Test("the number a person wants large is, and a run without it has its first")
    func large() async throws {
        let run = try #require(try await Self.route("a-trail").picture)
        var c = PictureChoice()
        (c.layout, c.large) = (.large, .time)
        #expect(run.shown(c).first?.kind == .time && Set(run.shown(c).map(\.kind)) == [.time, .distance, .climb])
        c.large = .runs
        #expect(run.shown(c).first?.kind == .distance)
        let parted = try #require(run.shown(c).first?.parted)
        #expect(Double(parted.number) != nil && parted.unit?.isEmpty == false)
        #expect(run.figures.first { $0.kind == .time }?.parted.unit == nil)
    }

    @Test("a choice is kept, and one from another build keeps what is known")
    func saved() {
        var c = PictureChoice()
        (c.layout, c.shape, c.look, c.isDark, c.figures, c.band, c.tint, c.large) = (.poster, .story, nil, true, [.pace], .splits, .heartRate, .climb)
        #expect(PictureChoice.read(c.saved) == c)
        c.look = .paper
        #expect(PictureChoice.read(c.saved) == c)
        #expect(PictureChoice.read("") == PictureChoice())
        let odd = PictureChoice.read(#"{"layout":"hologram","shape":"square","look":"sunlight","figures":["pace","moon"]}"#)
        #expect(odd.layout == PictureChoice().layout && odd.shape == .square && odd.look == .standard && odd.figures == [.pace])
    }

    @Test("the plain card is the same beside every look")
    func neutral() {
        var c = PictureChoice()
        c.layout = .plain
        let inks = PictureChoice.looks.map { look in
            c.look = look
            return c.ink(skis: false)
        }
        #expect(inks.allSatisfy { $0 == .light })
        for layout in PictureChoice.Layout.allCases {
            (c.layout, c.look, c.isDark) = (layout, nil, true)
            #expect(c.ink(skis: false) == .dark)
        }
    }

    @Test("every word can be read on its paper")
    func contrast() {
        func light(_ hex: String) -> Double {
            let v = Int(hex.dropFirst(), radix: 16)!
            let c = [16, 8, 0].map { s -> Double in
                let x = Double(v >> s & 255) / 255
                return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        }
        func ratio(_ a: String, _ b: String) -> Double { (max(light(a), light(b)) + 0.05) / (min(light(a), light(b)) + 0.05) }
        let inks = [PictureInk.light, .dark] + PictureChoice.looks.flatMap { [PictureInk.poster($0), .over($0, skis: false), .over($0, skis: true)] }
        for ink in inks {
            #expect(ratio(ink.text, ink.paper) >= 7, "\(ink)")
            #expect(ratio(ink.dim, ink.paper) >= 4.5, "\(ink)")
            #expect(ratio(ink.line, ink.paper) >= 3, "\(ink)")
        }
    }

    @Test("hidden ends are on no line, in one colour or in five")
    func ends() async throws {
        let route = try await Self.route("a-trail"), whole = route.pictured(nil, hidesEnds: false), cut = route.pictured(nil, hidesEnds: true)
        let first = try #require(route.lines.first?.first), last = try #require(route.lines.last?.last)
        #expect(whole.plain.first?.first == first && whole.plain.last?.last == last)
        #expect(cut.plain.first?.first != first && cut.plain.last?.last != last)
        func long(_ s: RouteStrokes) -> Double { s.plain.reduce(0) { $0 + zip($1, $1.dropFirst()).reduce(0) { $0 + hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y) } } }
        #expect(long(cut) < long(whole) && long(cut) >= long(whole) * 0.49)
        for tint in route.tints {
            let own = route.pictured(tint.kind, hidesEnds: true)
            #expect(!own.colours.isEmpty)
            #expect(own.colours.allSatisfy { !$0.line.contains(first) && !$0.line.contains(last) })
        }
        let ski = try await Self.route("a-ski")
        #expect(Set(ski.pictured(nil, hidesEnds: true).legs.map(\.kind)).isSuperset(of: [.run, .lift]))
    }

    @Test("the profile runs evenly along the way, and a flat run is flat")
    func heights() {
        let stop = RoutePicture.even([(0, 100), (500, 200), (500, 200), (1_000, 100)])
        #expect(stop.count == RoutePicture.steps && stop.allSatisfy { (0...1).contains($0) })
        #expect(abs((stop.firstIndex(of: stop.max()!) ?? 0) - RoutePicture.steps / 2) <= 1)
        #expect(RoutePicture.even([(0, 10), (500, 13), (1_000, 10)]).max()! <= 0.11)
        #expect(RoutePicture.even([(0, 10)]).isEmpty && RoutePicture.even([(0, 10), (100, 10)]).isEmpty)
    }

    @Test("a line placed by hand grows about its own middle and never gets lost")
    func placement() {
        var p = LinePlacement()
        p.move(30, -20)
        p.scale(2)
        #expect(p.x == 60 && p.y == -40 && p.zoom == 2)
        p.scale(100)
        #expect(p.zoom == 8)
        p.move(1e6, -1e6)
        #expect(p.x == 400 && p.y == -700)
        p.scale(0)
        #expect(p.zoom == 8)
    }
}
