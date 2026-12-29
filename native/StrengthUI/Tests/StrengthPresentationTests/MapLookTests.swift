import Foundation
import Testing
@testable import StrengthPresentation

@Suite("The trail map's looks and parts")
struct MapLookTests {
    static func layers(_ look: MapLook, dark: Bool) throws -> [[String: Any]] {
        var at = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { at.deleteLastPathComponent() }
        at.appendPathComponent("App/Map/\(look.file(phone: dark))")
        let style = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: at)) as? [String: Any])
        return try #require(style["layers"] as? [[String: Any]])
    }

    @Test("every look ships, and its small picture has the map's own colours", arguments: MapLook.allCases, [true, false])
    func ships(look: MapLook, dark: Bool) throws {
        let all = try Self.layers(look, dark: dark)
        func color(_ id: String, _ key: String) -> String? { (all.first { $0["id"] as? String == id }?["paint"] as? [String: Any])?[key] as? String }
        let s = look.swatch(phone: dark)
        #expect(color("land", "fill-color") == s.land && color("trail-path", "line-color") == s.trail && color("route", "line-color") == s.route)
    }

    @Test("a part off hides its layers, and a trail's name goes with the trail or with the names")
    func parts() throws {
        let all = try Self.layers(.standard, dark: false)
        func shown(_ off: Set<MapPart>) -> Set<String> { Set(MapPart.layers(all, off: off).filter(\.value).keys) }
        let every = shown([])
        // Skiing's layers are not in the shipped style (SkiTests).
        for part in MapPart.offered(ski: false) { #expect(shown([part]).count < every.count, "\(part)") }
        #expect(shown(Set(MapPart.allCases)).isEmpty)
        #expect(!shown([.trails]).contains("trail-name") && shown([.trails]).contains("track-name"))
        #expect(!shown([.names]).contains("trail-name") && shown([.names]).contains("trail-path"))
        // The run and the water are the map; they have no switch.
        for id in ["route", "route-edge", "km", "water", "minor"] { #expect(MapPart.layers(all, off: [])[id] == nil, "\(id)") }
    }

    @Test("Sunlight is one light map on any phone, and 3D uses Standard for it")
    func sunlight() {
        for phone in [true, false] {
            #expect(MapLook.sunlight.file(phone: phone) == "topo-sunlight.json" && !MapLook.sunlight.isDark(phone: phone))
            #expect(SceneLook.of(.sunlight, dark: phone) == SceneLook.of(.standard, dark: phone))
        }
        #expect(SceneLook.gradesAreDark(.sunlight) == SceneLook.gradesAreDark(.standard))
        #expect(MapLook.allCases.filter { $0.note != nil } == [.painted, .summer, .paper, .sunlight])
    }

    @Test("Hand-painted, Summer's day and Paper relief are looks of the 3D view; the flat map is the standard one, light or dark as the phone", arguments: [MapLook.painted, .summer, .paper])
    func solidOnly(_ look: MapLook) {
        for phone in [true, false] {
            #expect(look.file(phone: phone) == MapLook.standard.file(phone: phone) && look.isDark(phone: phone) == phone)
            #expect(look.swatch(phone: phone) == MapLook.standard.swatch(phone: phone) && look.swatch(phone: phone, solid: true) != look.swatch(phone: phone))
            #expect(SceneLook.of(look, dark: phone).isPainted == (look == .painted) && SceneLook.of(look, dark: phone).isSummer == (look == .summer))
            #expect(SceneLook.of(look, dark: phone).isPaper == (look == .paper))
            #expect(look.note?.hasPrefix(look.label) == true)
        }
    }

    @Test("in the sun the run shows on every lift and piste: its colour or its white edge does", arguments: SkiSigns.allCases)
    func sunlightSkiing(signs: SkiSigns) throws {
        let all = try Self.layers(.sunlight, dark: true)
        func color(_ id: String) throws -> String {
            try #require((all.first { $0["id"] as? String == id }?["paint"] as? [String: Any])?["line-color"] as? String)
        }
        let run = try color("route"), edge = try color("route-edge")
        #expect(GradeTests.contrast(run, edge) >= 3)
        for under in [SkiStyle.plain, SkiStyle.liftColour] + SkiDifficulty.allCases.compactMap({ signs.sign($0)?.hex }) {
            #expect(max(GradeTests.contrast(run, under), GradeTests.contrast(edge, under)) >= 3, "\(under)")
        }
    }

    @Test("a look saved as Park poster or Ink opens as what took its place, on the same flat map")
    func saved3D() {
        #expect(MapLook(rawValue: "poster") == .tabletop && MapLook.tabletop.file(phone: true) == "topo-poster.json")
        #expect(MapLook(rawValue: "ink") == .ink && MapLook.ink.label == "Ink and wash")
        #expect(MapLook.allCases.map(\.label) == ["Standard", "Tabletop", "Ink and wash", "Hand-painted", "Summer's day", "Paper relief", "Sunlight"])
    }

    @Test("a drawing and a model offer no switch that would do nothing, and the flat map keeps them all")
    func offered() {
        for look in [MapLook.tabletop, .ink, .painted, .summer, .paper] {
            let solid = MapPart.offered(ski: true, solid: true, look: look)
            #expect(!solid.contains(.contours) && !solid.contains(.flakes) && solid.contains(.hills) && solid.contains(.buildings))
            #expect(MapPart.offered(ski: true, look: look) == MapPart.offered(ski: true))
        }
        #expect(MapPart.offered(ski: true, solid: true, look: .sunlight) == MapPart.allCases)
    }

    @Test("the choice is saved as words, and an unknown one is dropped")
    func saved() {
        #expect(MapPart.write([.hills, .names]) == "names,hills")
        #expect(MapPart.read("names,hills,labels") == [.names, .hills])
        #expect(MapPart.read("").isEmpty)
    }
}
