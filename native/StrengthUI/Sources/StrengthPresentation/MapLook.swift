// How the trail map looks and which parts of it show. Both are kept on this
// phone only. The looks and the parts are drawn by scripts/map-pack/style.mjs,
// which writes each layer's parts into its metadata; skiing's are in SkiStyle.swift.

import Foundation

public enum MapLook: String, CaseIterable, Sendable, Identifiable {
    case standard, poster, ink, sunlight

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .standard: "Standard"
        case .poster: "Park poster"
        case .ink: "Ink"
        case .sunlight: "Sunlight"
        }
    }

    /// One line under the pictures, for a look whose name does not say it all.
    public var note: String? {
        self == .sunlight ? "Sunlight has no hill shading and stays light in dark mode: it is for bright sun. 3D uses Standard." : nil
    }

    /// The look a map wears. Sunlight is a flat map's; the 3D view, which does
    /// not ask for `flat`, uses Standard there.
    private func worn(flat: Bool) -> MapLook { self == .sunlight && !flat ? .standard : self }

    /// Whether the map is a dark one: only the standard look follows the phone.
    public func isDark(phone dark: Bool, flat: Bool = false) -> Bool {
        worn(flat: flat) == .standard && dark
    }

    /// The style's file among the app's map resources.
    public func file(phone dark: Bool, flat: Bool = false) -> String {
        let look = worn(flat: flat)
        return "topo-\(look == .standard ? (dark ? "dark" : "light") : look.rawValue).json"
    }

    /// Land, trail and route, for the picker's small picture.
    public func swatch(phone dark: Bool) -> (land: String, hill: String, trail: String, route: String) {
        switch self {
        case .standard: dark ? ("#1d201d", "#2f3a2c", "#ff8f66", "#f2c14e") : ("#f3f1ea", "#d9e4c8", "#9a1f0a", "#5b2bb0")
        case .poster: ("#f2d9a6", "#86ad7b", "#96140f", "#ffffff")
        case .ink: ("#f8f3e6", "#e6dfce", "#000000", "#c8102e")
        case .sunlight: ("#ffffff", "#ffffff", "#000000", "#e00048")
        }
    }
}

/// A part of the map that can be turned off.
public enum MapPart: String, CaseIterable, Sendable, Identifiable {
    case trails, tracks, distances, names, contours, hills, places, ski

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
        }
    }

    /// The switches for a map. Skiing has one only where the region has the file.
    public static func offered(ski: Bool) -> [MapPart] { allCases.filter { $0 != .ski || ski } }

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
