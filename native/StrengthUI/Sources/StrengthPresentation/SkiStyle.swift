// The lifts and pistes of a region that has a ski file, and a ski day over them,
// as parts of the shipped map style. Added here and not in the shipped style,
// because most regions have no such file and a map may not name one that is
// missing. Every address is a file on this device (ST-177).

import Foundation

public enum SkiStyle {
    /// `source` and `pick` are the map's names for the region file and for the
    /// run brought out of the list.
    public static let source = "ski", pick = "ski-pick"
    /// The day's own layers, which fade while one run is brought out.
    public static let dayLayers = ["route-edge", "route", "ski-climb-edge", "ski-climb", "ski-day-edge", "ski-day"]
    /// The picture of a difficulty's mark on the map.
    public static func image(_ d: SkiDifficulty) -> String { "ski-\(d.rawValue)" }

    /// The plates of the painted map's lifts.
    static let liftColour = "#781840", plain = "#5f5f5f"

    private static var level: [Any] { ["coalesce", ["get", "difficulty"], ""] }

    private static func among(_ those: [SkiDifficulty]) -> [Any] {
        // Never an empty list: "none" is no level.
        ["in", level, ["literal", ["none"] + those.map(\.rawValue)]]
    }

    private static func width(_ stops: [(Double, Double)]) -> [Any] {
        (["interpolate", ["exponential", 1.5], ["zoom"]] as [Any]) + stops.flatMap { [$0.0, $0.1] as [Any] }
    }

    private static func line(_ id: String, _ layer: String, _ colour: Any, _ stops: [(Double, Double)], opacity: Double = 1,
                             _ filter: [Any]? = nil) -> [String: Any] {
        var out: [String: Any] = [
            "id": id, "type": "line", "source": source, "source-layer": layer, "minzoom": 10, "metadata": ["parts": ["ski"]],
            "layout": ["line-cap": "round", "line-join": "round"],
            "paint": ["line-color": colour, "line-width": width(stops), "line-opacity": opacity],
        ]
        out["filter"] = filter
        return out
    }

    /// Lines, quiet beside the day's own: each has a white edge, so a black
    /// piste shows on a dark map. A piste has its sign's colour only from the
    /// zoom where the sign itself is there to be read. Freeride and extreme are
    /// dashed and grey: no resort grades them.
    static func lines(_ signs: SkiSigns) -> [[String: Any]] {
        let signed = SkiDifficulty.allCases.compactMap { d in signs.sign(d).map { (d, $0) } }
        var colour: Any = plain
        if !signed.isEmpty {
            let match: [Any] = (["match", level] as [Any]) + signed.flatMap { [$0.0.rawValue, $0.1.hex] as [Any] } + [plain]
            colour = ["step", ["zoom"], plain, marksFrom, match] as [Any]
        }
        let ungraded = among(SkiDifficulty.allCases.filter(\.isUngraded))
        var dashed = line("ski-piste-free", "pistes", plain, [(11, 0.8), (14, 2), (17, 4.5)], ungraded)
        var paint = dashed["paint"] as? [String: Any] ?? [:]
        paint["line-dasharray"] = [2, 2.5]
        dashed["paint"] = paint
        dashed["layout"] = ["line-cap": "butt", "line-join": "round"]
        // A lift is never only a line: its towers stand across it, as on a printed map.
        var towers = line("ski-lift-towers", "lifts", liftColour, [(11, 3), (14, 8), (17, 13)])
        paint = towers["paint"] as? [String: Any] ?? [:]
        paint["line-dasharray"] = [0.25, 2.2]
        towers["paint"] = paint
        towers["layout"] = ["line-cap": "butt", "line-join": "round"]
        return [
            line("ski-piste-edge", "pistes", SkiSign.edge, [(11, 1.6), (14, 4), (17, 8)], opacity: 0.8),
            line("ski-piste", "pistes", colour, [(11, 0.8), (14, 2), (17, 4.5)], opacity: 0.8, ["!", ungraded]),
            dashed,
            line("ski-lift-edge", "lifts", SkiSign.edge, [(11, 2.2), (14, 4.4), (17, 7)], opacity: 0.8),
            line("ski-lift", "lifts", liftColour, [(11, 1), (14, 2), (17, 3)]),
            towers,
        ]
    }

    static let marksFrom = 12.0

