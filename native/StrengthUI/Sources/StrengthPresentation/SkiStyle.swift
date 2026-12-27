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
    public static let dayLayers = ["route-edge", "route", "ski-day-edge", "ski-day"]
    /// The picture of a difficulty's mark on the map.
    public static func image(_ d: SkiDifficulty) -> String { "ski-\(d.rawValue)" }

    static let liftColour = "#3a3a3a", plain = "#5f5f5f"

    private static var known: [Any] { ["in", ["coalesce", ["get", "difficulty"], ""], ["literal", SkiDifficulty.allCases.map(\.rawValue)]] }

    private static func width(_ stops: [(Double, Double)]) -> [Any] {
        (["interpolate", ["exponential", 1.5], ["zoom"]] as [Any]) + stops.flatMap { [$0.0, $0.1] as [Any] }
    }

    private static func line(_ id: String, _ layer: String, _ colour: Any, _ stops: [(Double, Double)], opacity: Double = 1) -> [String: Any] {
        ["id": id, "type": "line", "source": source, "source-layer": layer, "minzoom": 10, "metadata": ["parts": ["ski"]],
         "layout": ["line-cap": "round", "line-join": "round"], "paint": ["line-color": colour, "line-width": width(stops), "line-opacity": opacity]]
    }

    /// Lines, quiet beside the day's own: each has a white edge, so a black
    /// piste shows on a dark map.
    static var lines: [[String: Any]] {
        var colour: [Any] = ["match", ["coalesce", ["get", "difficulty"], ""]]
        for d in SkiDifficulty.allCases { colour += [d.rawValue, d.hex] as [Any] }
        colour.append(plain)
        return [
            line("ski-piste-edge", "pistes", SkiDifficulty.edge, [(11, 1.6), (14, 4), (17, 8)], opacity: 0.8),
            line("ski-piste", "pistes", colour, [(11, 0.8), (14, 2), (17, 4.5)], opacity: 0.8),
            line("ski-lift-edge", "lifts", SkiDifficulty.edge, [(11, 1.4), (14, 3), (17, 5)], opacity: 0.8),
            line("ski-lift", "lifts", liftColour, [(11, 0.5), (14, 1), (17, 1.8)]),
        ]
    }

    static var words: [[String: Any]] {
        func name(_ id: String, _ layer: String, _ colour: String) -> [String: Any] {
            ["id": id, "type": "symbol", "source": source, "source-layer": layer, "minzoom": 12.5, "metadata": ["parts": ["ski", "names"]],
             "layout": ["text-field": ["coalesce", ["get", "name"], ""], "text-font": ["Noto Sans Medium"], "text-size": 12,
                        "symbol-placement": "line", "symbol-spacing": 260, "text-max-angle": 50, "text-offset": [0, 0.9]],
             "paint": ["text-color": colour, "text-halo-color": SkiDifficulty.edge, "text-halo-width": 1.6]]
        }
        return [
            name("ski-piste-name", "pistes", "#161616"),
            name("ski-lift-name", "lifts", liftColour),
            // Last, so placed first: a name makes room for a mark, never covers it.
            ["id": "ski-mark", "type": "symbol", "source": source, "source-layer": "pistes", "minzoom": 12, "filter": known,
             "metadata": ["parts": ["ski"]],
             "layout": ["icon-image": ["concat", "ski-", ["get", "difficulty"]], "symbol-placement": "line-center",
                        "icon-rotation-alignment": "viewport", "icon-allow-overlap": true]],
        ]
    }

    /// Every layer read from the region file, to switch with `MapPart.ski`.
    public static var layers: [[String: Any]] { lines + words }

    /// The style with the region file's lifts and pistes: the lines under the
    /// route, the marks and names over it. `address` is the file's own.
    public static func withRegion(_ style: [String: Any], address: String) -> [String: Any] {
        guard var sources = style["sources"] as? [String: Any], var all = style["layers"] as? [[String: Any]],
              let route = all.firstIndex(where: { $0["id"] as? String == "route-edge" }) else { return style }
        var out = style
        sources[source] = ["type": "vector", "url": "pmtiles://\(address)", "attribution": "© OpenStreetMap contributors, Overture Maps Foundation"]
        all.insert(contentsOf: words, at: (all.firstIndex { $0["id"] as? String == "km" }) ?? all.count)
        all.insert(contentsOf: lines, at: route)
        out["sources"] = sources
        out["layers"] = all
        return out
    }

    /// The style for a ski day: what was skied is solid, and the lifts and the
    /// ways between are thin. The route's features carry "leg": "run". On top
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
        let over = [own(all[edge], "ski-day-edge", 7, runs), own(all[route], "ski-day", 4, runs),
                    own(all[edge], "ski-pick-edge", 12, picked), own(all[route], "ski-pick", 7.5, picked)]
        all[edge] = own(all[edge], "route-edge", 3.4)
        all[route] = own(all[route], "route", 1.4)
        all.insert(contentsOf: over, at: route + 1)
        sources[pick] = ["type": "geojson", "data": ["type": "FeatureCollection", "features": [Any]()] as [String: Any]] as [String: Any]
        var out = style
        out["sources"] = sources
        out["layers"] = all
        return out
    }
}
