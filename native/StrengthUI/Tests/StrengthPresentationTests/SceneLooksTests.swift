// The numbers the shader gets for every look, kept in native/shaders/looks.json
// so that scripts/scene-contrast.test.mjs can draw them and measure the pixels.
// After a change to a look: WRITE_LOOKS=1 swift test --filter SceneLooks

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

@Suite("Scene looks")
struct SceneLooksTests {
    private struct Looks: Codable {
        /// The names of the shader's `Frame`, in order.
        var order: [String]
        /// The same in every look.
        var shared: [String: [Float]]
        var looks: [String: [String: [Float]]]
        /// The colours the run is painted in: its own, then by steepness, and on snow a lift.
        var lines: [String: [[Float]]]
    }

    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../shaders/looks.json").standardizedFileURL

    private static func now() throws -> Looks {
        let route = try #require(RouteDrawing(ActivityRoute(segments: [FixtureReads.demoRun], kmMarkers: FixtureReads.demoKm, trimRadiusM: 200)))
        let (sw, ne) = route.corners, box = try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
        let model = try #require(TerrainModel(route: route, grid: TerrainGrid(box: box, heights: [Float](repeating: 100, count: box.columns * box.rows))))
        let camera = TerrainCamera(target: SIMD3(0, 0, 0), turn: 0, tilt: 1, distance: 7)
        var frame = SceneFrame(view: SceneView(camera), width: 1_600, height: 800, pixelsPerPoint: 3)
        frame.names = [1]
        var out = Looks(order: [], shared: [:], looks: [:], lines: [:])
        for (look, dark, name) in [(MapLook.standard, false, "golden"), (.standard, true, "dusk"), (.tabletop, false, "tabletop"), (.ink, false, "ink"), (.painted, false, "painted"), (.summer, false, "summer"), (.paper, false, "paper")] {
            for setting in Place.allCases.map({ Setting($0) }) + [Setting(.desert, isPale: true), Setting(.forest, isSnowy: true), Setting(.highMountain, isSnowy: true)] {
                let key = "\(setting.place.rawValue)\(setting.isPale ? " pale" : "")\(setting.isSnowy ? " snow" : "") \(name)", light = SceneLook.of(look, dark: dark, setting), fields = frame.fields(model, light)
                let steep = GradeBand.allCases.map { SceneLook.colour($0.hex(dark: SceneLook.gradesAreDark(look))) }
                out.lines[key] = ([light.line] + steep + (setting.isSnowy ? [light.lift] : [])).map { [$0.x, $0.y, $0.z] }
                var own: [String: [Float]] = [:]
                out.order = []
                for (i, field) in fields.enumerated() {
                    let part = field.0 == "clip" ? "clip\(i)" : field.0, v = field.1
                    out.order.append(part)
                    own[part] = [v.x, v.y, v.z, v.w].map { ($0 * 100_000).rounded() / 100_000 }
                }
                out.looks[key] = own
            }
        }
        for key in out.order {
            let all = out.looks.values.map { $0[key]! }
            guard all.allSatisfy({ $0 == all[0] }) else { continue }
            out.shared[key] = all[0]
            for name in out.looks.keys { out.looks[name]![key] = nil }
        }
        return out
    }

    @Test("the looks that are measured are the looks that are drawn")
    func current() throws {
        let now = try Self.now()
        if ProcessInfo.processInfo.environment["WRITE_LOOKS"] != nil {
            let write = JSONEncoder()
            write.outputFormatting = [.sortedKeys]
            try write.encode(now).write(to: Self.file)
        }
        let kept = try JSONDecoder().decode(Looks.self, from: Data(contentsOf: Self.file))
        #expect(kept.order == now.order && Set(kept.looks.keys) == Set(now.looks.keys))
        func far(_ a: [String: [Float]], _ b: [String: [Float]]) -> Bool {
            guard Set(a.keys) == Set(b.keys) else { return true }
            for (key, v) in a {
                for (x, y) in zip(v, b[key]!) where abs(x - y) > 0.001 { return true }
            }
            return false
        }
        #expect(!far(kept.shared, now.shared))
        #expect(kept.lines == now.lines)
        for (name, look) in now.looks {
            let same = !far(kept.looks[name] ?? [:], look)
            #expect(same, "\(name) changed: run this test once with WRITE_LOOKS=1")
        }
    }
}