    static func words(_ signs: SkiSigns) -> [[String: Any]] {
        func name(_ id: String, _ layer: String, _ colour: String, on halo: String = SkiSign.edge) -> [String: Any] {
            ["id": id, "type": "symbol", "source": source, "source-layer": layer, "minzoom": 12.5, "metadata": ["parts": ["ski", "names"]],
             "layout": ["text-field": ["coalesce", ["get", "name:en"], ["get", "name"], ""], "text-font": ["Noto Sans Medium"], "text-size": 12,
                        "symbol-placement": "line", "symbol-spacing": 260, "text-max-angle": 50, "text-offset": [0, 0.9]],
             "paint": ["text-color": colour, "text-halo-color": halo, "text-halo-width": halo == SkiSign.edge ? 1.6 : 2.4]]
        }
        return [
            name("ski-piste-name", "pistes", SkiSign.black),
            // White on the lift's colour, so it is not taken for a run's.
            name("ski-lift-name", "lifts", SkiSign.edge, on: liftColour),
            // Last, so placed first: a name makes room for a mark, never covers it.
            ["id": "ski-mark", "type": "symbol", "source": source, "source-layer": "pistes", "minzoom": marksFrom,
             "filter": among(SkiDifficulty.allCases.filter { signs.sign($0) != nil }),
             "metadata": ["parts": ["ski"]],
             "layout": ["icon-image": ["concat", "ski-", ["get", "difficulty"]], "symbol-placement": "line-center",
                        "icon-rotation-alignment": "viewport", "icon-allow-overlap": true]],
        ]
    }

    /// Every layer read from the region file, to switch with `MapPart.ski`.
    /// They are the same few in every region; only what they say differs.
    public static var layers: [[String: Any]] { lines(.words) + words(.words) }

    /// The style with the region file's lifts and pistes: the lines under the
    /// route, the marks and names over it. `address` is the file's own.
    public static func withRegion(_ style: [String: Any], address: String, signs: SkiSigns) -> [String: Any] {
        guard var sources = style["sources"] as? [String: Any], var all = style["layers"] as? [[String: Any]],
              let route = all.firstIndex(where: { $0["id"] as? String == "route-edge" }) else { return style }
        var out = style
        sources[source] = ["type": "vector", "url": "pmtiles://\(address)", "attribution": "© OpenStreetMap contributors, Overture Maps Foundation (ODbL)"]
        all.insert(contentsOf: words(signs), at: (all.firstIndex { $0["id"] as? String == "km" }) ?? all.count)
        all.insert(contentsOf: lines(signs), at: route)
        out["sources"] = sources
        out["layers"] = all
        return out
    }

    /// The style for a ski day: what was skied is solid, what was climbed is
    /// dashed, and the lifts and the ways between are thin. The route's
    /// features carry "leg": "run" or "climb". On top
    /// is an empty place for the run brought out of the list.
    public static func withDay(_ style: [String: Any]) -> [String: Any] {
        guard var sources = style["sources"] as? [String: Any], var all = style["layers"] as? [[String: Any]],
              let edge = all.firstIndex(where: { $0["id"] as? String == "route-edge" }),
              let route = all.firstIndex(where: { $0["id"] as? String == "route" }), edge < route else { return style }
        func own(_ layer: [String: Any], _ id: String, _ width: Double, _ change: (inout [String: Any]) -> Void = { _ in }) -> [String: Any] {
            var layer = layer, paint = layer["paint"] as? [String: Any] ?? [:]
            paint["line-width"] = width
            layer["id"] = id
            layer["paint"] = paint
            change(&layer)
            return layer
        }
        let runs: (inout [String: Any]) -> Void = { $0["filter"] = ["==", ["get", "leg"], "run"] as [Any] }
        let picked: (inout [String: Any]) -> Void = { $0["source"] = pick }
        func width(_ at: Int, _ usual: Double) -> Double { (all[at]["paint"] as? [String: Any])?["line-width"] as? Double ?? usual }
        let over = [own(all[edge], "ski-day-edge", width(edge, 7), runs), own(all[route], "ski-day", width(route, 4), runs),
                    own(all[edge], "ski-pick-edge", 12, picked), own(all[route], "ski-pick", 7.5, picked)]
        let climbed: (inout [String: Any]) -> Void = { $0["filter"] = ["==", ["get", "leg"], "climb"] as [Any] }
        let climbs = [own(all[edge], "ski-climb-edge", width(edge, 7) - 1, climbed), own(all[route], "ski-climb", width(route, 4) - 0.8) { layer in
            climbed(&layer)
            layer["layout"] = ["line-cap": "butt", "line-join": "round"]
            var paint = layer["paint"] as? [String: Any] ?? [:]
            paint["line-dasharray"] = [2, 1.2]
            layer["paint"] = paint
        }]
        all[edge] = own(all[edge], "route-edge", 3.4)
        all[route] = own(all[route], "route", 1.4)
        all.insert(contentsOf: climbs + over, at: route + 1)
        sources[pick] = ["type": "geojson", "data": ["type": "FeatureCollection", "features": [Any]()] as [String: Any]] as [String: Any]
        var out = style
        out["sources"] = sources
        out["layers"] = all
        return out
    }
}
