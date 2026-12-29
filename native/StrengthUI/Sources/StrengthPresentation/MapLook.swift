// How the trail map looks and which parts of it show. Both are kept on this
// phone only. The looks and the parts are drawn by scripts/map-pack/style.mjs,
// which writes each layer's parts into its metadata; skiing's are in SkiStyle.swift.

import Foundation

public enum MapLook: String, CaseIterable, Sendable, Identifiable {
    case standard
    /// In 3D a model on a table and a drawing. On the flat map they are the park
    /// poster and the ink map they began as, whose saved names they keep.
    case tabletop = "poster", ink
    /// Strokes of a brush. A look of the 3D view alone, as light is no flat map's.
    case painted
    /// Clear light and towering clouds. A look of the 3D view alone too.
    case summer
    /// Hills cut from sheets of card. A look of the 3D view alone too.
    case paper
    case sunlight

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .standard: "Standard"
        case .tabletop: "Tabletop"
        case .ink: "Ink and wash"
        case .painted: "Hand-painted"
        case .summer: "Summer's day"
        case .paper: "Paper relief"
        case .sunlight: "Sunlight"
        }
    }

    /// Lines are thicker and never see-through: pale ones vanish in the sun.
    public var isBold: Bool { self == .sunlight }

    /// One line under the pictures, for a look whose name does not say it all.
    public var note: String? {
        switch self {
        case .sunlight: "Sunlight has no hill shading and stays light in dark mode: it is for bright sun. 3D uses Standard."
        case .painted, .summer, .paper: "\(label) is a look of the 3D view. The flat map uses Standard."
        default: nil
        }
    }

    /// Whether the flat map is a dark one (the 3D view has `SceneLook`): only the standard look follows the phone.
    public func isDark(phone dark: Bool) -> Bool {
        flat == .standard && dark
    }

    /// The look the flat map has with this one chosen.
    private var flat: MapLook { [.painted, .summer, .paper].contains(self) ? .standard : self }

    /// The style's file among the app's map resources.
    public func file(phone dark: Bool) -> String {
        "topo-\(flat == .standard ? (dark ? "dark" : "light") : rawValue).json"
    }

    /// Land, trail and route, for the picker's small picture; `solid` is the 3D view's.
    public func swatch(phone dark: Bool, solid: Bool = false) -> (land: String, hill: String, trail: String, route: String) {
        switch self {
        case .standard: dark ? ("#1d201d", "#2f3a2c", "#ff8f66", "#f2c14e") : ("#f3f1ea", "#d9e4c8", "#9a1f0a", "#5b2bb0")
        case .tabletop where solid: ("#e4d5c5", "#b9c46a", "#f6e6c4", "#ff4a1c")
        case .tabletop: ("#f2d9a6", "#86ad7b", "#96140f", "#ffffff")
        case .painted where !solid, .summer where !solid, .paper where !solid: Self.standard.swatch(phone: dark)
        case .painted: ("#f2b58c", "#5f7f58", "#ffe6bd", "#ff4a1e")
        case .summer: ("#8fcbe6", "#a3bd58", "#fff6dc", "#ea3323")
        case .paper: ("#f6ecdc", "#7fa58c", "#fffdf4", "#f0442a")
        case .ink: ("#f8f3e6", "#e6dfce", "#000000", "#c8102e")
        case .sunlight: ("#ffffff", "#ffffff", "#000000", "#e00048")
        }
    }
}

/// A part of the map that can be turned off.
public enum MapPart: String, CaseIterable, Sendable, Identifiable {
    case trails, tracks, distances, names, contours, hills, places, ski, buildings, flakes

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .trails: "Trails"
        case .tracks: "Fire roads"
        case .distances: "Junctions and distances"
        case .names: "Names"
        case .contours: "Contour lines"
        case .hills: "Hill shading"
        case .places: "Water, toilets and trailheads"
        case .ski: "Ski runs and lifts"
        case .buildings: "Buildings and streets"
        case .flakes: "Snow and dust in the air"
        }
    }

    /// The switches for a map. Skiing has one only where the region has the
    /// file, and buildings and the air only in the 3D view: the flat map is a
    /// map, with its streets. Only the looks of light and air have air and height lines.
    public static func offered(ski: Bool, solid: Bool = false, look: MapLook = .standard) -> [MapPart] {
        let isLight = !solid || SceneLook.isLight(look)
        return allCases.filter { ($0 != .ski || ski) && (![.flakes, .buildings].contains($0) || solid) && (![.flakes, .contours].contains($0) || isLight) }
    }

    /// What nobody chose yet. On a ski day the summer's trails and their
    /// distances say nothing and cross every run. Ski days keep a choice of their own.
    public static func usuallyOff(skiDay: Bool) -> Set<MapPart> { skiDay ? [.trails, .tracks, .distances] : [] }

    /// The saved form, "names,hills". A part this build does not know is dropped.
    public static func read(_ saved: String) -> Set<MapPart> {
        Set(saved.split(separator: ",").compactMap { MapPart(rawValue: String($0)) })
    }

    public static func write(_ off: Set<MapPart>) -> String {
        allCases.filter(off.contains).map(\.rawValue).joined(separator: ",")
    }

    /// Each layer that belongs to a part, and whether it shows: only while
    /// every part it belongs to does.
    public static func layers(_ style: [[String: Any]], off: Set<MapPart>) -> [String: Bool] {
        var out: [String: Bool] = [:]
        for layer in style {
            guard let id = layer["id"] as? String, let parts = (layer["metadata"] as? [String: Any])?["parts"] as? [String] else { continue }
            out[id] = !parts.contains { MapPart(rawValue: $0).map(off.contains) ?? false }
        }
        return out
    }
}
